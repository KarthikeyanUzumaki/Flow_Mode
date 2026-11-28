import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart' hide TaskStatus;

import '../../app/constants/app_constants.dart';
import '../../features/tasks/data/task_repository.dart';
import '../../features/tasks/domain/task_models.dart';
import '../database/app_database.dart';
import '../database/database_providers.dart';
import '../models/recurrence_models.dart';
import '../utils/date_time_utils.dart';
import 'google_auth_service.dart';
import 'notification_service.dart';
import 'reminder_sync_coordinator.dart';

/// Preference key storing deduplicated imported Google Task IDs.
const String kSyncedGoogleTaskIdsPrefKey = 'synced_google_task_ids';

/// Preference key controlling whether synced Google Tasks are marked completed.
const String kGoogleTasksMarkCompletedPrefKey = 'google_tasks_mark_completed';

/// Periodic WorkManager unique & task name for background Google Tasks sync.
const String kGoogleTasksPeriodicSyncTaskName =
    'flowmode_google_tasks_periodic_sync';

const String _googleTasksDefaultListEndpoint =
    'https://tasks.googleapis.com/tasks/v1/lists/@default/tasks';

/// Top-level background entry point executed by Android/iOS WorkManager.
@pragma('vm:entry-point')
void googleTasksBackgroundDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    if (taskName != kGoogleTasksPeriodicSyncTaskName) {
      return true;
    }

    final container = ProviderContainer();
    try {
      final authClient = container.read(googleAuthClientProvider);
      await authClient.initialize();
      final user = await authClient.attemptLightweightAuthentication();
      if (user == null) {
        return true;
      }

      try {
        await container.read(notificationServiceProvider).initialize();
      } catch (e) {
        debugPrint('Background notification init skipped: $e');
      }

      final syncService = GoogleTasksSyncService(
        db: container.read(appDatabaseProvider),
        taskRepository: container.read(taskRepositoryProvider),
        reminderSyncCoordinator: container.read(reminderSyncCoordinatorProvider),
        httpClient: container.read(httpClientProvider),
        authHeadersLoader: ({required bool interactive}) =>
            authClient.getAuthHeaders(
          const <String>[kGoogleTasksScope],
          interactive: false,
        ),
        isSignedInReader: () => true,
      );

      await syncService.pullFromGoogleTasks();
      return true;
    } catch (e) {
      debugPrint('Background Google Tasks sync skipped: $e');
      return true;
    } finally {
      container.dispose();
    }
  });
}

/// Registers periodic WorkManager background sync safely on mobile targets.
abstract final class GoogleTasksWorkmanager {
  static Future<void> initializeAndSchedule() async {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) {
      return;
    }
    try {
      await Workmanager().initialize(googleTasksBackgroundDispatcher);
      await Workmanager().registerPeriodicTask(
        kGoogleTasksPeriodicSyncTaskName,
        kGoogleTasksPeriodicSyncTaskName,
        frequency: const Duration(minutes: 15),
        constraints: Constraints(networkType: NetworkType.connected),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
      );
    } catch (e) {
      debugPrint('Google Tasks WorkManager registration skipped: $e');
    }
  }
}

/// Exception thrown only for interactive Google Tasks sync failures so UI
/// callers can surface an actionable error message.
class GoogleTasksSyncException implements Exception {
  const GoogleTasksSyncException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Parsed fields derived from a Google Tasks API resource.
@immutable
class ParsedGoogleTask {
  const ParsedGoogleTask({
    required this.googleTaskId,
    required this.localTaskId,
    required this.title,
    required this.description,
    required this.dueDate,
    required this.scheduledTimeMinutes,
    required this.priority,
    required this.categoryId,
    this.recurrenceRule,
  });

  final String googleTaskId;
  final String localTaskId;
  final String title;
  final String description;
  final String dueDate;
  final int? scheduledTimeMinutes;
  final TaskPriority priority;
  final String? categoryId;
  final RecurrenceRuleSpec? recurrenceRule;
}

final httpClientProvider = Provider<http.Client>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
});

