import 'package:drift/drift.dart';

import 'categories_table.dart';

/// Recurrence rules governing recurring parent tasks.
@DataClassName('RecurrenceRuleRow')
class RecurrenceRules extends Table {
  TextColumn get id => text()();
  TextColumn get taskId => text()();
  TextColumn get recurrenceType => text()();
  TextColumn get recurrenceConfiguration => text()();
  TextColumn get startDate => text()();
  TextColumn get endDate => text().nullable()();
  TextColumn get materializedUntil => text().nullable()();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<String> get customConstraints => <String>[
        "CHECK (recurrence_type IN ('daily', 'weekdays', 'weekly', 'monthly', 'custom'))",
      ];
}

/// Parent task definitions.
///
/// For one-off tasks (`recurrence_rule_id IS NULL`), `status` and `completed_at`
/// hold the completion state. For recurring tasks (`recurrence_rule_id IS NOT NULL`),
/// `status` is strictly definition lifecycle (`active | stopped | archived`),
/// `completed_at` MUST be NULL, and `task_occurrences` is the sole completion source.
@DataClassName('TaskRow')
class Tasks extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get description => text().withDefault(const Constant(''))();
  TextColumn get dueDate => text().nullable()();
  IntColumn get dueTime => integer().nullable()();
  IntColumn get estimatedMinutes => integer().nullable()();
  TextColumn get priority => text()();
  TextColumn get categoryId => text()
      .nullable()
      .references(Categories, #id, onDelete: KeyAction.setNull)();
  TextColumn get status => text()();
  TextColumn get recurrenceRuleId => text()
      .nullable()
      .references(RecurrenceRules, #id, onDelete: KeyAction.setNull)();
  IntColumn get reminderOffsetMinutes => integer().nullable()();
  IntColumn get completedAt => integer().nullable()();
  IntColumn get deletedAt => integer().nullable()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<String> get customConstraints => <String>[
        'CHECK (length(trim(title)) > 0)',
        'CHECK (due_time IS NULL OR (due_time >= 0 AND due_time < 1440))',
        'CHECK (estimated_minutes IS NULL OR estimated_minutes > 0)',
        "CHECK (priority IN ('high', 'medium', 'low'))",
        "CHECK ((recurrence_rule_id IS NULL AND status IN ('todo', 'in_progress', 'completed', 'archived')) OR (recurrence_rule_id IS NOT NULL AND status IN ('active', 'stopped', 'archived') AND completed_at IS NULL))",
      ];
}

/// Sole source of truth for recurring task instance completion/skip states.
@DataClassName('TaskOccurrenceRow')
class TaskOccurrences extends Table {
  TextColumn get id => text()();
  TextColumn get taskId =>
      text().references(Tasks, #id, onDelete: KeyAction.restrict)();
  TextColumn get scheduledDate => text()();
  IntColumn get scheduledTime => integer().nullable()();
  TextColumn get status => text()();
  IntColumn get completedAt => integer().nullable()();
  IntColumn get skippedAt => integer().nullable()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<Set<Column<Object>>> get uniqueKeys => <Set<Column<Object>>>[
        {taskId, scheduledDate},
      ];

  @override
  List<String> get customConstraints => <String>[
        'CHECK (scheduled_time IS NULL OR (scheduled_time >= 0 AND scheduled_time < 1440))',
        "CHECK (status IN ('pending', 'in_progress', 'completed', 'skipped'))",
      ];
}

/// Scheduled reminders linked to one-off tasks or specific occurrences.
@DataClassName('ReminderRow')
class Reminders extends Table {
  TextColumn get id => text()();
  TextColumn get taskId => text()
      .nullable()
      .references(Tasks, #id, onDelete: KeyAction.cascade)();
  TextColumn get occurrenceId => text()
      .nullable()
      .references(TaskOccurrences, #id, onDelete: KeyAction.cascade)();
  TextColumn get title => text()();
  IntColumn get remindAtUtc => integer()();
  TextColumn get localDate => text()();
  IntColumn get remindTimeMinutes => integer()();
  IntColumn get notificationId => integer().unique()();
  TextColumn get status => text()();
  IntColumn get createdAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<String> get customConstraints => <String>[
        'CHECK (remind_time_minutes >= 0 AND remind_time_minutes < 1440)',
        "CHECK (status IN ('scheduled', 'triggered', 'dismissed', 'cancelled'))",
      ];
}
