import 'dart:convert';

import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../domain/backup_models.dart';

/// Strictly parses and validates a Flow Mode JSON backup BEFORE touching SQLite.
abstract final class BackupValidator {
  static const String expectedFormat = 'flow_mode_backup';
  static const int currentBackupVersion = 1;
  static const int maxSupportedDbSchemaVersion = 1;

  static final RegExp _dateKeyPattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  static const Set<String> _recurrenceTypes = <String>{
    'daily',
    'weekdays',
    'weekly',
    'monthly',
    'custom',
  };
  static const Set<String> _priorities = <String>{'high', 'medium', 'low'};
  static const Set<String> _oneOffStatuses = <String>{
    'todo',
    'in_progress',
    'completed',
    'archived',
  };
  static const Set<String> _recurringParentStatuses = <String>{
    'active',
    'stopped',
    'archived',
  };
  static const Set<String> _occurrenceStatuses = <String>{
    'pending',
    'in_progress',
    'completed',
    'skipped',
  };
  static const Set<String> _reminderStatuses = <String>{
    'scheduled',
    'triggered',
    'dismissed',
    'cancelled',
  };
  static const Set<String> _focusModes = <String>{
    'stopwatch',
    'pomodoro_25_5',
    'pomodoro_50_10',
    'pomodoro_custom',
  };
  static const Set<String> _focusPhases = <String>{'focus', 'break'};
  static const Set<String> _focusStatuses = <String>{
    'running',
    'paused',
    'completed',
    'discarded',
  };
  static const Set<String> _pauseReasons = <String>{'user', 'device_reboot'};
  static const Set<String> _activityTypes = <String>{
    'task_completed',
    'occurrence_completed',
    'focus_completed',
  };

