import 'package:drift/drift.dart';

/// Configured daily focus & optional task count targets by local date (`YYYY-MM-DD`).
@DataClassName('DailyGoalRow')
class DailyGoals extends Table {
  TextColumn get id => text()();
  TextColumn get date => text().unique()();
  IntColumn get focusGoalMinutes => integer()();
  IntColumn get taskGoalCount => integer().nullable()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<String> get customConstraints => <String>[
        'CHECK (focus_goal_minutes > 0)',
        'CHECK (task_goal_count IS NULL OR task_goal_count > 0)',
      ];
}

/// Immutable historical record backing contribution heatmap analytics.
@DataClassName('ActivityRecordRow')
class ActivityRecords extends Table {
  TextColumn get id => text()();
  TextColumn get activityType => text()();
  TextColumn get relatedRecordId => text()();
  IntColumn get occurredAt => integer()();
  TextColumn get localDate => text()();
  IntColumn get utcOffsetMinutes => integer()();
  IntColumn get durationSeconds => integer().withDefault(const Constant(0))();
  TextColumn get metadata => text().withDefault(const Constant('{}'))();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => <Set<Column<Object>>>[
        {activityType, relatedRecordId},
      ];

  @override
  List<String> get customConstraints => <String>[
        "CHECK (activity_type IN ('task_completed', 'occurrence_completed', 'focus_completed'))",
        'CHECK (duration_seconds >= 0)',
      ];
}

/// Idempotency table preventing replay duplication of native widget journal events.
@DataClassName('ReconciledWidgetEventRow')
class ReconciledWidgetEvents extends Table {
  TextColumn get eventId => text()();
  IntColumn get seq => integer()();
  IntColumn get processedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {eventId};
}

/// Key-value local user preferences persisted inside SQLite for offline backup/restore.
@DataClassName('AppPreferenceRow')
class AppPreferences extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {key};
}
