import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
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

/// Preference key flagging pending offline squad stats that must flush on reconnect.
const String kScoreboardDirtySyncPrefKey = 'dirty_squad_sync';

/// Preference key storing known `{squadCode: squadName}` mappings locally.
const String kScoreboardKnownSquadsPrefKey = 'scoreboard_known_squads';

/// Preference key caching computed daily/overall scoreboard metrics per account.
const String kScoreboardCachedMetricsPrefKey = 'scoreboard_cached_metrics';

/// Global marker preventing legacy un-prefixed squad data from leaking to a second account.
const String kScoreboardLegacyClaimedByPrefKey = 'scoreboard_legacy_claimed_by';

/// Preference key caching the last fetched squad members per squad code.
const String kScoreboardCachedSquadPrefixPrefKey = 'scoreboard_cached_squad_';

/// Maximum members permitted in a single private squad.
const int kMaxSquadMembers = 20;

/// Exception thrown for invalid, missing, or full squad join attempts.
class SquadJoinException implements Exception {
  const SquadJoinException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Builds an account-namespaced SharedPreferences key for scoreboard/squad state.
String scoreboardScopedKey(String accountKey, String baseKey) =>
    '${accountKey}_$baseKey';

/// Remote storage abstraction for private squad metadata & member rankings.
abstract interface class ScoreboardRemoteStore {
  Future<SquadInfo?> fetchSquadByCode(String code);

  /// Creates `squads/{code}` if [squad.code] does not collide remotely.
  /// Returns `true` when created, `false` on code collision.
  Future<bool> createOrVerifySquad(SquadInfo squad);

  /// Returns current member document count for `squads/{squadCode}/members`.
  Future<int> getSquadMemberCount(String squadCode);

  /// Upserts a member entry at `squads/{squadCode}/members/{uid}`.
  Future<void> upsertSquadMember(
    String squadCode,
    ScoreboardEntry entry, {
    int? updatedMemberCount,
  });

  /// Removes a member entry from `squads/{squadCode}/members/{uid}`.
  /// When [recordKick] is true, adds the target member key & email to
  /// `squads/{squadCode}.kickedMemberIds` so the kicked user cannot resurrect
  /// their deleted doc.
  Future<void> removeSquadMember(
    String squadCode,
    String uid, {
    bool recordKick = false,
    String? targetEmail,
  });

  /// Removes [identifiers] from `squads/{squadCode}.kickedMemberIds` when a
  /// user intentionally re-joins via invite code.
  Future<void> clearMemberKicked(String squadCode, List<String> identifiers);

  /// Streams real-time members from `squads/{squadCode}/members`.
  Stream<List<ScoreboardEntry>> watchSquadMembers(String squadCode);
}

class _FirestoreScoreboardStore implements ScoreboardRemoteStore {
  Future<bool> _ensureInitialized() async {
    if (Firebase.apps.isNotEmpty) return true;

    try {
      await Firebase.initializeApp();
      return Firebase.apps.isNotEmpty;
    } catch (e) {
      debugPrint('Firebase Scoreboard unavailable (offline/unconfigured): $e');
      return false;
    }
  }

  Future<User> _ensureAuthenticatedUser() async {
    if (Firebase.apps.isEmpty) {
      throw StateError('Firebase is not initialized.');
    }
    var user = FirebaseAuth.instance.currentUser;
    if (user != null) return user;

    try {
      final credential = await FirebaseAuth.instance.signInAnonymously();
      user = credential.user ?? FirebaseAuth.instance.currentUser;
    } catch (e) {
      debugPrint('Firebase anonymous auth fallback failed: $e');
    }

    if (user == null) {
      throw StateError('Firebase Auth not signed in');
    }
    return user;
  }

  @override
  Future<SquadInfo?> fetchSquadByCode(String code) async {
    final normalized = ScoreboardCalculator.normalizeSquadCode(code);
    if (normalized == null) return null;
    final ready = await _ensureInitialized();
    if (!ready) {
      throw StateError('Firebase is not initialized.');
    }
    await _ensureAuthenticatedUser();

    final doc = await FirebaseFirestore.instance
        .collection('squads')
        .doc(normalized)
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
    final authUser = await _ensureAuthenticatedUser();

    final docRef =
        FirebaseFirestore.instance.collection('squads').doc(squad.code);
    final existing = await docRef.get();
    if (existing.exists) {
      return false;
    }

    await docRef.set(<String, dynamic>{
      'name': squad.name,
      'code': squad.code,
      'leaderUid': squad.leaderUid ?? authUser.uid,
      'createdBy': squad.leaderUid ?? authUser.uid,
      'createdByUserId': squad.createdByUserId ?? authUser.uid,
      'createdAt': FieldValue.serverTimestamp(),
      'memberCount': 1,
    });
    return true;
  }

  @override
  Future<int> getSquadMemberCount(String squadCode) async {
    final normalized = ScoreboardCalculator.normalizeSquadCode(squadCode);
    if (normalized == null) return 0;
    final ready = await _ensureInitialized();
    if (!ready) {
      throw StateError('Firebase is not initialized.');
    }
    await _ensureAuthenticatedUser();

    final snapshot = await FirebaseFirestore.instance
        .collection('squads')
        .doc(normalized)
        .collection('members')
        .get();
    return snapshot.docs.length;
  }