final googleTasksMarkCompletedProvider =
    NotifierProvider<GoogleTasksMarkCompletedController, bool>(
  GoogleTasksMarkCompletedController.new,
);

/// Persists whether imported tasks should be marked completed in Google Tasks.
class GoogleTasksMarkCompletedController extends Notifier<bool> {
  bool _loaded = false;

  @override
  bool build() {
    if (!_loaded) {
      _loaded = true;
      unawaited(Future<void>.microtask(_load));
    }
    return true;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getBool(kGoogleTasksMarkCompletedPrefKey);
      if (saved != null && ref.mounted) {
        state = saved;
      }
    } catch (e) {
      debugPrint('Failed loading Google Tasks completion preference: $e');
    }
  }

  Future<void> setEnabled(bool enabled) async {
    state = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(kGoogleTasksMarkCompletedPrefKey, enabled);
    } catch (e) {
      debugPrint('Failed saving Google Tasks completion preference: $e');
    }
  }
}

final googleTasksSyncProvider = Provider<GoogleTasksSyncService>((ref) {
  return GoogleTasksSyncService(
    db: ref.watch(appDatabaseProvider),
    taskRepository: ref.watch(taskRepositoryProvider),
    reminderSyncCoordinator: ref.watch(reminderSyncCoordinatorProvider),
    httpClient: ref.watch(httpClientProvider),
    authHeadersLoader: ({required bool interactive}) => ref
        .read(googleAuthProvider.notifier)
        .getAuthHeaders(interactive: interactive),
    isSignedInReader: () => ref.read(googleAuthProvider).isSignedIn,
  );
});

typedef GoogleAuthHeadersLoader = Future<Map<String, String>?> Function({
  required bool interactive,
});

/// One-way cloud inbox sync pulling pending tasks from Google Tasks into
/// Flow Mode's local Drift database while keeping the app offline-first.
class GoogleTasksSyncService {
  GoogleTasksSyncService({
    required this._db,
    required this._taskRepository,
    required this._reminderSyncCoordinator,
    required this._httpClient,
    required this._authHeadersLoader,
    required this._isSignedInReader,
    Future<SharedPreferences> Function()? prefsLoader,
    DateTime Function()? nowProvider,
    this.cooldown = const Duration(seconds: 20),
  })  : _prefsLoader = prefsLoader ?? SharedPreferences.getInstance,
        _now = nowProvider ?? DateTime.now;

  static final RegExp _priorityTagPattern = RegExp(
    r'(?:^|\s)[#!](high|medium|low)\b',
    caseSensitive: false,
  );
  static final RegExp _timeTagPattern = RegExp(
    r'(?:^|\s)@(\d{1,2}):(\d{2})(?:\s*(am|pm))?\b',
    caseSensitive: false,
  );
  static final RegExp _categoryTagPattern = RegExp(
    r'(?:^|\s)#(study|work|personal|fitness|health|other)\b',
    caseSensitive: false,
  );
  static final RegExp _daysTagPattern = RegExp(
    r'(?:^|\s)@days:([a-z,\s]+)\b',
    caseSensitive: false,
  );
  static final RegExp _everyDaysPhrasePattern = RegExp(
    r'\bevery\s+((?:mon(?:day)?|tue(?:sday)?|wed(?:nesday)?|thu(?:rsday)?|fri(?:day)?|sat(?:urday)?|sun(?:day)?)(?:\s*(?:,|and|&)\s*(?:mon(?:day)?|tue(?:sday)?|wed(?:nesday)?|thu(?:rsday)?|fri(?:day)?|sat(?:urday)?|sun(?:day)?))*)\b',
    caseSensitive: false,
  );
  static final RegExp _weekdayTokenPattern = RegExp(
    r'\b(mon(?:day)?|tue(?:sday)?|wed(?:nesday)?|thu(?:rsday)?|fri(?:day)?|sat(?:urday)?|sun(?:day)?)\b',
    caseSensitive: false,
  );
  static final RegExp _weekdaysPhrasePattern = RegExp(
    r'\b(?:every\s+weekdays?|weekdays)\b',
    caseSensitive: false,
  );
  static final RegExp _weekendsPhrasePattern = RegExp(
    r'\b(?:every\s+weekends?|weekends)\b',
    caseSensitive: false,
  );
  static final RegExp _dailyPhrasePattern = RegExp(
    r'(?:^|\s)[@#]daily\b|\bevery\s*day\b|\beveryday\b|\bdaily\b',
    caseSensitive: false,
  );
  static final RegExp _weeklyPhrasePattern = RegExp(
    r'(?:^|\s)[@#]weekly\b|\bevery\s*week\b|\bweekly\b',
    caseSensitive: false,
  );
  static final RegExp _leadingFillerPattern = RegExp(
    r'^(?:set\s+(?:a|an)\s+)?(?:task\s+)?(?:named|called)\s+|^task\s*[:\-]?\s+',
    caseSensitive: false,
  );
  static final RegExp _trailingFillerPattern = RegExp(
    r'\s+(?:task|named|called)$',
    caseSensitive: false,
  );

