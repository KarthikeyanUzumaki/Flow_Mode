import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/focus/data/focus_stats_repository.dart';
import '../../features/scoreboard/domain/scoreboard_models.dart';
import '../database/app_database.dart';
import '../database/database_providers.dart';
import '../utils/clock_provider.dart';
import '../utils/date_time_utils.dart';
import 'google_auth_service.dart';

/// Preference key for the user's active 7-character Friends Squad code.
const String kScoreboardSquadCodePrefKey = 'scoreboard_squad_code';

/// Preference key for the user's active Friends Squad display name.
const String kScoreboardSquadNamePrefKey = 'scoreboard_squad_name';

/// Preference key storing the ordered JSON list of joined [SquadInfo] teams.
const String kScoreboardJoinedSquadsPrefKey = 'scoreboard_joined_squads';

/// Preference key storing the currently selected active squad code.
const String kScoreboardActiveSquadCodePrefKey = 'scoreboard_active_squad_code';

/// Preference key storing known `{squadCode: squadName}` mappings locally.
const String kScoreboardKnownSquadsPrefKey = 'scoreboard_known_squads';

/// Preference key caching the last fetched Firestore leaderboard offline.
const String kScoreboardCachedEntriesPrefKey = 'scoreboard_cached_entries';

/// Remote storage abstraction for publishing and querying scoreboard entries.
abstract interface class ScoreboardRemoteStore {
  Future<List<ScoreboardEntry>> fetchLeaderboard();

  Future<void> upsertEntry(ScoreboardEntry entry);

  Future<SquadInfo?> fetchSquadByCode(String code);

  /// Creates the squad document if [squad.code] does not collide remotely.
  /// Returns `true` when registered or offline, `false` on code collision.
  Future<bool> createOrVerifySquad(SquadInfo squad);
}

class _FirestoreScoreboardStore implements ScoreboardRemoteStore {
  bool _initAttempted = false;
  bool _available = false;

  Future<bool> _ensureInitialized() async {
    if (_available) return true;
    if (_initAttempted) return false;
    _initAttempted = true;

    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      _available = Firebase.apps.isNotEmpty;
    } catch (e) {
      debugPrint('Firebase Scoreboard unavailable (offline/unconfigured): $e');
      _available = false;
    }
    return _available;
  }

  @override
  Future<List<ScoreboardEntry>> fetchLeaderboard() async {
    final ready = await _ensureInitialized();
    if (!ready) {
      throw StateError('Firebase is not initialized.');
    }

    final snapshot = await FirebaseFirestore.instance
        .collection('scoreboard')
        .orderBy('overallScore', descending: true)
        .limit(100)
        .get();

    return snapshot.docs
        .map(
          (doc) => ScoreboardEntry.fromJson(<String, dynamic>{
            ...doc.data(),
            'uid': doc.id,
          }),
        )
        .toList();
  }

  @override
  Future<void> upsertEntry(ScoreboardEntry entry) async {
    final ready = await _ensureInitialized();
    if (!ready) return;

    await FirebaseFirestore.instance
        .collection('scoreboard')
        .doc(entry.uid)
        .set(entry.toJson(), SetOptions(merge: true));
  }

  @override
  Future<SquadInfo?> fetchSquadByCode(String code) async {
    final ready = await _ensureInitialized();
    if (!ready) return null;

    final doc = await FirebaseFirestore.instance
        .collection('squads')
        .doc(code)
        .get();
    final data = doc.data();
    if (!doc.exists || data == null) return null;

    return SquadInfo.fromJson(<String, dynamic>{
      ...data,
      'code': doc.id,
    });
  }

  @override
  Future<bool> createOrVerifySquad(SquadInfo squad) async {
    final ready = await _ensureInitialized();
    if (!ready) return true;

    final docRef =
        FirebaseFirestore.instance.collection('squads').doc(squad.code);
    final existing = await docRef.get();
    if (existing.exists) {
      return false;
    }

    await docRef.set(squad.toJson());
    return true;
  }
}

final scoreboardRemoteStoreProvider = Provider<ScoreboardRemoteStore>((ref) {
  return _FirestoreScoreboardStore();
});

final scoreboardSyncServiceProvider = Provider<ScoreboardSyncService>((ref) {
  return ScoreboardSyncService(
    db: ref.watch(appDatabaseProvider),
    remoteStore: ref.watch(scoreboardRemoteStoreProvider),
    currentUserReader: () => ref.read(googleAuthProvider).currentUser,
    nowProvider: ref.watch(nowProvider),
  );
});