  @override
  Future<void> upsertSquadMember(
    String squadCode,
    ScoreboardEntry entry, {
    int? updatedMemberCount,
  }) async {
    final normalized = ScoreboardCalculator.normalizeSquadCode(squadCode);
    if (normalized == null) return;
    final ready = await _ensureInitialized();
    if (!ready) return;
    final authUser = await _ensureAuthenticatedUser();

    final memberKey = entry.uid.trim().isNotEmpty ? entry.uid.trim() : authUser.uid;
    final membersRef = FirebaseFirestore.instance
        .collection('squads')
        .doc(normalized)
        .collection('members');

    final payload = <String, dynamic>{
      'uid': memberKey,
      'authUid': authUser.uid,
      'displayName': entry.displayName,
      if (entry.email != null) 'email': entry.email,
      if (entry.photoUrl != null) 'photoUrl': entry.photoUrl,
      'tasksCompleted': entry.tasksCompleted,
      'focusMinutes': entry.focusMinutes,
      'streak': entry.currentStreakDays,
      'currentStreakDays': entry.currentStreakDays,
      'completionRatePercent': entry.completionRatePercent,
      'overallScore': entry.overallScore,
      'role': entry.role,
      'squadCode': normalized,
      'updatedAt': FieldValue.serverTimestamp(),
      'updatedAtMs': entry.updatedAtMs,
    };

    await membersRef.doc(memberKey).set(payload, SetOptions(merge: true));

    // Clean up any stale duplicate member docs sharing the same email under
    // an older ephemeral FirebaseAuth UID.
    var deletedDuplicates = 0;
    final normalizedEmail = entry.email?.trim().toLowerCase();
    if (normalizedEmail != null && normalizedEmail.isNotEmpty) {
      try {
        final existingDocs = await membersRef.get();
        for (final doc in existingDocs.docs) {
          if (doc.id == memberKey) continue;
          final docEmail =
              (doc.data()['email'] as String?)?.trim().toLowerCase();
          if (docEmail == normalizedEmail) {
            await doc.reference.delete();
            deletedDuplicates++;
          }
        }
        if (deletedDuplicates > 0) {
          await FirebaseFirestore.instance
              .collection('squads')
              .doc(normalized)
              .set(<String, dynamic>{
            'memberCount': existingDocs.docs.length - deletedDuplicates,
          }, SetOptions(merge: true));
        }
      } catch (e) {
        debugPrint('Duplicate squad member cleanup skipped: $e');
      }
    }

    if (updatedMemberCount != null && deletedDuplicates == 0) {
      await FirebaseFirestore.instance
          .collection('squads')
          .doc(normalized)
          .set(<String, dynamic>{
        'memberCount': updatedMemberCount,
      }, SetOptions(merge: true));
    }
  }

  @override
  Future<void> removeSquadMember(
    String squadCode,
    String uid, {
    bool recordKick = false,
    String? targetEmail,
  }) async {
    final normalized = ScoreboardCalculator.normalizeSquadCode(squadCode);
    final trimmedUid = uid.trim();
    if (normalized == null || trimmedUid.isEmpty) return;
    final ready = await _ensureInitialized();
    if (!ready) return;
    await _ensureAuthenticatedUser();

    final squadRef =
        FirebaseFirestore.instance.collection('squads').doc(normalized);
    final membersRef = squadRef.collection('members');

    final normalizedTargetEmail = targetEmail?.trim().toLowerCase();
    final kickIdentifiers = <String>{
      trimmedUid,
      if (normalizedTargetEmail != null && normalizedTargetEmail.isNotEmpty)
        normalizedTargetEmail,
    };

    var deletedCount = 0;
    try {
      final allMembers = await membersRef.get();
      for (final doc in allMembers.docs) {
        final data = doc.data();
        final docUid = (data['uid'] as String?)?.trim();
        final docEmail = (data['email'] as String?)?.trim().toLowerCase();
        final matchesTarget = doc.id == trimmedUid ||
            docUid == trimmedUid ||
            (normalizedTargetEmail != null &&
                normalizedTargetEmail.isNotEmpty &&
                docEmail == normalizedTargetEmail);
        if (matchesTarget) {
          if (docEmail != null && docEmail.isNotEmpty) {
            kickIdentifiers.add(docEmail);
          }
          if (docUid != null && docUid.isNotEmpty) {
            kickIdentifiers.add(docUid);
          }
          kickIdentifiers.add(doc.id);
          await doc.reference.delete();
          deletedCount++;
        }
      }
    } catch (e) {
      debugPrint('Member query delete fallback: $e');
      await membersRef.doc(trimmedUid).delete();
      deletedCount = 1;
    }

    try {
      final updates = <String, dynamic>{
        if (deletedCount > 0)
          'memberCount': FieldValue.increment(-deletedCount),
        if (recordKick && kickIdentifiers.isNotEmpty)
          'kickedMemberIds': FieldValue.arrayUnion(kickIdentifiers.toList()),
      };
      if (updates.isNotEmpty) {
        await squadRef.set(updates, SetOptions(merge: true));
      }
    } catch (e) {
      debugPrint('Squad kick/memberCount update skipped: $e');
    }
  }

  @override
  Future<void> clearMemberKicked(
    String squadCode,
    List<String> identifiers,
  ) async {
    final normalized = ScoreboardCalculator.normalizeSquadCode(squadCode);
    final cleaned = identifiers
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList(growable: false);
    if (normalized == null || cleaned.isEmpty) return;
    final ready = await _ensureInitialized();
    if (!ready) return;
    await _ensureAuthenticatedUser();

    try {
      await FirebaseFirestore.instance
          .collection('squads')
          .doc(normalized)
          .set(<String, dynamic>{
        'kickedMemberIds': FieldValue.arrayRemove(cleaned),
      }, SetOptions(merge: true));
    } catch (e) {
      debugPrint('clearMemberKicked skipped: $e');
    }
  }