  /// Parses [rawJson] and validates schema version, field types, DB CHECK
  /// invariants, duplicate primary/unique keys, and foreign-key integrity.
  static ValidatedBackupBundle validateAndParse(
    String rawJson, {
    int maxBackupVersion = currentBackupVersion,
    int maxDbSchemaVersion = maxSupportedDbSchemaVersion,
  }) {
    if (rawJson.trim().isEmpty) {
      throw const BackupValidationException('Selected backup file is empty.');
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } on FormatException catch (e) {
      throw BackupValidationException(
        'Backup file is not valid JSON (${e.message}).',
      );
    }

    if (decoded is! Map<String, dynamic>) {
      throw const BackupValidationException(
        'Backup root must be a JSON object.',
      );
    }

    final format = decoded['format'];
    if (format != expectedFormat) {
      throw const BackupValidationException(
        'Selected file is not a Flow Mode backup.',
      );
    }

    final backupVersion = _requireInt(decoded, 'backupVersion');
    if (backupVersion < 1 || backupVersion > maxBackupVersion) {
      throw BackupValidationException(
        'Unsupported backup version ($backupVersion). This version of Flow Mode supports backup version $maxBackupVersion.',
      );
    }

    final dbSchemaVersion = _requireInt(decoded, 'dbSchemaVersion');
    if (dbSchemaVersion < 1 || dbSchemaVersion > maxDbSchemaVersion) {
      throw BackupValidationException(
        'Incompatible database schema version ($dbSchemaVersion). Please update Flow Mode before restoring this backup.',
      );
    }

    final exportedAtUtcMs = _requireInt(decoded, 'exportedAtUtcMs');
    final exportedAtIso = _optionalString(decoded, 'exportedAtIso') ??
        DateTime.fromMillisecondsSinceEpoch(exportedAtUtcMs, isUtc: true)
            .toIso8601String();
    final appVersion = _optionalString(decoded, 'appVersion') ?? '1.0.0';
    final timezone = _optionalString(decoded, 'timezone') ?? 'UTC';

    final dataRaw = decoded['data'];
    if (dataRaw is! Map<String, dynamic>) {
      throw const BackupValidationException(
        'Backup is missing the "data" payload object.',
      );
    }

    final categoriesRaw = _requireObjectList(dataRaw, 'categories');
    final rulesRaw = _requireObjectList(dataRaw, 'recurrenceRules');
    final tasksRaw = _requireObjectList(dataRaw, 'tasks');
    final occurrencesRaw = _requireObjectList(dataRaw, 'taskOccurrences');
    final remindersRaw = _requireObjectList(dataRaw, 'reminders');
    final sessionsRaw = _requireObjectList(dataRaw, 'focusSessions');
    final pausesRaw = _requireObjectList(dataRaw, 'focusPauses');
    final goalsRaw = _requireObjectList(dataRaw, 'dailyGoals');
    final activitiesRaw = _requireObjectList(dataRaw, 'activityRecords');
    final preferencesRaw = _requireObjectList(dataRaw, 'appPreferences');
    final widgetEventsRaw = _optionalObjectList(dataRaw, 'reconciledWidgetEvents');

    // 1. Categories
    final categories = <CategoriesCompanion>[];
    final categoryIds = <String>{};
    final categoryNamesLower = <String>{};
    for (int i = 0; i < categoriesRaw.length; i++) {
      final row = categoriesRaw[i];
      final id = _requireNonEmptyString(row, 'id', 'categories[$i]');
      if (!categoryIds.add(id)) {
        throw BackupValidationException('Duplicate category ID "$id" in backup.');
      }
      final name = _requireNonEmptyString(row, 'name', 'categories[$i]');
      if (!categoryNamesLower.add(name.toLowerCase())) {
        throw BackupValidationException(
          'Duplicate category name "$name" in backup.',
        );
      }
      categories.add(
        CategoriesCompanion.insert(
          id: id,
          name: name,
          colour: _requireInt(row, 'colour', 'categories[$i]'),
          isDefault: Value(_requireBool(row, 'isDefault', 'categories[$i]')),
          sortOrder: Value(_requireInt(row, 'sortOrder', 'categories[$i]')),
          createdAt: _requireInt(row, 'createdAt', 'categories[$i]'),
        ),
      );
    }

    // 2. Recurrence rules
    final recurrenceRules = <RecurrenceRulesCompanion>[];
    final ruleIds = <String>{};
    for (int i = 0; i < rulesRaw.length; i++) {
      final row = rulesRaw[i];
      final id = _requireNonEmptyString(row, 'id', 'recurrenceRules[$i]');
      if (!ruleIds.add(id)) {
        throw BackupValidationException(
          'Duplicate recurrence rule ID "$id" in backup.',
        );
      }
      final type =
          _requireNonEmptyString(row, 'recurrenceType', 'recurrenceRules[$i]');
      if (!_recurrenceTypes.contains(type)) {
        throw BackupValidationException(
          'Invalid recurrenceType "$type" in recurrenceRules[$i].',
        );
      }
      final startDate =
          _requireDateKey(row, 'startDate', 'recurrenceRules[$i]');
      final endDate =
          _optionalDateKey(row, 'endDate', 'recurrenceRules[$i]');
      final materializedUntil =
          _optionalDateKey(row, 'materializedUntil', 'recurrenceRules[$i]');
      recurrenceRules.add(
        RecurrenceRulesCompanion.insert(
          id: id,
          taskId: _requireNonEmptyString(row, 'taskId', 'recurrenceRules[$i]'),
          recurrenceType: type,
          recurrenceConfiguration: _requireNonEmptyString(
            row,
            'recurrenceConfiguration',
            'recurrenceRules[$i]',
          ),
          startDate: startDate,
          endDate: Value(endDate),
          materializedUntil: Value(materializedUntil),
          isActive: Value(_requireBool(row, 'isActive', 'recurrenceRules[$i]')),
          createdAt: _requireInt(row, 'createdAt', 'recurrenceRules[$i]'),
          updatedAt: _requireInt(row, 'updatedAt', 'recurrenceRules[$i]'),
        ),
      );
    }

    // 3. Tasks
    final tasks = <TasksCompanion>[];
    final taskIds = <String>{};
    for (int i = 0; i < tasksRaw.length; i++) {
      final row = tasksRaw[i];
      final ctx = 'tasks[$i]';
      final id = _requireNonEmptyString(row, 'id', ctx);
      if (!taskIds.add(id)) {
        throw BackupValidationException('Duplicate task ID "$id" in backup.');
      }
      final title = _requireNonEmptyString(row, 'title', ctx);
      final priority = _requireNonEmptyString(row, 'priority', ctx);
      if (!_priorities.contains(priority)) {
        throw BackupValidationException('Invalid priority "$priority" in $ctx.');
      }
      final dueTime = _optionalInt(row, 'dueTime', ctx);
      if (dueTime != null && (dueTime < 0 || dueTime >= 1440)) {
        throw BackupValidationException('Invalid dueTime "$dueTime" in $ctx.');
      }
      final estimatedMinutes = _optionalInt(row, 'estimatedMinutes', ctx);
      if (estimatedMinutes != null && estimatedMinutes <= 0) {
        throw BackupValidationException(
          'Invalid estimatedMinutes "$estimatedMinutes" in $ctx.',
        );
      }

      final categoryId = _optionalString(row, 'categoryId', ctx);
      if (categoryId != null && !categoryIds.contains(categoryId)) {
        throw BackupValidationException(
          'Task "$id" references missing category "$categoryId".',
        );
      }

      final recurrenceRuleId = _optionalString(row, 'recurrenceRuleId', ctx);
      if (recurrenceRuleId != null && !ruleIds.contains(recurrenceRuleId)) {
        throw BackupValidationException(
          'Task "$id" references missing recurrence rule "$recurrenceRuleId".',
        );
      }

      final status = _requireNonEmptyString(row, 'status', ctx);
      final completedAt = _optionalInt(row, 'completedAt', ctx);
      if (recurrenceRuleId == null) {
        if (!_oneOffStatuses.contains(status)) {
          throw BackupValidationException(
            'Invalid one-off status "$status" in $ctx.',
          );
        }
      } else {
        if (!_recurringParentStatuses.contains(status) || completedAt != null) {
          throw BackupValidationException(
            'Invalid recurring task definition state in $ctx.',
          );
        }
      }

      tasks.add(
        TasksCompanion.insert(
          id: id,
          title: title,
          description: Value(_optionalString(row, 'description', ctx) ?? ''),
          dueDate: Value(_optionalDateKey(row, 'dueDate', ctx)),
          dueTime: Value(dueTime),
          estimatedMinutes: Value(estimatedMinutes),
          priority: priority,
          categoryId: Value(categoryId),
          status: status,
          recurrenceRuleId: Value(recurrenceRuleId),
          reminderOffsetMinutes: Value(_optionalInt(row, 'reminderOffsetMinutes', ctx)),
          completedAt: Value(completedAt),
          deletedAt: Value(_optionalInt(row, 'deletedAt', ctx)),
          createdAt: _requireInt(row, 'createdAt', ctx),
          updatedAt: _requireInt(row, 'updatedAt', ctx),
        ),
      );
    }

    // 4. Task occurrences
    final occurrences = <TaskOccurrencesCompanion>[];
    final occurrenceIds = <String>{};
    final occurrenceTaskDatePairs = <String>{};
    for (int i = 0; i < occurrencesRaw.length; i++) {
      final row = occurrencesRaw[i];
      final ctx = 'taskOccurrences[$i]';
      final id = _requireNonEmptyString(row, 'id', ctx);
      if (!occurrenceIds.add(id)) {
        throw BackupValidationException(
          'Duplicate occurrence ID "$id" in backup.',
        );
      }
      final taskId = _requireNonEmptyString(row, 'taskId', ctx);
      if (!taskIds.contains(taskId)) {
        throw BackupValidationException(
          'Occurrence "$id" references missing task "$taskId".',
        );
      }
      final scheduledDate = _requireDateKey(row, 'scheduledDate', ctx);
      final pairKey = '$taskId|$scheduledDate';
      if (!occurrenceTaskDatePairs.add(pairKey)) {
        throw BackupValidationException(
          'Duplicate occurrence for task "$taskId" on "$scheduledDate".',
        );
      }
      final scheduledTime = _optionalInt(row, 'scheduledTime', ctx);
      if (scheduledTime != null && (scheduledTime < 0 || scheduledTime >= 1440)) {
        throw BackupValidationException(
          'Invalid scheduledTime "$scheduledTime" in $ctx.',
        );
      }
      final status = _requireNonEmptyString(row, 'status', ctx);
      if (!_occurrenceStatuses.contains(status)) {
        throw BackupValidationException(
          'Invalid occurrence status "$status" in $ctx.',
        );
      }
      occurrences.add(
        TaskOccurrencesCompanion.insert(
          id: id,
          taskId: taskId,
          scheduledDate: scheduledDate,
          scheduledTime: Value(scheduledTime),
          status: status,
          completedAt: Value(_optionalInt(row, 'completedAt', ctx)),
          skippedAt: Value(_optionalInt(row, 'skippedAt', ctx)),
          createdAt: _requireInt(row, 'createdAt', ctx),
          updatedAt: _requireInt(row, 'updatedAt', ctx),
        ),
      );
    }

    // 5. Reminders
    final reminders = <RemindersCompanion>[];
    final reminderIds = <String>{};
    final notificationIds = <int>{};
    for (int i = 0; i < remindersRaw.length; i++) {
      final row = remindersRaw[i];
      final ctx = 'reminders[$i]';
      final id = _requireNonEmptyString(row, 'id', ctx);
      if (!reminderIds.add(id)) {
        throw BackupValidationException('Duplicate reminder ID "$id" in backup.');
      }
      final taskId = _optionalString(row, 'taskId', ctx);
      if (taskId != null && !taskIds.contains(taskId)) {
        throw BackupValidationException(
          'Reminder "$id" references missing task "$taskId".',
        );
      }
      final occurrenceId = _optionalString(row, 'occurrenceId', ctx);
      if (occurrenceId != null && !occurrenceIds.contains(occurrenceId)) {
        throw BackupValidationException(
          'Reminder "$id" references missing occurrence "$occurrenceId".',
        );
      }
      final notificationId = _requireInt(row, 'notificationId', ctx);
      if (!notificationIds.add(notificationId)) {
        throw BackupValidationException(
          'Duplicate notificationId "$notificationId" in reminders.',
        );
      }
      final remindTimeMinutes = _requireInt(row, 'remindTimeMinutes', ctx);
      if (remindTimeMinutes < 0 || remindTimeMinutes >= 1440) {
        throw BackupValidationException(
          'Invalid remindTimeMinutes "$remindTimeMinutes" in $ctx.',
        );
      }
      final status = _requireNonEmptyString(row, 'status', ctx);
      if (!_reminderStatuses.contains(status)) {
        throw BackupValidationException(
          'Invalid reminder status "$status" in $ctx.',
        );
      }
      reminders.add(
        RemindersCompanion.insert(
          id: id,
          taskId: Value(taskId),
          occurrenceId: Value(occurrenceId),
          title: _requireString(row, 'title', ctx),
          remindAtUtc: _requireInt(row, 'remindAtUtc', ctx),
          localDate: _requireDateKey(row, 'localDate', ctx),
          remindTimeMinutes: remindTimeMinutes,
          notificationId: notificationId,
          status: status,
          createdAt: _requireInt(row, 'createdAt', ctx),
        ),
      );
    }

    // 6. Focus sessions (at most one active; normalize running -> paused safely)
    final focusSessions = <FocusSessionsCompanion>[];
    final sessionIds = <String>{};
    var activeFocusCount = 0;
    for (int i = 0; i < sessionsRaw.length; i++) {
      final row = sessionsRaw[i];
      final ctx = 'focusSessions[$i]';
      final id = _requireNonEmptyString(row, 'id', ctx);
      if (!sessionIds.add(id)) {
        throw BackupValidationException(
          'Duplicate focus session ID "$id" in backup.',
        );
      }
      final taskId = _optionalString(row, 'taskId', ctx);
      if (taskId != null && !taskIds.contains(taskId)) {
        throw BackupValidationException(
          'Focus session "$id" references missing task "$taskId".',
        );
      }
      final mode = _requireNonEmptyString(row, 'sessionMode', ctx);
      if (!_focusModes.contains(mode)) {
        throw BackupValidationException('Invalid sessionMode "$mode" in $ctx.');
      }
      final phase = _requireNonEmptyString(row, 'phase', ctx);
      if (!_focusPhases.contains(phase)) {
        throw BackupValidationException('Invalid phase "$phase" in $ctx.');
      }
      final rawStatus = _requireNonEmptyString(row, 'status', ctx);
      if (!_focusStatuses.contains(rawStatus)) {
        throw BackupValidationException('Invalid status "$rawStatus" in $ctx.');
      }
      if (rawStatus == 'running' || rawStatus == 'paused') {
        activeFocusCount++;
        if (activeFocusCount > 1) {
          throw const BackupValidationException(
            'Backup contains multiple active focus sessions.',
          );
        }
      }
      final focusedSec = _requireInt(row, 'focusedDurationSeconds', ctx);
      if (focusedSec < 0) {
        throw BackupValidationException(
          'Negative focusedDurationSeconds in $ctx.',
        );
      }
      // Normalize any exported 'running' session to 'paused' so restoring onto
      // a fresh device/boot never adds phantom wall-clock elapsed time.
      final restoredStatus = rawStatus == 'running' ? 'paused' : rawStatus;

      focusSessions.add(
        FocusSessionsCompanion.insert(
          id: id,
          taskId: Value(taskId),
          taskTitleSnapshot: Value(_optionalString(row, 'taskTitleSnapshot', ctx)),
          categoryIdSnapshot:
              Value(_optionalString(row, 'categoryIdSnapshot', ctx)),
          sessionMode: mode,
          phase: Value(phase),
          targetDurationSeconds:
              Value(_optionalInt(row, 'targetDurationSeconds', ctx)),
          startedAt: _requireInt(row, 'startedAt', ctx),
          endedAt: Value(_optionalInt(row, 'endedAt', ctx)),
          focusedDurationSeconds: Value(focusedSec),
          status: restoredStatus,
          localDateStarted: _requireDateKey(row, 'localDateStarted', ctx),
          bootCount: Value(_optionalInt(row, 'bootCount', ctx)),
          lastReconciledEventId:
              Value(_optionalString(row, 'lastReconciledEventId', ctx)),
          updatedAt: _requireInt(row, 'updatedAt', ctx),
        ),
      );
    }

    // 7. Focus pauses
    final focusPauses = <FocusPausesCompanion>[];
    final pauseIds = <String>{};
    for (int i = 0; i < pausesRaw.length; i++) {
      final row = pausesRaw[i];
      final ctx = 'focusPauses[$i]';
      final id = _requireNonEmptyString(row, 'id', ctx);
      if (!pauseIds.add(id)) {
        throw BackupValidationException('Duplicate focus pause ID "$id" in backup.');
      }
      final sessionId = _requireNonEmptyString(row, 'sessionId', ctx);
      if (!sessionIds.contains(sessionId)) {
        throw BackupValidationException(
          'Focus pause "$id" references missing session "$sessionId".',
        );
      }
      final reason = _requireNonEmptyString(row, 'reason', ctx);
      if (!_pauseReasons.contains(reason)) {
        throw BackupValidationException('Invalid pause reason "$reason" in $ctx.');
      }
      focusPauses.add(
        FocusPausesCompanion.insert(
          id: id,
          sessionId: sessionId,
          pausedAt: _requireInt(row, 'pausedAt', ctx),
          resumedAt: Value(_optionalInt(row, 'resumedAt', ctx)),
          reason: Value(reason),
        ),
      );
    }

    // 8. Daily goals
    final dailyGoals = <DailyGoalsCompanion>[];
    final goalIds = <String>{};
    final goalDates = <String>{};
    for (int i = 0; i < goalsRaw.length; i++) {
      final row = goalsRaw[i];
      final ctx = 'dailyGoals[$i]';
      final id = _requireNonEmptyString(row, 'id', ctx);
      if (!goalIds.add(id)) {
        throw BackupValidationException('Duplicate daily goal ID "$id" in backup.');
      }
      final date = _requireDateKey(row, 'date', ctx);
      if (!goalDates.add(date)) {
        throw BackupValidationException(
          'Duplicate daily goal entry for date "$date".',
        );
      }
      final focusMinutes = _requireInt(row, 'focusGoalMinutes', ctx);
      if (focusMinutes <= 0) {
        throw BackupValidationException(
          'Daily focusGoalMinutes must be positive in $ctx.',
        );
      }
      final taskGoalCount = _optionalInt(row, 'taskGoalCount', ctx);
      if (taskGoalCount != null && taskGoalCount <= 0) {
        throw BackupValidationException(
          'Daily taskGoalCount must be positive in $ctx.',
        );
      }
      dailyGoals.add(
        DailyGoalsCompanion.insert(
          id: id,
          date: date,
          focusGoalMinutes: focusMinutes,
          taskGoalCount: Value(taskGoalCount),
          createdAt: _requireInt(row, 'createdAt', ctx),
          updatedAt: _requireInt(row, 'updatedAt', ctx),
        ),
      );
    }

    // 9. Activity records
    final activityRecords = <ActivityRecordsCompanion>[];
    final activityIds = <String>{};
    final activityPairs = <String>{};
    for (int i = 0; i < activitiesRaw.length; i++) {
      final row = activitiesRaw[i];
      final ctx = 'activityRecords[$i]';
      final id = _requireNonEmptyString(row, 'id', ctx);
      if (!activityIds.add(id)) {
        throw BackupValidationException(
          'Duplicate activity record ID "$id" in backup.',
        );
      }
      final type = _requireNonEmptyString(row, 'activityType', ctx);
      if (!_activityTypes.contains(type)) {
        throw BackupValidationException('Invalid activityType "$type" in $ctx.');
      }
      final relatedId = _requireNonEmptyString(row, 'relatedRecordId', ctx);
      final pair = '$type|$relatedId';
      if (!activityPairs.add(pair)) {
        throw BackupValidationException(
          'Duplicate activity record for ($type, $relatedId).',
        );
      }
      final durationSec = _requireInt(row, 'durationSeconds', ctx);
      if (durationSec < 0) {
        throw BackupValidationException(
          'Negative durationSeconds in $ctx.',
        );
      }
      activityRecords.add(
        ActivityRecordsCompanion.insert(
          id: id,
          activityType: type,
          relatedRecordId: relatedId,
          occurredAt: _requireInt(row, 'occurredAt', ctx),
          localDate: _requireDateKey(row, 'localDate', ctx),
          utcOffsetMinutes: _requireInt(row, 'utcOffsetMinutes', ctx),
          durationSeconds: Value(durationSec),
          metadata: Value(_optionalString(row, 'metadata', ctx) ?? '{}'),
        ),
      );
    }

    // 10. Preferences
    final appPreferences = <AppPreferencesCompanion>[];
    final prefKeys = <String>{};
    for (int i = 0; i < preferencesRaw.length; i++) {
      final row = preferencesRaw[i];
      final ctx = 'appPreferences[$i]';
      final key = _requireNonEmptyString(row, 'key', ctx);
      if (!prefKeys.add(key)) {
        throw BackupValidationException(
          'Duplicate preference key "$key" in backup.',
        );
      }
      appPreferences.add(
        AppPreferencesCompanion.insert(
          key: key,
          value: _requireString(row, 'value', ctx),
          updatedAt: _requireInt(row, 'updatedAt', ctx),
        ),
      );
    }

    // 11. Reconciled widget events
    final reconciledEvents = <ReconciledWidgetEventsCompanion>[];
    final eventIds = <String>{};
    for (int i = 0; i < widgetEventsRaw.length; i++) {
      final row = widgetEventsRaw[i];
      final ctx = 'reconciledWidgetEvents[$i]';
      final eventId = _requireNonEmptyString(row, 'eventId', ctx);
      if (!eventIds.add(eventId)) {
        throw BackupValidationException(
          'Duplicate reconciled widget event ID "$eventId" in backup.',
        );
      }
      reconciledEvents.add(
        ReconciledWidgetEventsCompanion.insert(
          eventId: eventId,
          seq: _requireInt(row, 'seq', ctx),
          processedAt: _requireInt(row, 'processedAt', ctx),
        ),
      );
    }

    final summary = BackupSummary(
      exportedAtUtcMs: exportedAtUtcMs,
      exportedAtIso: exportedAtIso,
      appVersion: appVersion,
      backupVersion: backupVersion,
      dbSchemaVersion: dbSchemaVersion,
      timezone: timezone,
      categoriesCount: categories.length,
      recurrenceRulesCount: recurrenceRules.length,
      tasksCount: tasks.length,
      occurrencesCount: occurrences.length,
      remindersCount: reminders.length,
      focusSessionsCount: focusSessions.length,
      focusPausesCount: focusPauses.length,
      dailyGoalsCount: dailyGoals.length,
      activityRecordsCount: activityRecords.length,
      preferencesCount: appPreferences.length,
    );

    return ValidatedBackupBundle(
      summary: summary,
      categories: categories,
      recurrenceRules: recurrenceRules,
      tasks: tasks,
      occurrences: occurrences,
      reminders: reminders,
      focusSessions: focusSessions,
      focusPauses: focusPauses,
      dailyGoals: dailyGoals,
      activityRecords: activityRecords,
      reconciledWidgetEvents: reconciledEvents,
      appPreferences: appPreferences,
    );
  }