  static const Map<String, String> _categoryTagToId = <String, String>{
    'study': 'cat_study',
    'work': 'cat_work',
    'personal': 'cat_personal',
    'fitness': 'cat_fitness',
    'health': 'cat_health',
    'other': 'cat_other',
  };

  final AppDatabase _db;
  final TaskRepository _taskRepository;
  final ReminderSyncCoordinator _reminderSyncCoordinator;
  final http.Client _httpClient;
  final GoogleAuthHeadersLoader _authHeadersLoader;
  final bool Function() _isSignedInReader;
  final Future<SharedPreferences> Function() _prefsLoader;
  final DateTime Function() _now;
  final Duration cooldown;

  Future<SharedPreferences>? _prefsFuture;
  Future<SharedPreferences> _getPrefs() => _prefsFuture ??= _prefsLoader();

  bool _isSyncing = false;
  DateTime? _lastAttemptAt;

  /// Pulls pending tasks from the signed-in user's default Google Tasks list.
  ///
  /// Returns the number of new tasks inserted locally. When [interactive] is
  /// false, any offline/auth/API error is absorbed and `0` is returned.
  Future<int> pullFromGoogleTasks({
    bool interactive = false,
    bool respectCooldown = false,
  }) async {
    if (_isSyncing) return 0;

    if (!_isSignedInReader()) {
      if (interactive) {
        throw const GoogleTasksSyncException(
          'Sign in with Google first to sync Google Tasks.',
        );
      }
      return 0;
    }

    final now = _now();
    if (respectCooldown &&
        _lastAttemptAt != null &&
        now.difference(_lastAttemptAt!) < cooldown) {
      return 0;
    }

    _isSyncing = true;
    try {
      final headers = await _authHeadersLoader(interactive: interactive);
      if (headers == null || headers.isEmpty) {
        if (interactive) {
          throw const GoogleTasksSyncException(
            'Google Tasks permission is unavailable. Try signing in again.',
          );
        }
        return 0;
      }

      _lastAttemptAt = _now();

      final items = await _fetchNeedsActionItems(headers);
      if (items.isEmpty) return 0;

      final prefs = await _getPrefs();
      final syncedIds = (prefs.getStringList(kSyncedGoogleTaskIdsPrefKey) ??
              const <String>[])
          .toList(growable: true);
      final syncedSet = syncedIds.toSet();
      final markCompleted =
          prefs.getBool(kGoogleTasksMarkCompletedPrefKey) ?? true;

      final availableCategories = await _db.categoryDao.getAllCategories();
      final validCategoryIds = availableCategories.map((c) => c.id).toSet();
      final defaultCategoryId = _resolveDefaultCategoryId(availableCategories);
      final defaultDueDate = DateTimeUtils.toLocalDateKey(_now());
      var importedCount = 0;

      for (final rawItem in items) {
        final parsed = parseGoogleTaskItem(
          rawItem,
          defaultDueDate: defaultDueDate,
        );
        if (parsed == null) continue;

        if (syncedSet.contains(parsed.googleTaskId)) continue;

        final existing = await _db.taskDao.getTaskById(parsed.localTaskId);
        if (existing != null) {
          syncedIds.add(parsed.googleTaskId);
          syncedSet.add(parsed.googleTaskId);
          continue;
        }

        final resolvedCategoryId = parsed.categoryId != null &&
                validCategoryIds.contains(parsed.categoryId)
            ? parsed.categoryId
            : defaultCategoryId;

        if (parsed.recurrenceRule != null) {
          await _taskRepository.createRecurringTask(
            taskId: parsed.localTaskId,
            title: parsed.title,
            description: parsed.description,
            dueTimeMinutes: parsed.scheduledTimeMinutes,
            priority: parsed.priority,
            categoryId: resolvedCategoryId,
            recurrenceRule: parsed.recurrenceRule!,
          );
        } else {
          await _taskRepository.createOneOffTask(
            taskId: parsed.localTaskId,
            title: parsed.title,
            description: parsed.description,
            dueDate: parsed.dueDate,
            dueTimeMinutes: parsed.scheduledTimeMinutes,
            priority: parsed.priority,
            categoryId: resolvedCategoryId,
            initialStatus: TaskStatus.todo,
          );
        }

        importedCount++;
        syncedIds.add(parsed.googleTaskId);
        syncedSet.add(parsed.googleTaskId);

        if (markCompleted) {
          await _tryMarkGoogleTaskCompleted(
            googleTaskId: parsed.googleTaskId,
            headers: headers,
          );
        }
      }

      if (syncedIds.isNotEmpty) {
        const maxStoredIds = 2000;
        final trimmed = syncedIds.length > maxStoredIds
            ? syncedIds.sublist(syncedIds.length - maxStoredIds)
            : syncedIds;
        await prefs.setStringList(kSyncedGoogleTaskIdsPrefKey, trimmed);
      }

      if (importedCount > 0) {
        await _reminderSyncCoordinator.syncNow();
      }

      return importedCount;
    } on GoogleTasksSyncException {
      if (interactive) rethrow;
      return 0;
    } on GoogleAuthFailure catch (e) {
      if (interactive) {
        throw GoogleTasksSyncException(e.message);
      }
      return 0;
    } catch (e) {
      debugPrint('Google Tasks sync skipped: $e');
      if (interactive) {
        throw const GoogleTasksSyncException(
          'Could not reach Google Tasks. Check your internet connection and try again.',
        );
      }
      return 0;
    } finally {
      _isSyncing = false;
    }
  }

