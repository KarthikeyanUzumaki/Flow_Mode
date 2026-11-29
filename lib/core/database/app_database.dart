import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../services/google_auth_service.dart';
import 'daos/activity_dao.dart';
import 'daos/category_dao.dart';
import 'daos/focus_dao.dart';
import 'daos/task_dao.dart';
import 'seed.dart';
import 'tables/analytics_tables.dart';
import 'tables/categories_table.dart';
import 'tables/focus_tables.dart';
import 'tables/tasks_table.dart';

part 'app_database.g.dart';

@DriftDatabase(
  tables: [
    Categories,
    RecurrenceRules,
    Tasks,
    TaskOccurrences,
    Reminders,
    FocusSessions,
    FocusPauses,
    DailyGoals,
    ActivityRecords,
    ReconciledWidgetEvents,
    AppPreferences,
  ],
  daos: [
    CategoryDao,
    TaskDao,
    FocusDao,
    ActivityDao,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase() : this.forAccount(accountKey: kOfflineGuestAccountKey);

  AppDatabase.forAccount({
    required String accountKey,
    Directory? storageDirectoryOverride,
  }) : super(
          _openAccountConnection(
            accountKey: accountKey,
            storageDirectoryOverride: storageDirectoryOverride,
          ),
        );

  AppDatabase.forTesting(super.executor);

  @override
  int get schemaVersion => 1;

  static QueryExecutor _openAccountConnection({
    required String accountKey,
    Directory? storageDirectoryOverride,
  }) {
    final safeAccount = accountKey.trim().isEmpty
        ? kOfflineGuestAccountKey
        : accountKey.trim();
    final dbName = 'flow_mode_$safeAccount';

    return driftDatabase(
      name: dbName,
      native: DriftNativeOptions(
        databasePath: () async {
          final dir = storageDirectoryOverride ??
              await getApplicationDocumentsDirectory();
          if (!await dir.exists()) {
            await dir.create(recursive: true);
          }
          final targetFile = File(p.join(dir.path, '$dbName.sqlite'));
          if (safeAccount != kOfflineGuestAccountKey) {
            await migrateLegacyDatabaseIfNeeded(
              directory: dir,
              targetFile: targetFile,
            );
          }
          return targetFile.path;
        },
        tempDirectoryPath: storageDirectoryOverride != null
            ? () async => storageDirectoryOverride.path
            : null,
      ),
    );
  }

  /// Preserves a pre-existing single-file `flow_mode.sqlite` database by
  /// moving it into the first signed-in account's scoped database path.
  @visibleForTesting
  static Future<bool> migrateLegacyDatabaseIfNeeded({
    required Directory directory,
    required File targetFile,
  }) async {
    final legacyFile = File(p.join(directory.path, 'flow_mode.sqlite'));
    if (!await legacyFile.exists() || await targetFile.exists()) {
      return false;
    }

    await _moveFile(legacyFile, targetFile.path);
    for (final suffix in const <String>['-wal', '-shm']) {
      final legacyAux = File('${legacyFile.path}$suffix');
      final targetAux = File('${targetFile.path}$suffix');
      if (await legacyAux.exists() && !await targetAux.exists()) {
        await _moveFile(legacyAux, targetAux.path);
      }
    }
    return true;
  }

  static Future<void> _moveFile(File source, String destinationPath) async {
    try {
      await source.rename(destinationPath);
    } catch (_) {
      await source.copy(destinationPath);
      await source.delete();
    }
  }

  @override
  MigrationStrategy get migration {
    return MigrationStrategy(
      onCreate: (Migrator m) async {
        await m.createAll();
        await _createCustomIndexes();
      },
      onUpgrade: (Migrator m, int from, int to) async {
        // Incremental migrations will live here cleanly as schemaVersion advances.
      },
      beforeOpen: (OpeningDetails details) async {
        await customStatement('PRAGMA foreign_keys = ON;');
        await _createCustomIndexes();
        await seedDefaultCategories(this);
        await _purgePreMaterializedFutureOccurrences();
      },
    );
  }

  Future<void> _purgePreMaterializedFutureOccurrences() async {
    final now = DateTime.now();
    final y = now.year.toString().padLeft(4, '0');
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    final todayKey = '$y-$m-$d';
    await customStatement(
      "DELETE FROM reminders WHERE occurrence_id IN (SELECT id FROM task_occurrences WHERE status IN ('pending', 'in_progress') AND scheduled_date > ?)",
      [todayKey],
    );
    await customStatement(
      "DELETE FROM task_occurrences WHERE status IN ('pending', 'in_progress') AND scheduled_date > ?",
      [todayKey],
    );
  }

  Future<void> _createCustomIndexes() async {
    const statements = <String>[
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_categories_name_nocase ON categories (name COLLATE NOCASE);',
      'CREATE INDEX IF NOT EXISTS idx_tasks_deleted_due_status ON tasks (deleted_at, due_date, status);',
      'CREATE INDEX IF NOT EXISTS idx_tasks_due_status_created ON tasks (due_date, status, created_at);',
      'CREATE INDEX IF NOT EXISTS idx_tasks_completed_at ON tasks (completed_at);',
      'CREATE INDEX IF NOT EXISTS idx_tasks_category ON tasks (category_id);',
      'CREATE INDEX IF NOT EXISTS idx_tasks_priority_status ON tasks (priority, status);',
      'CREATE INDEX IF NOT EXISTS idx_recurrence_rules_task ON recurrence_rules (task_id, is_active);',
      'CREATE INDEX IF NOT EXISTS idx_occurrences_date_status ON task_occurrences (scheduled_date, status);',
      'CREATE INDEX IF NOT EXISTS idx_occurrences_task_status_date ON task_occurrences (task_id, status, scheduled_date);',
      'CREATE INDEX IF NOT EXISTS idx_reminders_date_status ON reminders (local_date, status);',
      "CREATE UNIQUE INDEX IF NOT EXISTS idx_single_active_focus ON focus_sessions (1) WHERE status IN ('running', 'paused');",
      'CREATE INDEX IF NOT EXISTS idx_focus_date_status ON focus_sessions (local_date_started, status);',
      'CREATE INDEX IF NOT EXISTS idx_focus_status_started ON focus_sessions (status, started_at);',
      'CREATE INDEX IF NOT EXISTS idx_focus_task ON focus_sessions (task_id);',
      'CREATE INDEX IF NOT EXISTS idx_focus_pauses_session ON focus_pauses (session_id, paused_at);',
      'CREATE INDEX IF NOT EXISTS idx_activity_date_type ON activity_records (local_date, activity_type);',
      'CREATE INDEX IF NOT EXISTS idx_activity_occurred_at ON activity_records (occurred_at);',
    ];

    for (final sql in statements) {
      await customStatement(sql);
    }
  }
}