  static List<Map<String, dynamic>> _requireObjectList(
    Map<String, dynamic> map,
    String key,
  ) {
    if (!map.containsKey(key) || map[key] is! List) {
      throw BackupValidationException(
        'Backup data is missing array "$key".',
      );
    }
    return _convertMapList(map[key] as List, key);
  }

  static List<Map<String, dynamic>> _optionalObjectList(
    Map<String, dynamic> map,
    String key,
  ) {
    final raw = map[key];
    if (raw == null) return const <Map<String, dynamic>>[];
    if (raw is! List) {
      throw BackupValidationException('Expected array for "$key".');
    }
    return _convertMapList(raw, key);
  }

  static List<Map<String, dynamic>> _convertMapList(List raw, String key) {
    final out = <Map<String, dynamic>>[];
    for (int i = 0; i < raw.length; i++) {
      final item = raw[i];
      if (item is! Map<String, dynamic>) {
        throw BackupValidationException(
          'Expected JSON object at "$key[$i]".',
        );
      }
      out.add(item);
    }
    return out;
  }

  static int _requireInt(
    Map<String, dynamic> map,
    String key, [
    String ctx = 'root',
  ]) {
    final val = map[key];
    if (val is int) return val;
    throw BackupValidationException('Expected integer "$key" in $ctx.');
  }