  @override
  Stream<List<ScoreboardEntry>> watchSquadMembers(String squadCode) async* {
    final normalized = ScoreboardCalculator.normalizeSquadCode(squadCode);
    if (normalized == null) {
      yield const <ScoreboardEntry>[];
      return;
    }
    final ready = await _ensureInitialized();
    if (!ready) {
      throw StateError('Firebase is not initialized.');
    }
    await _ensureAuthenticatedUser();

    yield* FirebaseFirestore.instance
        .collection('squads')
        .doc(normalized)
        .collection('members')
        .orderBy('focusMinutes', descending: true)
        .snapshots()
        .map((snapshot) {
      final members = snapshot.docs
          .map(
            (doc) => ScoreboardEntry.fromJson(<String, dynamic>{
              ...doc.data(),
              'uid': doc.id,
            }),
          )
          .toList();
      members.sort((a, b) {
        final focusCmp = b.focusMinutes.compareTo(a.focusMinutes);
        if (focusCmp != 0) return focusCmp;
        return b.tasksCompleted.compareTo(a.tasksCompleted);
      });
      return members;
    });
  }
}

final scoreboardRemoteStoreProvider = Provider<ScoreboardRemoteStore>((ref) {
  return _FirestoreScoreboardStore();
});

final scoreboardSyncServiceProvider = Provider<ScoreboardSyncService>((ref) {
  final accountKey = ref.watch(activeAccountKeyProvider);
  final service = ScoreboardSyncService(
    db: ref.watch(appDatabaseProvider),
    remoteStore: ref.watch(scoreboardRemoteStoreProvider),
    currentUserReader: () =>
        ref.mounted ? ref.read(googleAuthProvider).currentUser : null,
    remoteUidReader: () {
      try {
        if (Firebase.apps.isEmpty) return null;
        return FirebaseAuth.instance.currentUser?.uid;
      } catch (_) {
        return null;
      }
    },
    accountKey: accountKey,
    nowProvider: ref.watch(nowProvider),
  );
  ref.onDispose(service.dispose);
  return service;
});

/// Computes local Flow Mode scoreboard statistics from Drift and synchronizes
/// rankings with Cloud Firestore while remaining 100% offline-first.
class ScoreboardSyncService {
  ScoreboardSyncService({
    required this._db,
    required this._remoteStore,
    required this._currentUserReader,
    String? Function()? remoteUidReader,
    String? accountKey,
    Future<SharedPreferences> Function()? prefsLoader,
    DateTime Function()? nowProvider,
  })  : _remoteUidReader = remoteUidReader ?? (() => null),
        _explicitAccountKey = accountKey,
        _prefsLoader = prefsLoader ?? SharedPreferences.getInstance,
        _now = nowProvider ?? DateTime.now;

  final AppDatabase _db;
  final ScoreboardRemoteStore _remoteStore;
  final GoogleUserSummary? Function() _currentUserReader;
  final String? Function() _remoteUidReader;
  final String? _explicitAccountKey;
  final Future<SharedPreferences> Function() _prefsLoader;
  final DateTime Function() _now;
  final StreamController<void> _metricsUpdatedController =
      StreamController<void>.broadcast();
  final Set<StreamSubscription<dynamic>> _activeSubscriptions =
      <StreamSubscription<dynamic>>{};
  String? _lastSyncError;
  String? _pendingKickedSquadName;

  /// Latest non-blocking remote sync error, if any.
  String? get lastSyncError => _lastSyncError;

  /// Deterministic Firestore-safe member document ID derived from the signed-in
  /// Google account so re-login with a new anonymous FirebaseAuth UID never
  /// creates duplicate rows or strips squad leadership.
  static String _stableMemberKey(GoogleUserSummary user) {
    final rawId = user.id.trim();
    if (rawId.isNotEmpty) {
      final sanitizedId = rawId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      if (sanitizedId.isNotEmpty) return sanitizedId;
    }
    final sanitizedEmail = user.email
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return sanitizedEmail.isNotEmpty ? sanitizedEmail : 'local_user';
  }

  String get _resolvedUid {
    final user = _currentUserReader();
    if (user != null) return _stableMemberKey(user);
    return _remoteUidReader() ?? 'local_user';
  }

  /// Cancels active Firestore stream subscriptions and clears cached squad
  /// member entries (invoked on sign-out or account switch).
  Future<void> clearCachedSquadStateAndCancelStreams() async {
    _lastSyncError = null;
    final subs = _activeSubscriptions.toList(growable: false);
    _activeSubscriptions.clear();
    for (final sub in subs) {
      await sub.cancel();
    }
    try {
      final prefs = await _getPrefs();
      final prefix = _k(kScoreboardCachedSquadPrefixPrefKey);
      for (final key in prefs.getKeys().toList(growable: false)) {
        if (key.startsWith(prefix) ||
            key == _k(kScoreboardCachedMetricsPrefKey)) {
          await prefs.remove(key);
        }
      }
    } catch (e) {
      debugPrint('Failed clearing cached squad state: $e');
    }
  }

  Future<void> dispose() async {
    final subs = _activeSubscriptions.toList(growable: false);
    _activeSubscriptions.clear();
    for (final sub in subs) {
      await sub.cancel();
    }
    await _metricsUpdatedController.close();
  }

