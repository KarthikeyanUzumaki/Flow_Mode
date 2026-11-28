import 'package:flutter/foundation.dart';

import '../../../core/database/app_database.dart';

/// Exception thrown when a JSON backup cannot be parsed, fails schema/version
/// checks, violates uniqueness/referential integrity, or cannot be applied.
class BackupValidationException implements Exception {
  const BackupValidationException(this.message);

  final String message;

  @override
  String toString() => 'BackupValidationException: $message';
}

enum CsvExportKind {
  tasksHistory('tasks_history', 'Task history CSV'),
  focusSessions('focus_sessions', 'Focus history CSV'),
  dailySummary('daily_summary', 'Productivity summary CSV');

  const CsvExportKind(this.filePrefix, this.label);

  final String filePrefix;
  final String label;
}

@immutable
class BackupSummary {
  const BackupSummary({
    required this.exportedAtUtcMs,
    required this.exportedAtIso,
    required this.appVersion,
    required this.backupVersion,
    required this.dbSchemaVersion,
    required this.timezone,
    required this.categoriesCount,
    required this.recurrenceRulesCount,
    required this.tasksCount,
    required this.occurrencesCount,
    required this.remindersCount,
    required this.focusSessionsCount,
    required this.focusPausesCount,
    required this.dailyGoalsCount,
    required this.activityRecordsCount,
    required this.preferencesCount,
  });

  final int exportedAtUtcMs;
  final String exportedAtIso;
  final String appVersion;
  final int backupVersion;
  final int dbSchemaVersion;
  final String timezone;
  final int categoriesCount;
  final int recurrenceRulesCount;
  final int tasksCount;
  final int occurrencesCount;
  final int remindersCount;
  final int focusSessionsCount;
  final int focusPausesCount;
  final int dailyGoalsCount;
  final int activityRecordsCount;
  final int preferencesCount;
}

@immutable
class ValidatedBackupBundle {
  const ValidatedBackupBundle({
    required this.summary,
    required this.categories,
    required this.recurrenceRules,
    required this.tasks,
    required this.occurrences,
    required this.reminders,
    required this.focusSessions,
    required this.focusPauses,
    required this.dailyGoals,
    required this.activityRecords,
    required this.reconciledWidgetEvents,
    required this.appPreferences,
  });

  final BackupSummary summary;
  final List<CategoriesCompanion> categories;
  final List<RecurrenceRulesCompanion> recurrenceRules;
  final List<TasksCompanion> tasks;
  final List<TaskOccurrencesCompanion> occurrences;
  final List<RemindersCompanion> reminders;
  final List<FocusSessionsCompanion> focusSessions;
  final List<FocusPausesCompanion> focusPauses;
  final List<DailyGoalsCompanion> dailyGoals;
  final List<ActivityRecordsCompanion> activityRecords;
  final List<ReconciledWidgetEventsCompanion> reconciledWidgetEvents;
  final List<AppPreferencesCompanion> appPreferences;
}

@immutable
class BackupRestoreResult {
  const BackupRestoreResult({
    required this.summary,
    required this.reconciledRemindersCount,
  });

  final BackupSummary summary;
  final int reconciledRemindersCount;
}