  static int? _optionalInt(
    Map<String, dynamic> map,
    String key, [
    String ctx = 'root',
  ]) {
    final val = map[key];
    if (val == null) return null;
    if (val is int) return val;
    throw BackupValidationException('Expected integer or null "$key" in $ctx.');
  }

  static bool _requireBool(
    Map<String, dynamic> map,
    String key, [
    String ctx = 'root',
  ]) {
    final val = map[key];
    if (val is bool) return val;
    throw BackupValidationException('Expected boolean "$key" in $ctx.');
  }

  static String _requireString(
    Map<String, dynamic> map,
    String key, [
    String ctx = 'root',
  ]) {
    final val = map[key];
    if (val is String) return val;
    throw BackupValidationException('Expected string "$key" in $ctx.');
  }

  static String _requireNonEmptyString(
    Map<String, dynamic> map,
    String key, [
    String ctx = 'root',
  ]) {
    final val = _requireString(map, key, ctx);
    if (val.trim().isEmpty) {
      throw BackupValidationException('Field "$key" cannot be empty in $ctx.');
    }
    return val;
  }

  static String? _optionalString(
    Map<String, dynamic> map,
    String key, [
    String ctx = 'root',
  ]) {
    final val = map[key];
    if (val == null) return null;
    if (val is String) return val;
    throw BackupValidationException('Expected string or null "$key" in $ctx.');
  }

  static String _requireDateKey(
    Map<String, dynamic> map,
    String key, [
    String ctx = 'root',
  ]) {
    final val = _requireNonEmptyString(map, key, ctx);
    if (!_dateKeyPattern.hasMatch(val)) {
      throw BackupValidationException(
        'Invalid YYYY-MM-DD date "$val" for "$key" in $ctx.',
      );
    }
    return val;
  }

  static String? _optionalDateKey(
    Map<String, dynamic> map,
    String key, [
    String ctx = 'root',
  ]) {
    final val = _optionalString(map, key, ctx);
    if (val == null) return null;
    if (!_dateKeyPattern.hasMatch(val)) {
      throw BackupValidationException(
        'Invalid YYYY-MM-DD date "$val" for "$key" in $ctx.',
      );
    }
    return val;
  }
}