  String _friendlySyncError(Object error) {
    final raw = error.toString();
    if (raw.contains('Firebase Auth not signed in') ||
        raw.contains('Firebase user not signed in')) {
      return 'Firebase Auth not signed in';
    }
    if (raw.contains('permission-denied') ||
        raw.contains('PERMISSION_DENIED')) {
      try {
        if (Firebase.apps.isNotEmpty &&
            FirebaseAuth.instance.currentUser == null) {
          return 'Firebase Auth not signed in';
        }
      } catch (_) {}
      return 'Permission denied by Firestore rules';
    }
    if (raw.contains('Firebase is not initialized')) {
      return 'Cloud sync unavailable on this device';
    }
    if (raw.contains('unavailable') || raw.contains('network')) {
      return 'Offline — queued for next sync';
    }
    return 'Cloud sync unavailable right now';
  }

  String get _accountKey =>
      _explicitAccountKey ?? accountNamespaceKey(_currentUserReader());

  String _k(String baseKey) => scoreboardScopedKey(_accountKey, baseKey);

  Future<SharedPreferences>? _prefsFuture;
  Future<SharedPreferences> _getPrefs() => _prefsFuture ??= _prefsLoader();

  Future<void> _claimLegacySquadPrefsIfNeeded(SharedPreferences prefs) async {
    if (_accountKey == kOfflineGuestAccountKey) return;
    if (prefs.getString(kScoreboardLegacyClaimedByPrefKey) != null) return;
    final hasScoped = prefs.containsKey(_k(kScoreboardJoinedSquadsPrefKey)) ||
        prefs.containsKey(_k(kScoreboardSquadCodePrefKey));
    if (hasScoped) return;

    final legacyJoined = prefs.getString(kScoreboardJoinedSquadsPrefKey);
    final legacyActive = prefs.getString(kScoreboardActiveSquadCodePrefKey);
    final legacyCode = prefs.getString(kScoreboardSquadCodePrefKey);
    final legacyName = prefs.getString(kScoreboardSquadNamePrefKey);
    final legacyKnown = prefs.getString(kScoreboardKnownSquadsPrefKey);

    if (legacyJoined == null && legacyCode == null) return;

    await prefs.setString(kScoreboardLegacyClaimedByPrefKey, _accountKey);
    if (legacyJoined != null) {
      await prefs.setString(_k(kScoreboardJoinedSquadsPrefKey), legacyJoined);
      await prefs.remove(kScoreboardJoinedSquadsPrefKey);
    }
    if (legacyActive != null) {
      await prefs.setString(_k(kScoreboardActiveSquadCodePrefKey), legacyActive);
      await prefs.remove(kScoreboardActiveSquadCodePrefKey);
    }
    if (legacyCode != null) {
      await prefs.setString(_k(kScoreboardSquadCodePrefKey), legacyCode);
      await prefs.remove(kScoreboardSquadCodePrefKey);
    }
    if (legacyName != null) {
      await prefs.setString(_k(kScoreboardSquadNamePrefKey), legacyName);
      await prefs.remove(kScoreboardSquadNamePrefKey);
    }
    if (legacyKnown != null) {
      await prefs.setString(_k(kScoreboardKnownSquadsPrefKey), legacyKnown);
      await prefs.remove(kScoreboardKnownSquadsPrefKey);
    }
  }