  Future<List<Map<String, dynamic>>> _fetchNeedsActionItems(
    Map<String, String> headers,
  ) async {
    final collected = <Map<String, dynamic>>[];
    String? pageToken;

    for (var page = 0; page < 5; page++) {
      final queryParams = <String, String>{
        'showCompleted': 'false',
        'showHidden': 'false',
        if (pageToken != null && pageToken.isNotEmpty) 'pageToken': pageToken,
      };
      final uri = Uri.parse(_googleTasksDefaultListEndpoint).replace(
        queryParameters: queryParams,
      );

      final response = await _httpClient.get(uri, headers: headers);
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw const GoogleTasksSyncException(
          'Google Tasks access was denied or expired. Sign out and sign back in.',
        );
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw GoogleTasksSyncException(
          'Google Tasks sync failed (HTTP ${response.statusCode}).',
        );
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) break;

      final rawItems = decoded['items'];
      if (rawItems is List) {
        for (final entry in rawItems) {
          if (entry is Map<String, dynamic>) {
            collected.add(entry);
          }
        }
      }

      final next = decoded['nextPageToken'] as String?;
      if (next == null || next.isEmpty) break;
      pageToken = next;
    }

    return collected;
  }

  Future<void> _tryMarkGoogleTaskCompleted({
    required String googleTaskId,
    required Map<String, String> headers,
  }) async {
    try {
      final patchUri = Uri.parse(
        '$_googleTasksDefaultListEndpoint/${Uri.encodeComponent(googleTaskId)}',
      );
      await _httpClient.patch(
        patchUri,
        headers: {
          ...headers,
          'Content-Type': 'application/json',
        },
        body: jsonEncode(const {'status': 'completed'}),
      );
    } catch (e) {
      debugPrint('Failed marking Google Task $googleTaskId completed: $e');
    }
  }

  String? _resolveDefaultCategoryId(List<CategoryRow> categories) {
    if (categories.isEmpty) return null;

    for (final preferred in const ['cat_other', 'cat_study']) {
      if (categories.any((c) => c.id == preferred)) {
        return preferred;
      }
    }
    return categories.first.id;
  }

  /// Parses a Google Tasks REST item into Flow Mode task fields, or returns
  /// `null` if completed, deleted, hidden, missing an ID, or untitled.
  @visibleForTesting
  static ParsedGoogleTask? parseGoogleTaskItem(
    Map<String, dynamic> item, {
    String? defaultDueDate,
  }) {
    final id = (item['id'] as String?)?.trim();
    if (id == null || id.isEmpty) return null;

    if (item['deleted'] == true || item['hidden'] == true) return null;
    if (item['status'] != 'needsAction') return null;

    final rawTitle = (item['title'] as String?)?.trim() ?? '';
    if (rawTitle.isEmpty) return null;

    final rawNotes = (item['notes'] as String?)?.trim() ?? '';

    final priorityMatch =
        _priorityTagPattern.firstMatch(rawTitle) ??
        _priorityTagPattern.firstMatch(rawNotes);
    final priority = switch (priorityMatch?.group(1)?.toLowerCase()) {
      'high' => TaskPriority.high,
      'low' => TaskPriority.low,
      _ => TaskPriority.medium,
    };

    final scheduledTimeMinutes =
        parseTimeTag(rawTitle) ?? parseTimeTag(rawNotes);

    final categoryMatch =
        _categoryTagPattern.firstMatch(rawTitle) ??
        _categoryTagPattern.firstMatch(rawNotes);
    final categoryTag = categoryMatch?.group(1)?.toLowerCase();
    final categoryId =
        categoryTag != null ? _categoryTagToId[categoryTag] : null;

    final dueDate =
        parseDueDate(item['due'] as String?) ??
        defaultDueDate ??
        DateTimeUtils.toLocalDateKey(DateTime.now());

    final recurrenceRule = _parseRecurrenceRule(
      title: rawTitle,
      notes: rawNotes,
      startDate: dueDate,
    );

    var cleanedTitle = rawTitle
        .replaceAll(_priorityTagPattern, ' ')
        .replaceAll(_timeTagPattern, ' ')
        .replaceAll(_categoryTagPattern, ' ')
        .replaceAll(_daysTagPattern, ' ')
        .replaceAll(_everyDaysPhrasePattern, ' ')
        .replaceAll(_weekdaysPhrasePattern, ' ')
        .replaceAll(_weekendsPhrasePattern, ' ')
        .replaceAll(_dailyPhrasePattern, ' ')
        .replaceAll(_weeklyPhrasePattern, ' ')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();

    if (recurrenceRule != null) {
      cleanedTitle = cleanedTitle
          .replaceFirst(_leadingFillerPattern, '')
          .replaceFirst(_trailingFillerPattern, '')
          .trim();
    }

    if (cleanedTitle.isEmpty) {
      cleanedTitle = rawTitle;
    } else if (cleanedTitle.length > 1 &&
        cleanedTitle[0] != cleanedTitle[0].toUpperCase() &&
        rawTitle.isNotEmpty) {
      cleanedTitle =
          '${cleanedTitle[0].toUpperCase()}${cleanedTitle.substring(1)}';
    }

    return ParsedGoogleTask(
      googleTaskId: id,
      localTaskId: 'gtask_$id',
      title: cleanedTitle,
      description: rawNotes,
      dueDate: dueDate,
      scheduledTimeMinutes: scheduledTimeMinutes,
      priority: priority,
      categoryId: categoryId,
      recurrenceRule: recurrenceRule,
    );
  }

  static RecurrenceRuleSpec? _parseRecurrenceRule({
    required String title,
    required String notes,
    required String startDate,
  }) {
    final sources = <String>[title, notes];

    for (final text in sources) {
      final daysTagMatch = _daysTagPattern.firstMatch(text);
      if (daysTagMatch != null) {
        final days = _extractWeekdays(daysTagMatch.group(1) ?? '');
        if (days.isNotEmpty) {
          return RecurrenceRuleSpec(
            type: RecurrenceType.weekly,
            startDate: startDate,
            weekdays: days,
          );
        }
      }

      final phraseDaysMatch = _everyDaysPhrasePattern.firstMatch(text);
      if (phraseDaysMatch != null) {
        final days = _extractWeekdays(phraseDaysMatch.group(1) ?? '');
        if (days.isNotEmpty) {
          return RecurrenceRuleSpec(
            type: RecurrenceType.weekly,
            startDate: startDate,
            weekdays: days,
          );
        }
      }
    }

    for (final text in sources) {
      if (_weekdaysPhrasePattern.hasMatch(text)) {
        return RecurrenceRuleSpec(
          type: RecurrenceType.weekly,
          startDate: startDate,
          weekdays: const <int>{
            DateTime.monday,
            DateTime.tuesday,
            DateTime.wednesday,
            DateTime.thursday,
            DateTime.friday,
          },
        );
      }
      if (_weekendsPhrasePattern.hasMatch(text)) {
        return RecurrenceRuleSpec(
          type: RecurrenceType.weekly,
          startDate: startDate,
          weekdays: const <int>{
            DateTime.saturday,
            DateTime.sunday,
          },
        );
      }
    }

    for (final text in sources) {
      if (_dailyPhrasePattern.hasMatch(text)) {
        return RecurrenceRuleSpec(
          type: RecurrenceType.daily,
          startDate: startDate,
        );
      }
    }

    for (final text in sources) {
      if (_weeklyPhrasePattern.hasMatch(text)) {
        return RecurrenceRuleSpec(
          type: RecurrenceType.weekly,
          startDate: startDate,
          weekdays: <int>{DateTimeUtils.isoWeekday(startDate)},
        );
      }
    }

    return null;
  }

  static Set<int> _extractWeekdays(String raw) {
    final days = <int>{};
    for (final match in _weekdayTokenPattern.allMatches(raw)) {
      final token = (match.group(1) ?? '').toLowerCase();
      if (token.startsWith('mon')) days.add(DateTime.monday);
      if (token.startsWith('tue')) days.add(DateTime.tuesday);
      if (token.startsWith('wed')) days.add(DateTime.wednesday);
      if (token.startsWith('thu')) days.add(DateTime.thursday);
      if (token.startsWith('fri')) days.add(DateTime.friday);
      if (token.startsWith('sat')) days.add(DateTime.saturday);
      if (token.startsWith('sun')) days.add(DateTime.sunday);
    }
    return days;
  }

  /// Parses `@HH:mm` or `@h:mmam/pm` (e.g. `@19:30`, `@7:30pm`) into minutes
  /// from midnight (`0..1439`), returning `null` if no valid time tag exists.
  @visibleForTesting
  static int? parseTimeTag(String text) {
    for (final match in _timeTagPattern.allMatches(text)) {
      final rawHour = int.tryParse(match.group(1) ?? '');
      final rawMinute = int.tryParse(match.group(2) ?? '');
      final meridiem = match.group(3)?.toLowerCase();
      if (rawHour == null || rawMinute == null) continue;
      if (rawMinute < 0 || rawMinute > 59) continue;

      if (meridiem != null) {
        if (rawHour < 1 || rawHour > 12) continue;
        var hour24 = rawHour % 12;
        if (meridiem == 'pm') {
          hour24 += 12;
        }
        return hour24 * 60 + rawMinute;
      } else {
        if (rawHour < 0 || rawHour > 23) continue;
        return rawHour * 60 + rawMinute;
      }
    }
    return null;
  }

  /// Converts an RFC 3339 Google Tasks `due` timestamp into `YYYY-MM-DD`.
  @visibleForTesting
  static String? parseDueDate(String? rawDue) {
    final trimmed = rawDue?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;

    final parsed = DateTime.tryParse(trimmed);
    if (parsed == null) return null;

    final utc = parsed.toUtc();
    return DateTimeUtils.formatDateParts(utc.year, utc.month, utc.day);
  }
}
