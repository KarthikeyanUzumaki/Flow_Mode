import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../app/constants/app_constants.dart';
import '../../../core/database/app_database.dart';
import '../../../core/database/database_providers.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/utils/clock_provider.dart';
import '../domain/backup_models.dart';
import '../domain/csv_exporter.dart';
import 'backup_validator.dart';

/// Transactional repository for Flow Mode JSON backups, full-replacement
/// restore, and UTF-8 CSV exports.
class BackupRepository {
  BackupRepository({
    required this._db,
    DateTime Function()? nowProvider,
  }) : _nowProvider = nowProvider ?? DateTime.now;

  static const String lastBackupPrefKey = 'last_backup_at_utc_ms';
  static const String themeModePrefKey = 'theme_mode';

  final AppDatabase _db;
  final DateTime Function() _nowProvider;

  Stream<DateTime?> watchLastBackupAt() {
    return _db.activityDao.watchPreference(lastBackupPrefKey).map((raw) {
      if (raw == null) return null;
      final ms = int.tryParse(raw);
      if (ms == null || ms <= 0) return null;
      return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toLocal();
    });
  }

  Future<void> markLastBackupNow() {
    final nowMs = _nowProvider().toUtc().millisecondsSinceEpoch;
    return _db.activityDao.setPreference(
      key: lastBackupPrefKey,
      value: '$nowMs',
      updatedAtMs: nowMs,
    );
  }

  String buildTimestampedFileName({
    required String prefix,
    required String extension,
  }) {
    final stamp = DateFormat('yyyyMMdd_HHmmss').format(_nowProvider());
    return '${prefix}_$stamp.$extension';
  }