  /// Loads all squads the user currently belongs to, migrating any legacy
  /// single-squad preference once for the primary signed-in account.
  Future<List<SquadInfo>> getJoinedSquads() async {
    try {
      final prefs = await _getPrefs();
      await _claimLegacySquadPrefsIfNeeded(prefs);
      final known = await _loadKnownSquads(prefs);
      final rawList = prefs.getString(_k(kScoreboardJoinedSquadsPrefKey));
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
          prefs.getString(_k(kScoreboardActiveSquadCodePrefKey)) ??
              prefs.getString(_k(kScoreboardSquadCodePrefKey)),
        );
        if (legacyCode != null) {
          final savedName =
              prefs.getString(_k(kScoreboardSquadNamePrefKey))?.trim();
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
        prefs.getString(_k(kScoreboardActiveSquadCodePrefKey)) ??
            prefs.getString(_k(kScoreboardSquadCodePrefKey)),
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

    SquadInfo? createdSquad;
    for (var attempt = 0; attempt < 5; attempt++) {
      final candidateCode = ScoreboardCalculator.generateSevenCharSquadCode();
      final alreadyUsed = known.containsKey(candidateCode) ||
          joined.any((s) => s.code == candidateCode);
      if (alreadyUsed && attempt < 4) {
        continue;
      }
      final leaderUid = _resolvedUid;
      final candidate = SquadInfo(
        code: candidateCode,
        name: boundedName,
        createdByUserId: leaderUid,
        leaderUid: leaderUid,
      );

      var uniqueRemotely = true;
      try {
        uniqueRemotely = await _remoteStore.createOrVerifySquad(candidate);
      } catch (e) {
        _lastSyncError = _friendlySyncError(e);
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
    await syncStatsToAllJoinedSquads();
    return squad;
  }

  /// Validates and joins an existing squad using a 7-character invite code.
  ///
  /// Rejects non-existent squad codes and squads at the 20-member limit.
  Future<SquadInfo> joinSquad(String inviteCode) async {
    final normalized = ScoreboardCalculator.normalizeSquadCode(inviteCode);
    if (normalized == null) {
      throw const SquadJoinException(
        'Enter a valid 7-character alphanumeric squad code.',
      );
    }

    final prefs = await _getPrefs();
    final known = await _loadKnownSquads(prefs);
    final joined = (await getJoinedSquads()).toList(growable: true);
    final alreadyJoined = joined.any((s) => s.code == normalized);

    final SquadInfo? remoteSquad;
    try {
      remoteSquad = await _remoteStore.fetchSquadByCode(normalized);
    } catch (e) {
      final friendly = _friendlySyncError(e);
      _lastSyncError = friendly;
      debugPrint('Remote squad lookup failed: $e');
      if (friendly == 'Firebase Auth not signed in') {
        throw const SquadJoinException('Firebase Auth not signed in');
      }
      throw const SquadJoinException(
        'Could not verify squad code right now. Check your connection and try again.',
      );
    }

    if (remoteSquad == null) {
      throw const SquadJoinException(
        'Squad not found. Check the 7-character code.',
      );
    }

    if (!alreadyJoined) {
      final memberCount = await _remoteStore.getSquadMemberCount(normalized);
      if (memberCount >= kMaxSquadMembers) {
        throw const SquadJoinException(
          'This squad is full (20/20 members).',
        );
      }
    }

    final resolvedName = remoteSquad.name.trim().isNotEmpty
        ? remoteSquad.name.trim()
        : (known[normalized] ?? 'Squad $normalized');
    final squad = SquadInfo(
      code: normalized,
      name: resolvedName,
      createdByUserId: remoteSquad.createdByUserId,
      leaderUid: remoteSquad.effectiveLeaderUid,
      memberCount: remoteSquad.memberCount,
      createdAtMs: remoteSquad.createdAtMs,
    );

    final existingIdx = joined.indexWhere((s) => s.code == squad.code);
    if (existingIdx >= 0) {
      joined[existingIdx] = squad;
    } else {
      joined.add(squad);
    }
    await _saveJoinedSquads(prefs, joined, activeSquad: squad, known: known);
    final user = _currentUserReader();
    if (user != null) {
      try {
        await _remoteStore.clearMemberKicked(
          normalized,
          <String>[
            _resolvedUid,
            if (user.email.trim().isNotEmpty) user.email.trim().toLowerCase(),
          ],
        );
      } catch (e) {
        debugPrint('clearMemberKicked on join skipped: $e');
      }
    }
    await syncStatsToAllJoinedSquads(
      updatedMemberCountForSquad: !alreadyJoined
          ? <String, int>{normalized: remoteSquad.memberCount + 1}
          : const <String, int>{},
    );
    return squad;
  }

  /// Backward-compatible alias forwarding to [joinSquad].
  Future<SquadInfo> joinSquadByCode(String rawCode) => joinSquad(rawCode);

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
    await syncStatsToAllJoinedSquads();
    return target;
  }

  /// Leaves the squad identified by [code], deletes the member doc remotely,
  /// removes it from local preferences, and switches to the next joined squad.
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
    await prefs.remove(_k('$kScoreboardCachedSquadPrefixPrefKey$normalized'));

    final user = _currentUserReader();
    if (user != null) {
      try {
        await _remoteStore.removeSquadMember(normalized, _resolvedUid);
      } catch (e) {
        debugPrint('Remote squad member removal skipped: $e');
      }
    }
    await syncStatsToAllJoinedSquads();
    return nextActive;
  }

  /// Removes [targetMemberUid] from [squadCode] when invoked by the squad
  /// leader, preventing non-leaders or self-kicks.
  Future<void> kickMember({
    required String squadCode,
    required String targetMemberUid,
  }) async {
    final normalized = ScoreboardCalculator.normalizeSquadCode(squadCode);
    if (normalized == null) {
      throw ArgumentError('Invalid 7-character squad code.');
    }

    final callerUid = _resolvedUid;
    final googleId = _currentUserReader()?.id;
    if (targetMemberUid == callerUid ||
        (googleId != null && targetMemberUid == googleId)) {
      throw ArgumentError('Squad leader cannot kick themselves.');
    }

    final joined = await getJoinedSquads();
    SquadInfo? targetSquad;
    for (final s in joined) {
      if (s.code == normalized) {
        targetSquad = s;
        break;
      }
    }
    targetSquad ??= await _remoteStore.fetchSquadByCode(normalized);
    final leaderUid = targetSquad?.effectiveLeaderUid;

    final isLeader = leaderUid != null &&
        (leaderUid == callerUid ||
            (googleId != null && leaderUid == googleId));
    if (!isLeader) {
      throw StateError('Only the squad leader can kick members.');
    }

    String? targetEmail;
    final normalizedTarget = targetMemberUid.trim().toLowerCase();
    try {
      final cachedMembers = await _loadCachedSquadEntries(normalized);
      for (final m in cachedMembers) {
        if ((m.uid == targetMemberUid ||
                m.uid.trim().toLowerCase() == normalizedTarget ||
                (m.email != null &&
                    m.email!.trim().toLowerCase() == normalizedTarget)) &&
            m.email != null) {
          targetEmail = m.email!.trim().toLowerCase();
          break;
        }
      }
    } catch (_) {}

    await _remoteStore.removeSquadMember(
      normalized,
      targetMemberUid,
      recordKick: true,
      targetEmail: targetEmail,
    );
    if (!_metricsUpdatedController.isClosed) {
      _metricsUpdatedController.add(null);
    }
  }

  Future<void> _removeLocalSquadMembership(String code) async {
    final prefs = await _getPrefs();
    final known = await _loadKnownSquads(prefs);
    final currentActive = await getActiveSquad();
    final remaining = (await getJoinedSquads())
        .where((s) => s.code != code)
        .toList(growable: false);
    final nextActive = remaining.isEmpty
        ? null
        : (currentActive != null && currentActive.code != code
            ? remaining.firstWhere(
                (s) => s.code == currentActive.code,
                orElse: () => remaining.first,
              )
            : remaining.first);
    await _saveJoinedSquads(
      prefs,
      remaining,
      activeSquad: nextActive,
      known: known,
    );
    await prefs.remove(_k('$kScoreboardCachedSquadPrefixPrefKey$code'));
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

    final computed = ScoreboardEntry(
      uid: _resolvedUid,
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

    unawaited(_saveCachedMetrics(computed));
    return computed;
  }

  Future<void> _saveCachedMetrics(ScoreboardEntry entry) async {
    try {
      final prefs = await _getPrefs();
      await prefs.setString(
        _k(kScoreboardCachedMetricsPrefKey),
        jsonEncode(entry.toJson()),
      );
    } catch (e) {
      debugPrint('Failed caching account scoreboard metrics: $e');
    }
  }

  /// Marks that local stats changed while offline or unauthenticated so the
  /// next resume / leaderboard mount flushes them automatically.
  Future<void> markDirtySquadSync() async {
    try {
      final prefs = await _getPrefs();
      await prefs.setBool(_k(kScoreboardDirtySyncPrefKey), true);
    } catch (_) {}
  }

  /// Returns `true` if there are queued offline squad stats waiting to sync.
  Future<bool> hasDirtySquadSync() async {
    try {
      final prefs = await _getPrefs();
      return prefs.getBool(_k(kScoreboardDirtySyncPrefKey)) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Flushes [syncStatsToAllJoinedSquads] only when [hasDirtySquadSync] is true.
  Future<void> flushPendingSquadSync() async {
    if (await hasDirtySquadSync()) {
      await syncStatsToAllJoinedSquads();
    }
  }

  Future<void> _setDirtySquadSync(bool dirty) async {
    try {
      final prefs = await _getPrefs();
      if (dirty) {
        await prefs.setBool(_k(kScoreboardDirtySyncPrefKey), true);
      } else {
        await prefs.remove(_k(kScoreboardDirtySyncPrefKey));
      }
    } catch (_) {}
  }

  /// Upserts the signed-in user's live stats strictly into every private squad
  /// they belong to (`squads/{code}/members/{uid}`), absorbing offline errors
  /// gracefully while surfacing any diagnostic status and queuing retries.
  Future<void> syncStatsToAllJoinedSquads({
    Map<String, int> updatedMemberCountForSquad = const <String, int>{},
  }) async {
    try {
      final user = _currentUserReader();
      if (user == null) return;
      final joinedSquads = await getJoinedSquads();
      if (joinedSquads.isEmpty) {
        _lastSyncError = null;
        await _setDirtySquadSync(false);
        return;
      }

      if (Firebase.apps.isNotEmpty &&
          FirebaseAuth.instance.currentUser == null) {
        _lastSyncError = 'Firebase Auth not signed in';
        await _setDirtySquadSync(true);
        return;
      }

      final localEntry = await computeLocalMetrics();
      for (final squad in joinedSquads) {
        final remoteSquad = await _remoteStore.fetchSquadByCode(squad.code);
        if (remoteSquad == null) {
          await _removeLocalSquadMembership(squad.code);
          continue;
        }
        if (remoteSquad.isMemberKicked(
          memberKey: _resolvedUid,
          email: user.email,
        )) {
          _pendingKickedSquadName = squad.name;
          await _removeLocalSquadMembership(squad.code);
          continue;
        }

        final leaderUid = squad.effectiveLeaderUid;
        final isLeader = leaderUid != null &&
            (leaderUid == _resolvedUid || leaderUid == user.id);
        await _remoteStore.upsertSquadMember(
          squad.code,
          localEntry.copyWith(role: isLeader ? 'leader' : 'member'),
          updatedMemberCount: updatedMemberCountForSquad[squad.code],
        );
      }
      _lastSyncError = null;
      await _setDirtySquadSync(false);
    } catch (e) {
      _lastSyncError = _friendlySyncError(e);
      await _setDirtySquadSync(true);
      debugPrint('Squad stats publish skipped (offline mode): $e');
    } finally {
      if (!_metricsUpdatedController.isClosed) {
        _metricsUpdatedController.add(null);
      }
    }
  }

  /// Backward-compatible alias for [syncStatsToAllJoinedSquads].
  Future<void> syncCurrentUserStats() => syncStatsToAllJoinedSquads();

  /// Backward-compatible alias for [syncStatsToAllJoinedSquads].
  Future<void> publishLocalMetricsSilently() => syncStatsToAllJoinedSquads();

  ScoreboardDashboardData _assembleDashboard({
    required ScoreboardCategory category,
    required ScoreboardEntry localEntry,
    required List<SquadInfo> joinedSquads,
    required SquadInfo? activeSquad,
    required List<ScoreboardEntry> squadMembers,
    required bool isOfflineOrCached,
    String? kickedFromSquadName,
  }) {
    final isSignedIn = _currentUserReader() != null;
    final googleId = _currentUserReader()?.id;
    final mergedByUid = <String, ScoreboardEntry>{};

    if (activeSquad != null) {
      final leaderUid = activeSquad.effectiveLeaderUid;
      final selfIsLeader = leaderUid != null &&
          (leaderUid == localEntry.uid ||
              (googleId != null && leaderUid == googleId));
      for (final entry in squadMembers) {
        if (entry.uid.isEmpty ||
            entry.uid == localEntry.uid ||
            (googleId != null && entry.uid == googleId)) {
          continue;
        }
        final entryIsLeader = entry.isLeader ||
            (leaderUid != null && entry.uid == leaderUid);
        mergedByUid[entry.uid] = entry.copyWith(
          isCurrentUser: false,
          role: entryIsLeader ? 'leader' : entry.role,
        );
      }
      mergedByUid[localEntry.uid] = localEntry.copyWith(
        isCurrentUser: true,
        role: selfIsLeader ? 'leader' : 'member',
      );
    }

    final ranked = activeSquad == null
        ? const <ScoreboardEntry>[]
        : ScoreboardCalculator.rankEntries(
            entries: mergedByUid.values.toList(),
            category: category,
            squadCode: activeSquad.code,
          );

    final rankIndex = ranked.indexWhere((e) => e.isCurrentUser);
    final currentUserRank = rankIndex >= 0 ? rankIndex + 1 : 1;

    return ScoreboardDashboardData(
      currentUserEntry: localEntry,
      rankedEntries: ranked,
      currentUserRank: currentUserRank,
      joinedSquads: joinedSquads,
      squadCode: activeSquad?.code,
      activeSquad: activeSquad,
      isOfflineOrCached: isOfflineOrCached || !isSignedIn,
      isSignedIn: isSignedIn,
      syncError: _lastSyncError,
      kickedFromSquadName: kickedFromSquadName,
    );
  }

  /// Streams real-time member rankings from `squads/{activeSquadCode}/members`
  /// merged with the current account's live local Drift statistics.
  Stream<ScoreboardDashboardData> watchDashboard({
    ScoreboardCategory category = ScoreboardCategory.focusHours,
  }) {
    late final StreamController<ScoreboardDashboardData> controller;
    StreamSubscription<List<ScoreboardEntry>>? squadSub;
    StreamSubscription<void>? metricsSub;
    var cancelled = false;

    controller = StreamController<ScoreboardDashboardData>(
      onCancel: () async {
        cancelled = true;
        if (squadSub != null) {
          _activeSubscriptions.remove(squadSub);
          await squadSub!.cancel();
        }
        if (metricsSub != null) {
          _activeSubscriptions.remove(metricsSub);
          await metricsSub!.cancel();
        }
      },
    );

    unawaited(() async {
      var joinedSquads = await getJoinedSquads();
      var activeSquad = await getActiveSquad();
      var localEntry = await computeLocalMetrics();
      var squadMembers = activeSquad != null
          ? await _loadCachedSquadEntries(activeSquad.code)
          : const <ScoreboardEntry>[];
      var isOffline = _currentUserReader() == null;
      String? subscribedCode;
      String? pendingKickedName;
      final seenSelfInStreamCodes = <String>{};

      void emit() {
        if (cancelled || controller.isClosed) return;
        final kicked = pendingKickedName ?? _pendingKickedSquadName;
        pendingKickedName = null;
        _pendingKickedSquadName = null;
        controller.add(
          _assembleDashboard(
            category: category,
            localEntry: localEntry,
            joinedSquads: joinedSquads,
            activeSquad: activeSquad,
            squadMembers: squadMembers,
            isOfflineOrCached: isOffline,
            kickedFromSquadName: kicked,
          ),
        );
      }

      late void Function(SquadInfo? squad) bindSquadStream;

      Future<void> handleAutoKicked(String code, SquadInfo kickedSquad) async {
        final prefs = await _getPrefs();
        final known = await _loadKnownSquads(prefs);
        final remaining = joinedSquads
            .where((s) => s.code != code)
            .toList(growable: false);
        final nextActive = remaining.isNotEmpty ? remaining.first : null;
        await _saveJoinedSquads(
          prefs,
          remaining,
          activeSquad: nextActive,
          known: known,
        );
        await prefs.remove(_k('$kScoreboardCachedSquadPrefixPrefKey$code'));
        joinedSquads = remaining;
        activeSquad = nextActive;
        pendingKickedName = kickedSquad.name;
        squadMembers = nextActive != null
            ? await _loadCachedSquadEntries(nextActive.code)
            : const <ScoreboardEntry>[];
        bindSquadStream(nextActive);
        emit();
      }

      bindSquadStream = (SquadInfo? squad) {
        final nextCode = squad?.code;
        if (nextCode == subscribedCode) return;
        subscribedCode = nextCode;
        final prevSub = squadSub;
        squadSub = null;
        if (prevSub != null) {
          _activeSubscriptions.remove(prevSub);
          unawaited(prevSub.cancel());
        }
        if (nextCode == null) {
          squadMembers = const <ScoreboardEntry>[];
          return;
        }

        final sub = _remoteStore.watchSquadMembers(nextCode).listen(
          (members) async {
            final activeUser = _currentUserReader();
            final googleId = activeUser?.id;
            final containsSelf = members.any(
              (m) =>
                  m.uid == localEntry.uid ||
                  (googleId != null && m.uid == googleId),
            );
            if (containsSelf) {
              seenSelfInStreamCodes.add(nextCode);
            }

            if (squad != null) {
              final remoteSquad = await _remoteStore
                  .fetchSquadByCode(nextCode)
                  .catchError((_) => null);
              final isExplicitlyKicked = remoteSquad != null &&
                  remoteSquad.isMemberKicked(
                    memberKey: localEntry.uid,
                    email: activeUser?.email,
                  );
              final disappearedAfterJoining = !containsSelf &&
                  seenSelfInStreamCodes.contains(nextCode) &&
                  remoteSquad != null;
              if (!cancelled && (isExplicitlyKicked || disappearedAfterJoining)) {
                seenSelfInStreamCodes.remove(nextCode);
                await handleAutoKicked(nextCode, squad);
                return;
              }
            }

            squadMembers = members;
            _lastSyncError = null;
            isOffline = false;
            unawaited(_saveCachedSquadEntries(nextCode, members));
            emit();
          },
          onError: (Object error, StackTrace stackTrace) {
            _lastSyncError = _friendlySyncError(error);
            isOffline = true;
            debugPrint('Squad members stream error: $error');
            emit();
          },
        );
        squadSub = sub;
        _activeSubscriptions.add(sub);
      };

      final mSub = _metricsUpdatedController.stream.listen((_) async {
        if (cancelled) return;
        joinedSquads = await getJoinedSquads();
        activeSquad = await getActiveSquad();
        localEntry = await computeLocalMetrics();
        if (activeSquad?.code != subscribedCode) {
          squadMembers = activeSquad != null
              ? await _loadCachedSquadEntries(activeSquad!.code)
              : const <ScoreboardEntry>[];
          bindSquadStream(activeSquad);
        }
        emit();
      });
      metricsSub = mSub;
      _activeSubscriptions.add(mSub);

      emit();
      bindSquadStream(activeSquad);
    }());

    return controller.stream;
  }

  /// Loads ranked squad data for the active squad, falling back cleanly to
  /// cached member snapshots and local Drift metrics offline.
  Future<ScoreboardDashboardData> loadDashboard({
    ScoreboardCategory category = ScoreboardCategory.focusHours,
    bool forceRemotePublish = false,
  }) async {
    final joinedSquads = await getJoinedSquads();
    final activeSquad = await getActiveSquad();
    final localEntry = await computeLocalMetrics();
    final isSignedIn = _currentUserReader() != null;
    var isOfflineOrCached = false;
    var squadMembers = const <ScoreboardEntry>[];

    if (forceRemotePublish && isSignedIn) {
      await syncStatsToAllJoinedSquads();
    }

    if (activeSquad != null) {
      try {
        squadMembers =
            await _remoteStore.watchSquadMembers(activeSquad.code).first;
        await _saveCachedSquadEntries(activeSquad.code, squadMembers);
        _lastSyncError = null;
      } catch (e) {
        _lastSyncError = _friendlySyncError(e);
        debugPrint('Squad stream snapshot fell back to cache: $e');
        isOfflineOrCached = true;
        squadMembers = await _loadCachedSquadEntries(activeSquad.code);
      }
    }

    return _assembleDashboard(
      category: category,
      localEntry: localEntry,
      joinedSquads: joinedSquads,
      activeSquad: activeSquad,
      squadMembers: squadMembers,
      isOfflineOrCached: isOfflineOrCached,
    );
  }

  Future<Map<String, String>> _loadKnownSquads(SharedPreferences prefs) async {
    try {
      final raw = prefs.getString(_k(kScoreboardKnownSquadsPrefKey));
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
        _k(kScoreboardJoinedSquadsPrefKey),
        jsonEncode(squads.map((s) => s.toJson()).toList()),
      );
      if (activeSquad != null) {
        await prefs.setString(
          _k(kScoreboardActiveSquadCodePrefKey),
          activeSquad.code,
        );
        await prefs.setString(_k(kScoreboardSquadCodePrefKey), activeSquad.code);
        await prefs.setString(_k(kScoreboardSquadNamePrefKey), activeSquad.name);
      } else {
        await prefs.remove(_k(kScoreboardActiveSquadCodePrefKey));
        await prefs.remove(_k(kScoreboardSquadCodePrefKey));
        await prefs.remove(_k(kScoreboardSquadNamePrefKey));
      }

      final updatedKnown = <String, String>{
        ...known,
        for (final squad in squads) squad.code: squad.name,
      };
      await prefs.setString(
        _k(kScoreboardKnownSquadsPrefKey),
        jsonEncode(updatedKnown),
      );
    } catch (e) {
      debugPrint('Failed saving joined squads: $e');
    }
  }

  Future<List<ScoreboardEntry>> _loadCachedSquadEntries(String code) async {
    try {
      final prefs = await _getPrefs();
      final raw = prefs.getString(
        _k('$kScoreboardCachedSquadPrefixPrefKey$code'),
      );
      if (raw == null || raw.isEmpty) return const <ScoreboardEntry>[];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <ScoreboardEntry>[];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(ScoreboardEntry.fromJson)
          .toList();
    } catch (e) {
      debugPrint('Failed reading cached squad entries: $e');
      return const <ScoreboardEntry>[];
    }
  }

  Future<void> _saveCachedSquadEntries(
    String code,
    List<ScoreboardEntry> entries,
  ) async {
    try {
      final prefs = await _getPrefs();
      final encoded = jsonEncode(entries.map((e) => e.toJson()).toList());
      await prefs.setString(
        _k('$kScoreboardCachedSquadPrefixPrefKey$code'),
        encoded,
      );
    } catch (e) {
      debugPrint('Failed caching squad entries: $e');
    }
  }
}