/// Computes local Flow Mode scoreboard statistics from Drift and synchronizes
/// rankings with Cloud Firestore while remaining 100% offline-first.
class ScoreboardSyncService {
  ScoreboardSyncService({
    required this._db,
    required this._remoteStore,
    required this._currentUserReader,
    Future<SharedPreferences> Function()? prefsLoader,
    DateTime Function()? nowProvider,
  })  : _prefsLoader = prefsLoader ?? SharedPreferences.getInstance,
        _now = nowProvider ?? DateTime.now;

  final AppDatabase _db;
  final ScoreboardRemoteStore _remoteStore;
  final GoogleUserSummary? Function() _currentUserReader;
  final Future<SharedPreferences> Function() _prefsLoader;
  final DateTime Function() _now;

  Future<SharedPreferences>? _prefsFuture;
  Future<SharedPreferences> _getPrefs() => _prefsFuture ??= _prefsLoader();

  /// Loads all squads the user currently belongs to, migrating any legacy
  /// single-squad preference seamlessly on first read.
  Future<List<SquadInfo>> getJoinedSquads() async {
    try {
      final prefs = await _getPrefs();
      final known = await _loadKnownSquads(prefs);
      final rawList = prefs.getString(kScoreboardJoinedSquadsPrefKey);
      final result = <SquadInfo>[];
      final seenCodes = <String>{};

      if (rawList != null && rawList.isNotEmpty) {
        final decoded = jsonDecode(rawList);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is! Map) continue;
            final squad = SquadInfo.fromJson(Map<String, dynamic>.from(item));
            final normalized =
                ScoreboardCalculator.normalizeSquadCode(squad.code);
            if (normalized == null || !seenCodes.add(normalized)) continue;
            result.add(squad.copyWith(code: normalized));
          }
        }
      }

      if (result.isEmpty) {
        final legacyCode = ScoreboardCalculator.normalizeSquadCode(
          prefs.getString(kScoreboardActiveSquadCodePrefKey) ??
              prefs.getString(kScoreboardSquadCodePrefKey),
        );
        if (legacyCode != null) {
          final savedName = prefs.getString(kScoreboardSquadNamePrefKey)?.trim();
          final resolvedName = (savedName != null && savedName.isNotEmpty)
              ? savedName
              : (known[legacyCode] ?? 'Squad $legacyCode');
          result.add(
            SquadInfo(
              code: legacyCode,
              name: resolvedName,
              createdByUserId: _currentUserReader()?.id,
            ),
          );
        }
      }

      return List<SquadInfo>.unmodifiable(result);
    } catch (e) {
      debugPrint('Failed loading joined squads: $e');
      return const <SquadInfo>[];
    }
  }

  /// Loads the user's currently selected active squad, or `null` if none.
  Future<SquadInfo?> getActiveSquad() async {
    try {
      final joined = await getJoinedSquads();
      if (joined.isEmpty) return null;

      final prefs = await _getPrefs();
      final activeCode = ScoreboardCalculator.normalizeSquadCode(
        prefs.getString(kScoreboardActiveSquadCodePrefKey) ??
            prefs.getString(kScoreboardSquadCodePrefKey),
      );
      if (activeCode != null) {
        for (final squad in joined) {
          if (squad.code == activeCode) return squad;
        }
      }
      return joined.first;
    } catch (e) {
      debugPrint('Failed loading active squad: $e');
      return null;
    }
  }

  /// Creates a custom-named squad with a unique 7-character invite code, adds
  /// it to joined teams, and makes it the active squad.
  Future<SquadInfo> createSquad(String squadName) async {
    final trimmed = squadName.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('Please enter a squad name.');
    }
    final boundedName =
        trimmed.length > 32 ? trimmed.substring(0, 32).trim() : trimmed;

    final prefs = await _getPrefs();
    final known = await _loadKnownSquads(prefs);
    final joined = (await getJoinedSquads()).toList(growable: true);
    final userId = _currentUserReader()?.id;

    SquadInfo? createdSquad;
    for (var attempt = 0; attempt < 5; attempt++) {
      final candidateCode = ScoreboardCalculator.generateSevenCharSquadCode();
      final alreadyUsed = known.containsKey(candidateCode) ||
          joined.any((s) => s.code == candidateCode);
      if (alreadyUsed && attempt < 4) {
        continue;
      }
      final candidate = SquadInfo(
        code: candidateCode,
        name: boundedName,
        createdByUserId: userId,
      );

      var uniqueRemotely = true;
      try {
        uniqueRemotely = await _remoteStore.createOrVerifySquad(candidate);
      } catch (e) {
        debugPrint('Remote squad create skipped (offline mode): $e');
        uniqueRemotely = true;
      }

      if (uniqueRemotely || attempt == 4) {
        createdSquad = candidate;
        break;
      }
    }

    final squad = createdSquad!;
    final existingIdx = joined.indexWhere((s) => s.code == squad.code);
    if (existingIdx >= 0) {
      joined[existingIdx] = squad;
    } else {
      joined.add(squad);
    }
    await _saveJoinedSquads(prefs, joined, activeSquad: squad, known: known);
    unawaited(publishLocalMetricsSilently());
    return squad;
  }

  /// Joins an existing squad using a 7-character invite code without leaving
  /// previously joined squads, and switches active focus to it.
  Future<SquadInfo> joinSquadByCode(String rawCode) async {
    final normalized = ScoreboardCalculator.normalizeSquadCode(rawCode);
    if (normalized == null) {
      throw ArgumentError('Squad code must be exactly 7 letters or numbers.');
    }

    final prefs = await _getPrefs();
    final known = await _loadKnownSquads(prefs);
    final joined = (await getJoinedSquads()).toList(growable: true);

    SquadInfo? remoteSquad;
    try {
      remoteSquad = await _remoteStore.fetchSquadByCode(normalized);
    } catch (e) {
      debugPrint('Remote squad lookup skipped (offline mode): $e');
    }

    var resolvedName = remoteSquad?.name.trim();
    if (resolvedName == null || resolvedName.isEmpty) {
      resolvedName = known[normalized];
    }
    if (resolvedName == null || resolvedName.isEmpty) {
      for (final existing in joined) {
        if (existing.code == normalized && existing.name.trim().isNotEmpty) {
          resolvedName = existing.name.trim();
          break;
        }
      }
    }
    if (resolvedName == null || resolvedName.isEmpty) {
      final cached = await _loadCachedEntries();
      for (final entry in cached) {
        if (entry.belongsToSquad(normalized) &&
            ScoreboardCalculator.normalizeSquadCode(entry.activeSquadCode) ==
                normalized &&
            entry.activeSquadName != null &&
            entry.activeSquadName!.trim().isNotEmpty) {
          resolvedName = entry.activeSquadName!.trim();
          break;
        }
      }
    }

    final squad = SquadInfo(
      code: normalized,
      name: (resolvedName != null && resolvedName.isNotEmpty)
          ? resolvedName
          : 'Squad $normalized',
      createdByUserId: remoteSquad?.createdByUserId,
    );

    final existingIdx = joined.indexWhere((s) => s.code == squad.code);
    if (existingIdx >= 0) {
      joined[existingIdx] = squad;
    } else {
      joined.add(squad);
    }
    await _saveJoinedSquads(prefs, joined, activeSquad: squad, known: known);
    unawaited(publishLocalMetricsSilently());
    return squad;
  }

  /// Switches the user's active squad view to [code] among joined teams.
  Future<SquadInfo?> switchActiveSquad(String code) async {
    final normalized = ScoreboardCalculator.normalizeSquadCode(code);
    if (normalized == null) return null;

    final prefs = await _getPrefs();
    final known = await _loadKnownSquads(prefs);
    final joined = await getJoinedSquads();
    SquadInfo? target;
    for (final squad in joined) {
      if (squad.code == normalized) {
        target = squad;
        break;
      }
    }
    if (target == null) return null;

    await _saveJoinedSquads(prefs, joined, activeSquad: target, known: known);
    unawaited(publishLocalMetricsSilently());
    return target;
  }

  /// Leaves the squad identified by [code] and selects the next remaining team
  /// (if any) as active.
  Future<SquadInfo?> leaveSquad(String code) async {
    final normalized = ScoreboardCalculator.normalizeSquadCode(code);
    if (normalized == null) return await getActiveSquad();

    final prefs = await _getPrefs();
    final known = await _loadKnownSquads(prefs);
    final currentActive = await getActiveSquad();
    final remaining = (await getJoinedSquads())
        .where((s) => s.code != normalized)
        .toList(growable: false);

    SquadInfo? nextActive;
    if (remaining.isNotEmpty) {
      if (currentActive != null && currentActive.code != normalized) {
        nextActive = remaining.firstWhere(
          (s) => s.code == currentActive.code,
          orElse: () => remaining.first,
        );
      } else {
        nextActive = remaining.first;
      }
    }

    await _saveJoinedSquads(
      prefs,
      remaining,
      activeSquad: nextActive,
      known: known,
    );
    unawaited(publishLocalMetricsSilently());
    return nextActive;
  }

  /// Computes the live local [ScoreboardEntry] directly from Drift SQLite tables.
  Future<ScoreboardEntry> computeLocalMetrics() async {
    final nowLocal = _now();
    final nowUtcMs = nowLocal.toUtc().millisecondsSinceEpoch;
    final todayKey = DateTimeUtils.toLocalDateKey(nowLocal);
    final joinedSquads = await getJoinedSquads();
    final activeSquad = await getActiveSquad();

    final oneOffRows = await _db.taskDao.getActiveOneOffTasks();
    final occurrenceRows = await _db.taskDao.getAllActiveOccurrences();
    final activityRows = await _db.activityDao.filterActiveActivityRecords(
      await _db.activityDao.getAllActivityRecords(),
    );
    final focusSessions = await _db.focusDao.getNonDiscardedFocusSessions();
    final pauses = await _db.focusDao.getPausesForSessionIds(
      focusSessions.map((s) => s.id).toList(),
    );

    final pausesBySession = <String, List<FocusPauseRow>>{};
    for (final pause in pauses) {
      pausesBySession
          .putIfAbsent(pause.sessionId, () => <FocusPauseRow>[])
          .add(pause);
    }

    var completedOneOff = 0;
    var activeOneOffPool = 0;
    for (final row in oneOffRows) {
      final status = row.task.status;
      if (status == 'completed') {
        completedOneOff++;
        activeOneOffPool++;
      } else if (status != 'archived') {
        activeOneOffPool++;
      }
    }

    var completedOccurrences = 0;
    var activeOccurrencePool = 0;
    for (final row in occurrenceRows) {
      final status = row.occurrence.status;
      if (status == 'completed') {
        completedOccurrences++;
        activeOccurrencePool++;
      } else if (status != 'skipped') {
        activeOccurrencePool++;
      }
    }

    final tasksCompleted = completedOneOff + completedOccurrences;
    final totalTaskPool = activeOneOffPool + activeOccurrencePool;
    final completionRatePercent =
        totalTaskPool > 0 ? (tasksCompleted / totalTaskPool) * 100.0 : 0.0;

    final totalFocusSeconds = FocusStatsRepository.computeFocusedSecondsInWindow(
      sessions: focusSessions,
      pausesBySession: pausesBySession,
      windowStartUtcMs: 0,
      windowEndUtcMs: nowUtcMs,
      nowUtcMs: nowUtcMs,
    );
    final focusMinutes = totalFocusSeconds ~/ 60;

    final activeDates = <String>{
      for (final act in activityRows) act.localDate,
      for (final session in focusSessions) session.localDateStarted,
    };
    final currentStreakDays =
        ScoreboardCalculator.computeCurrentStreak(activeDates, todayKey);

    final overallScore = ScoreboardCalculator.computeOverallScore(
      tasksCompleted: tasksCompleted,
      focusMinutes: focusMinutes,
      completionRatePercent: completionRatePercent,
    );

    final user = _currentUserReader();
    final resolvedName = (user?.displayName?.trim().isNotEmpty ?? false)
        ? user!.displayName!.trim()
        : (user?.email.trim().isNotEmpty ?? false)
            ? user!.email
            : 'You';

    return ScoreboardEntry(
      uid: user?.id ?? 'local_user',
      displayName: resolvedName,
      email: user?.email,
      photoUrl: user?.photoUrl,
      tasksCompleted: tasksCompleted,
      focusMinutes: focusMinutes,
      currentStreakDays: currentStreakDays,
      completionRatePercent: completionRatePercent,
      overallScore: overallScore,
      squadCodes: joinedSquads.map((s) => s.code).toList(growable: false),
      activeSquadCode: activeSquad?.code,
      activeSquadName: activeSquad?.name,
      updatedAtMs: nowUtcMs,
      isCurrentUser: true,
    );
  }

  /// Publishes current local metrics to Firestore when signed in, absorbing all
  /// network/configuration errors so offline usage never blocks.
  Future<void> publishLocalMetricsSilently() async {
    try {
      final user = _currentUserReader();
      if (user == null) return;
      final localEntry = await computeLocalMetrics();
      await _remoteStore.upsertEntry(localEntry);
    } catch (e) {
      debugPrint('Scoreboard publish skipped (offline mode): $e');
    }
  }

  /// Loads ranked leaderboard data from Firestore, falling back seamlessly to
  /// cached entries in `SharedPreferences` and local Drift metrics offline.
  Future<ScoreboardDashboardData> loadDashboard({
    required ScoreboardCategory category,
    required ScoreboardScopeFilter filter,
    bool forceRemotePublish = false,
  }) async {
    final joinedSquads = await getJoinedSquads();
    final activeSquad = await getActiveSquad();
    final localEntry = await computeLocalMetrics();
    final isSignedIn = _currentUserReader() != null;
    var isOfflineOrCached = false;
    List<ScoreboardEntry> remoteEntries;

    if (forceRemotePublish && isSignedIn) {
      await publishLocalMetricsSilently();
    }

    try {
      remoteEntries = await _remoteStore.fetchLeaderboard();
      await _saveCachedEntries(remoteEntries);
    } catch (e) {
      debugPrint('Scoreboard fetch fell back to cache: $e');
      isOfflineOrCached = true;
      remoteEntries = await _loadCachedEntries();
    }

    if (!isSignedIn) {
      isOfflineOrCached = true;
    }

    final mergedByUid = <String, ScoreboardEntry>{};
    for (final entry in remoteEntries) {
      if (entry.uid.isEmpty || entry.uid == localEntry.uid) continue;
      mergedByUid[entry.uid] = entry.copyWith(isCurrentUser: false);
    }
    mergedByUid[localEntry.uid] = localEntry.copyWith(isCurrentUser: true);

    final ranked = ScoreboardCalculator.rankEntries(
      entries: mergedByUid.values.toList(),
      category: category,
      filter: filter,
      squadCode: localEntry.squadCode,
    );

    final rankIndex = ranked.indexWhere((e) => e.isCurrentUser);
    final currentUserRank = rankIndex >= 0 ? rankIndex + 1 : 1;

    return ScoreboardDashboardData(
      currentUserEntry: localEntry,
      rankedEntries: ranked,
      currentUserRank: currentUserRank,
      joinedSquads: joinedSquads,
      squadCode: localEntry.squadCode,
      activeSquad: activeSquad,
      isOfflineOrCached: isOfflineOrCached,
      isSignedIn: isSignedIn,
    );
  }

  Future<Map<String, String>> _loadKnownSquads(SharedPreferences prefs) async {
    try {
      final raw = prefs.getString(kScoreboardKnownSquadsPrefKey);
      if (raw == null || raw.isEmpty) return <String, String>{};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return <String, String>{};
      final map = <String, String>{};
      for (final entry in decoded.entries) {
        final code = ScoreboardCalculator.normalizeSquadCode('${entry.key}');
        final name = '${entry.value}'.trim();
        if (code != null && name.isNotEmpty) {
          map[code] = name;
        }
      }
      return map;
    } catch (e) {
      debugPrint('Failed loading known squads: $e');
      return <String, String>{};
    }
  }

  Future<void> _saveJoinedSquads(
    SharedPreferences prefs,
    List<SquadInfo> squads, {
    required SquadInfo? activeSquad,
    required Map<String, String> known,
  }) async {
    try {
      await prefs.setString(
        kScoreboardJoinedSquadsPrefKey,
        jsonEncode(squads.map((s) => s.toJson()).toList()),
      );
      if (activeSquad != null) {
        await prefs.setString(
          kScoreboardActiveSquadCodePrefKey,
          activeSquad.code,
        );
        await prefs.setString(kScoreboardSquadCodePrefKey, activeSquad.code);
        await prefs.setString(kScoreboardSquadNamePrefKey, activeSquad.name);
      } else {
        await prefs.remove(kScoreboardActiveSquadCodePrefKey);
        await prefs.remove(kScoreboardSquadCodePrefKey);
        await prefs.remove(kScoreboardSquadNamePrefKey);
      }

      final updatedKnown = <String, String>{
        ...known,
        for (final squad in squads) squad.code: squad.name,
      };
      await prefs.setString(
        kScoreboardKnownSquadsPrefKey,
        jsonEncode(updatedKnown),
      );
    } catch (e) {
      debugPrint('Failed saving joined squads: $e');
    }
  }

  Future<List<ScoreboardEntry>> _loadCachedEntries() async {
    try {
      final prefs = await _getPrefs();
      final raw = prefs.getString(kScoreboardCachedEntriesPrefKey);
      if (raw == null || raw.isEmpty) return const <ScoreboardEntry>[];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <ScoreboardEntry>[];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(ScoreboardEntry.fromJson)
          .toList();
    } catch (e) {
      debugPrint('Failed reading cached scoreboard entries: $e');
      return const <ScoreboardEntry>[];
    }
  }

  Future<void> _saveCachedEntries(List<ScoreboardEntry> entries) async {
    try {
      final prefs = await _getPrefs();
      final encoded = jsonEncode(entries.map((e) => e.toJson()).toList());
      await prefs.setString(kScoreboardCachedEntriesPrefKey, encoded);
    } catch (e) {
      debugPrint('Failed caching scoreboard entries: $e');
    }
  }
}
