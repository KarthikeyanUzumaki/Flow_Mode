import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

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
  AppDatabase() : super(_openDefaultConnection());

  AppDatabase.forTesting(super.executor);

  @override
  int get schemaVersion => 1;

  static QueryExecutor _openDefaultConnection() {
    return driftDatabase(name: 'flow_mode');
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
        await seedDefaultCategories(this);
      },
    );
  }

  Future<void> _createCustomIndexes() async {
    const statements = <String>[
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_categories_name_nocase ON categories (name COLLATE NOCASE);',
      'CREATE INDEX IF NOT EXISTS idx_tasks_deleted_due_status ON tasks (deleted_at, due_date, status);',
      'CREATE INDEX IF NOT EXISTS idx_tasks_category ON tasks (category_id);',
      'CREATE INDEX IF NOT EXISTS idx_tasks_priority_status ON tasks (priority, status);',
      'CREATE INDEX IF NOT EXISTS idx_recurrence_rules_task ON recurrence_rules (task_id, is_active);',
      'CREATE INDEX IF NOT EXISTS idx_occurrences_date_status ON task_occurrences (scheduled_date, status);',
      'CREATE INDEX IF NOT EXISTS idx_occurrences_task_status_date ON task_occurrences (task_id, status, scheduled_date);',
      'CREATE INDEX IF NOT EXISTS idx_reminders_date_status ON reminders (local_date, status);',
      "CREATE UNIQUE INDEX IF NOT EXISTS idx_single_active_focus ON focus_sessions (1) WHERE status IN ('running', 'paused');",
      'CREATE INDEX IF NOT EXISTS idx_focus_date_status ON focus_sessions (local_date_started, status);',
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