  /// Exports a complete snapshot of every Flow Mode table with metadata.
  Future<String> exportBackupJson({
    NotificationStatusSnapshot? reminderStatus,
  }) async {
    final nowLocal = _nowProvider();
    final nowUtc = nowLocal.toUtc();
    final exportedAtMs = nowUtc.millisecondsSinceEpoch;
    final status = reminderStatus ?? const NotificationStatusSnapshot.initial();

    final payload = await _db.transaction(() async {
      final categories = await _db.select(_db.categories).get();
      final rules = await _db.select(_db.recurrenceRules).get();
      final tasks = await _db.select(_db.tasks).get();
      final occurrences = await _db.select(_db.taskOccurrences).get();
      final reminders = await _db.select(_db.reminders).get();
      final sessions = await _db.select(_db.focusSessions).get();
      final pauses = await _db.select(_db.focusPauses).get();
      final goals = await _db.select(_db.dailyGoals).get();
      final activities = await _db.select(_db.activityRecords).get();
      final preferences = await _db.select(_db.appPreferences).get();
      final widgetEvents = await _db.select(_db.reconciledWidgetEvents).get();

      return <String, dynamic>{
        'format': BackupValidator.expectedFormat,
        'backupVersion': BackupValidator.currentBackupVersion,
        'dbSchemaVersion': _db.schemaVersion,
        'appVersion': AppConstants.appVersion,
        'exportedAtUtcMs': exportedAtMs,
        'exportedAtIso': nowUtc.toIso8601String(),
        'timezone': status.timezoneName,
        'reminderConfig': <String, dynamic>{
          'rollingHorizonDays': 30,
          'exactAlarmsAllowedAtExport': status.exactAlarmsAllowed,
          'notificationsEnabledAtExport': status.notificationsEnabled,
          'defaultAllDayReminderMinutes':
              ReminderScheduleCalculator.defaultAllDayDueMinutes,
        },
        'data': <String, dynamic>{
          'categories': [
            for (final c in categories)
              <String, dynamic>{
                'id': c.id,
                'name': c.name,
                'colour': c.colour,
                'isDefault': c.isDefault,
                'sortOrder': c.sortOrder,
                'createdAt': c.createdAt,
              },
          ],
          'recurrenceRules': [
            for (final r in rules)
              <String, dynamic>{
                'id': r.id,
                'taskId': r.taskId,
                'recurrenceType': r.recurrenceType,
                'recurrenceConfiguration': r.recurrenceConfiguration,
                'startDate': r.startDate,
                'endDate': r.endDate,
                'materializedUntil': r.materializedUntil,
                'isActive': r.isActive,
                'createdAt': r.createdAt,
                'updatedAt': r.updatedAt,
              },
          ],
          'tasks': [
            for (final t in tasks)
              <String, dynamic>{
                'id': t.id,
                'title': t.title,
                'description': t.description,
                'dueDate': t.dueDate,
                'dueTime': t.dueTime,
                'estimatedMinutes': t.estimatedMinutes,
                'priority': t.priority,
                'categoryId': t.categoryId,
                'status': t.status,
                'recurrenceRuleId': t.recurrenceRuleId,
                'reminderOffsetMinutes': t.reminderOffsetMinutes,
                'completedAt': t.completedAt,
                'deletedAt': t.deletedAt,
                'createdAt': t.createdAt,
                'updatedAt': t.updatedAt,
              },
          ],
          'taskOccurrences': [
            for (final o in occurrences)
              <String, dynamic>{
                'id': o.id,
                'taskId': o.taskId,
                'scheduledDate': o.scheduledDate,
                'scheduledTime': o.scheduledTime,
                'status': o.status,
                'completedAt': o.completedAt,
                'skippedAt': o.skippedAt,
                'createdAt': o.createdAt,
                'updatedAt': o.updatedAt,
              },
          ],
          'reminders': [
            for (final r in reminders)
              <String, dynamic>{
                'id': r.id,
                'taskId': r.taskId,
                'occurrenceId': r.occurrenceId,
                'title': r.title,
                'remindAtUtc': r.remindAtUtc,
                'localDate': r.localDate,
                'remindTimeMinutes': r.remindTimeMinutes,
                'notificationId': r.notificationId,
                'status': r.status,
                'createdAt': r.createdAt,
              },
          ],
          'focusSessions': [
            for (final s in sessions)
              <String, dynamic>{
                'id': s.id,
                'taskId': s.taskId,
                'taskTitleSnapshot': s.taskTitleSnapshot,
                'categoryIdSnapshot': s.categoryIdSnapshot,
                'sessionMode': s.sessionMode,
                'phase': s.phase,
                'targetDurationSeconds': s.targetDurationSeconds,
                'startedAt': s.startedAt,
                'endedAt': s.endedAt,
                'focusedDurationSeconds': s.focusedDurationSeconds,
                'status': s.status,
                'localDateStarted': s.localDateStarted,
                'bootCount': s.bootCount,
                'lastReconciledEventId': s.lastReconciledEventId,
                'updatedAt': s.updatedAt,
              },
          ],
          'focusPauses': [
            for (final p in pauses)
              <String, dynamic>{
                'id': p.id,
                'sessionId': p.sessionId,
                'pausedAt': p.pausedAt,
                'resumedAt': p.resumedAt,
                'reason': p.reason,
              },
          ],
          'dailyGoals': [
            for (final g in goals)
              <String, dynamic>{
                'id': g.id,
                'date': g.date,
                'focusGoalMinutes': g.focusGoalMinutes,
                'taskGoalCount': g.taskGoalCount,
                'createdAt': g.createdAt,
                'updatedAt': g.updatedAt,
              },
          ],
          'activityRecords': [
            for (final a in activities)
              <String, dynamic>{
                'id': a.id,
                'activityType': a.activityType,
                'relatedRecordId': a.relatedRecordId,
                'occurredAt': a.occurredAt,
                'localDate': a.localDate,
                'utcOffsetMinutes': a.utcOffsetMinutes,
                'durationSeconds': a.durationSeconds,
                'metadata': a.metadata,
              },
          ],
          'appPreferences': [
            for (final p in preferences)
              <String, dynamic>{
                'key': p.key,
                'value': p.value,
                'updatedAt': p.updatedAt,
              },
          ],
          'reconciledWidgetEvents': [
            for (final e in widgetEvents)
              <String, dynamic>{
                'eventId': e.eventId,
                'seq': e.seq,
                'processedAt': e.processedAt,
              },
          ],
        },
      };
    });

    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// Validates [rawJson] strictly without mutating any SQLite rows.
  ValidatedBackupBundle validateBackupJson(String rawJson) {
    return BackupValidator.validateAndParse(
      rawJson,
      maxDbSchemaVersion: _db.schemaVersion,
    );
  }

  /// Atomically replaces all local SQLite data with [bundle] inside a single
  /// transaction. Any failure leaves the database completely unchanged.
  Future<void> restoreFromValidatedBackup(
    ValidatedBackupBundle bundle, {
    Future<void> Function()? beforeCommitHookForTest,
  }) async {
    await _db.transaction(() async {
      // Delete child -> parent respecting RESTRICT and FK constraints.
      await _db.delete(_db.reconciledWidgetEvents).go();
      await _db.delete(_db.focusPauses).go();
      await _db.delete(_db.focusSessions).go();
      await _db.delete(_db.reminders).go();
      await _db.delete(_db.taskOccurrences).go();
      await _db.delete(_db.tasks).go();
      await _db.delete(_db.recurrenceRules).go();
      await _db.delete(_db.categories).go();
      await _db.delete(_db.dailyGoals).go();
      await _db.delete(_db.activityRecords).go();
      await _db.delete(_db.appPreferences).go();

      // Insert parent -> child preserving exact validated IDs & constraints.
      for (final row in bundle.categories) {
        await _db.into(_db.categories).insert(row);
      }
      for (final row in bundle.recurrenceRules) {
        await _db.into(_db.recurrenceRules).insert(row);
      }
      for (final row in bundle.tasks) {
        await _db.into(_db.tasks).insert(row);
      }
      for (final row in bundle.occurrences) {
        await _db.into(_db.taskOccurrences).insert(row);
      }
      for (final row in bundle.reminders) {
        await _db.into(_db.reminders).insert(row);
      }
      for (final row in bundle.focusSessions) {
        await _db.into(_db.focusSessions).insert(row);
      }
      for (final row in bundle.focusPauses) {
        await _db.into(_db.focusPauses).insert(row);
      }
      for (final row in bundle.dailyGoals) {
        await _db.into(_db.dailyGoals).insert(row);
      }
      for (final row in bundle.activityRecords) {
        await _db.into(_db.activityRecords).insert(row);
      }
      for (final row in bundle.reconciledWidgetEvents) {
        await _db.into(_db.reconciledWidgetEvents).insert(row);
      }
      for (final row in bundle.appPreferences) {
        await _db.into(_db.appPreferences).insert(row);
      }

      if (beforeCommitHookForTest != null) {
        await beforeCommitHookForTest();
      }
    });
  }

  /// Generates the requested UTF-8 CSV dataset from consistent DB state.
  Future<String> exportCsv(CsvExportKind kind) {
    return _db.transaction(() async {
      switch (kind) {
        case CsvExportKind.tasksHistory:
          final categories = await _db.select(_db.categories).get();
          final tasks = await _db.select(_db.tasks).get();
          final rules = await _db.select(_db.recurrenceRules).get();
          final occurrences = await _db.select(_db.taskOccurrences).get();
          return CsvExporter.buildTasksHistoryCsv(
            categories: categories,
            tasks: tasks,
            recurrenceRules: rules,
            occurrences: occurrences,
          );
        case CsvExportKind.focusSessions:
          final sessions = await _db.select(_db.focusSessions).get();
          final pauses = await _db.select(_db.focusPauses).get();
          final tasks = await _db.select(_db.tasks).get();
          final categories = await _db.select(_db.categories).get();
          return CsvExporter.buildFocusSessionsCsv(
            sessions: sessions,
            pauses: pauses,
            tasks: tasks,
            categories: categories,
          );
        case CsvExportKind.dailySummary:
          final activities = await _db.select(_db.activityRecords).get();
          final sessions = await _db.select(_db.focusSessions).get();
          final pauses = await _db.select(_db.focusPauses).get();
          final goals = await _db.select(_db.dailyGoals).get();
          return CsvExporter.buildDailySummaryCsv(
            activityRecords: activities,
            sessions: sessions,
            pauses: pauses,
            dailyGoals: goals,
            now: _nowProvider(),
          );
      }
    });
  }
}

final backupRepositoryProvider = Provider<BackupRepository>((ref) {
  return BackupRepository(
    db: ref.watch(appDatabaseProvider),
    nowProvider: ref.watch(nowProvider),
  );
});

final lastBackupAtProvider = StreamProvider<DateTime?>((ref) {
  return ref.watch(backupRepositoryProvider).watchLastBackupAt();
});
