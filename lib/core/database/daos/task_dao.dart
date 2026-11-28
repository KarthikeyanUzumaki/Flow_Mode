import 'package:drift/drift.dart';

import '../app_database.dart';
import '../tables/analytics_tables.dart';
import '../tables/categories_table.dart';
import '../tables/focus_tables.dart';
import '../tables/tasks_table.dart';

part 'task_dao.g.dart';

/// Joined row returned when querying one-off tasks.
class OneOffTaskWithCategory {
  const OneOffTaskWithCategory({
    required this.task,
    this.category,
  });

  final TaskRow task;
  final CategoryRow? category;
}

/// Joined row returned when querying recurring task occurrences.
class OccurrenceWithParent {
  const OccurrenceWithParent({
    required this.occurrence,
    required this.task,
    this.category,
    this.rule,
  });

  final TaskOccurrenceRow occurrence;
  final TaskRow task;
  final CategoryRow? category;
  final RecurrenceRuleRow? rule;
}

@DriftAccessor(
  tables: [
    Tasks,
    TaskOccurrences,
    RecurrenceRules,
    Categories,
    Reminders,
    ActivityRecords,
    FocusSessions,
  ],
)
class TaskDao extends DatabaseAccessor<AppDatabase> with _$TaskDaoMixin {
  TaskDao(super.db);

  Future<TaskRow?> getTaskById(String id) {
    return (select(tasks)..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  Future<RecurrenceRuleRow?> getRuleById(String id) {
    return (select(recurrenceRules)..where((t) => t.id.equals(id)))
        .getSingleOrNull();
  }

  Future<TaskOccurrenceRow?> getOccurrenceById(String id) {
    return (select(taskOccurrences)..where((t) => t.id.equals(id)))
        .getSingleOrNull();
  }

  Future<TaskOccurrenceRow?> getOccurrenceByTaskAndDate(
    String taskId,
    String scheduledDate,
  ) {
    return (select(taskOccurrences)
          ..where(
            (t) =>
                t.taskId.equals(taskId) & t.scheduledDate.equals(scheduledDate),
          ))
        .getSingleOrNull();
  }

  Future<List<TaskOccurrenceRow>> getOccurrencesForTask(String taskId) {
    return (select(taskOccurrences)
          ..where((t) => t.taskId.equals(taskId))
          ..orderBy([(t) => OrderingTerm.asc(t.scheduledDate)]))
        .get();
  }

  Future<List<RecurrenceRuleRow>> getActiveRecurrenceRules() async {
    final query = select(recurrenceRules).join([
      innerJoin(tasks, tasks.id.equalsExp(recurrenceRules.taskId)),
    ])
      ..where(
        recurrenceRules.isActive.equals(true) &
            tasks.deletedAt.isNull() &
            tasks.status.equals('active'),
      );

    final rows = await query.get();
    return rows.map((row) => row.readTable(recurrenceRules)).toList();
  }

  Stream<List<OneOffTaskWithCategory>> watchActiveOneOffTasks() {
    final query = select(tasks).join([
      leftOuterJoin(categories, categories.id.equalsExp(tasks.categoryId)),
    ])
      ..where(
        tasks.deletedAt.isNull() & tasks.recurrenceRuleId.isNull(),
      )
      ..orderBy([
        OrderingTerm.asc(tasks.dueDate),
        OrderingTerm.asc(tasks.dueTime),
        OrderingTerm.desc(tasks.createdAt),
      ]);

    return query.watch().map(
          (rows) => rows
              .map(
                (row) => OneOffTaskWithCategory(
                  task: row.readTable(tasks),
                  category: row.readTableOrNull(categories),
                ),
              )
              .toList(),
        );
  }

  Stream<List<OccurrenceWithParent>> watchAllActiveOccurrences() {
    final query = select(taskOccurrences).join([
      innerJoin(tasks, tasks.id.equalsExp(taskOccurrences.taskId)),
      leftOuterJoin(categories, categories.id.equalsExp(tasks.categoryId)),
      leftOuterJoin(
        recurrenceRules,
        recurrenceRules.id.equalsExp(tasks.recurrenceRuleId),
      ),
    ])
      ..where(tasks.deletedAt.isNull())
      ..orderBy([
        OrderingTerm.asc(taskOccurrences.scheduledDate),
        OrderingTerm.asc(taskOccurrences.scheduledTime),
        OrderingTerm.desc(taskOccurrences.createdAt),
      ]);

    return query.watch().map(
          (rows) => rows
              .map(
                (row) => OccurrenceWithParent(
                  occurrence: row.readTable(taskOccurrences),
                  task: row.readTable(tasks),
                  category: row.readTableOrNull(categories),
                  rule: row.readTableOrNull(recurrenceRules),
                ),
              )
              .toList(),
        );
  }

  Future<List<OneOffTaskWithCategory>> getActiveOneOffTasks() async {
    final query = select(tasks).join([
      leftOuterJoin(categories, categories.id.equalsExp(tasks.categoryId)),
    ])
      ..where(
        tasks.deletedAt.isNull() & tasks.recurrenceRuleId.isNull(),
      )
      ..orderBy([
        OrderingTerm.asc(tasks.dueDate),
        OrderingTerm.asc(tasks.dueTime),
        OrderingTerm.desc(tasks.createdAt),
      ]);

    final rows = await query.get();
    return rows
        .map(
          (row) => OneOffTaskWithCategory(
            task: row.readTable(tasks),
            category: row.readTableOrNull(categories),
          ),
        )
        .toList();
  }

  Future<List<OccurrenceWithParent>> getAllActiveOccurrences() async {
    final query = select(taskOccurrences).join([
      innerJoin(tasks, tasks.id.equalsExp(taskOccurrences.taskId)),
      leftOuterJoin(categories, categories.id.equalsExp(tasks.categoryId)),
      leftOuterJoin(
        recurrenceRules,
        recurrenceRules.id.equalsExp(tasks.recurrenceRuleId),
      ),
    ])
      ..where(tasks.deletedAt.isNull())
      ..orderBy([
        OrderingTerm.asc(taskOccurrences.scheduledDate),
        OrderingTerm.asc(taskOccurrences.scheduledTime),
        OrderingTerm.desc(taskOccurrences.createdAt),
      ]);

    final rows = await query.get();
    return rows
        .map(
          (row) => OccurrenceWithParent(
            occurrence: row.readTable(taskOccurrences),
            task: row.readTable(tasks),
            category: row.readTableOrNull(categories),
            rule: row.readTableOrNull(recurrenceRules),
          ),
        )
        .toList();
  }

  Future<void> insertTask(TasksCompanion entry) {
    return into(tasks).insert(entry);
  }

  Future<int> updateTaskById(String id, TasksCompanion companion) {
    return (update(tasks)..where((t) => t.id.equals(id))).write(companion);
  }

  Future<void> insertRecurrenceRule(RecurrenceRulesCompanion entry) {
    return into(recurrenceRules).insert(entry);
  }

  Future<int> updateRecurrenceRuleById(
    String id,
    RecurrenceRulesCompanion companion,
  ) {
    return (update(recurrenceRules)..where((t) => t.id.equals(id)))
        .write(companion);
  }

  Future<void> insertOccurrenceIgnoreConflict(TaskOccurrencesCompanion entry) {
    return into(taskOccurrences).insert(
      entry,
      mode: InsertMode.insertOrIgnore,
    );
  }

  Future<int> updateOccurrenceById(
    String id,
    TaskOccurrencesCompanion companion,
  ) {
    return (update(taskOccurrences)..where((t) => t.id.equals(id)))
        .write(companion);
  }

  Future<int> updateFuturePendingOccurrencesForTask({
    required String taskId,
    required String fromDate,
    required TaskOccurrencesCompanion companion,
  }) {
    return (update(taskOccurrences)
          ..where(
            (t) =>
                t.taskId.equals(taskId) &
                t.scheduledDate.isBiggerOrEqualValue(fromDate) &
                t.status.equals('pending'),
          ))
        .write(companion);
  }

  Future<int> deleteFuturePendingOccurrences({
    required String taskId,
    required String fromDate,
  }) {
    return (delete(taskOccurrences)
          ..where(
            (t) =>
                t.taskId.equals(taskId) &
                t.scheduledDate.isBiggerOrEqualValue(fromDate) &
                t.status.equals('pending'),
          ))
        .go();
  }

  Future<int> deleteAllPendingOccurrencesForTask(String taskId) {
    return (delete(taskOccurrences)
          ..where((t) => t.taskId.equals(taskId) & t.status.equals('pending')))
        .go();
  }

  Future<int> deleteAllOccurrencesForTask(String taskId) {
    return (delete(taskOccurrences)..where((t) => t.taskId.equals(taskId))).go();
  }

  Future<void> deleteTaskCompletionActivitiesForTask(String taskId) async {
    final occurrences = await getOccurrencesForTask(taskId);
    final occIds = occurrences.map((o) => o.id).toList();

    await (delete(activityRecords)
          ..where(
            (t) =>
                t.activityType.equals('task_completed') &
                t.relatedRecordId.equals(taskId),
          ))
        .go();

    if (occIds.isNotEmpty) {
      await (delete(activityRecords)
            ..where(
              (t) =>
                  t.activityType.equals('occurrence_completed') &
                  t.relatedRecordId.isIn(occIds),
            ))
          .go();
    }
  }

  Future<void> insertReminder(RemindersCompanion entry) {
    return into(reminders).insert(entry);
  }

  Future<ReminderRow?> getReminderByNotificationId(int notificationId) {
    return (select(reminders)
          ..where((t) => t.notificationId.equals(notificationId)))
        .getSingleOrNull();
  }

  Future<ReminderRow?> getReminderForOneOffTask(String taskId) {
    return (select(reminders)
          ..where((t) => t.taskId.equals(taskId) & t.occurrenceId.isNull()))
        .getSingleOrNull();
  }

  Future<ReminderRow?> getReminderForOccurrence(String occurrenceId) {
    return (select(reminders)
          ..where((t) => t.occurrenceId.equals(occurrenceId)))
        .getSingleOrNull();
  }

  Future<void> upsertReminderByTarget(RemindersCompanion entry) async {
    await into(reminders).insertOnConflictUpdate(entry);
  }

  Future<int> cancelPendingRemindersForTask(String taskId) {
    return (update(reminders)
          ..where(
            (t) => t.taskId.equals(taskId) & t.status.equals('scheduled'),
          ))
        .write(const RemindersCompanion(status: Value('cancelled')));
  }

  Future<int> cancelPendingReminderForOccurrence(String occurrenceId) {
    return (update(reminders)
          ..where(
            (t) =>
                t.occurrenceId.equals(occurrenceId) &
                t.status.equals('scheduled'),
          ))
        .write(const RemindersCompanion(status: Value('cancelled')));
  }

  Future<int> deleteScheduledRemindersForTask(String taskId) {
    return (delete(reminders)
          ..where(
            (t) => t.taskId.equals(taskId) & t.status.equals('scheduled'),
          ))
        .go();
  }

  Future<int> deleteAllRemindersForTask(String taskId) {
    return (delete(reminders)..where((t) => t.taskId.equals(taskId))).go();
  }

  Future<int> deleteReminderForOccurrence(String occurrenceId) {
    return (delete(reminders)
          ..where((t) => t.occurrenceId.equals(occurrenceId)))
        .go();
  }

  Future<List<ReminderRow>> getAllScheduledReminders() {
    return (select(reminders)
          ..where((t) => t.status.equals('scheduled'))
          ..orderBy([(t) => OrderingTerm.asc(t.remindAtUtc)]))
        .get();
  }

  Stream<List<ReminderRow>> watchAllScheduledReminders() {
    return (select(reminders)
          ..where((t) => t.status.equals('scheduled'))
          ..orderBy([(t) => OrderingTerm.asc(t.remindAtUtc)]))
        .watch();
  }

  Stream<List<ReminderRow>> watchScheduledRemindersForDate(String dateKey) {
    return (select(reminders)
          ..where(
            (t) =>
                t.localDate.equals(dateKey) & t.status.equals('scheduled'),
          )
          ..orderBy([(t) => OrderingTerm.asc(t.remindTimeMinutes)]))
        .watch();
  }

  Future<void> upsertActivityRecordIgnoreConflict(
    ActivityRecordsCompanion entry,
  ) {
    return into(activityRecords).insert(
      entry,
      mode: InsertMode.insertOrIgnore,
    );
  }

  Future<int> deleteActivityRecordFor({
    required String activityType,
    required String relatedRecordId,
  }) {
    return (delete(activityRecords)
          ..where(
            (t) =>
                t.activityType.equals(activityType) &
                t.relatedRecordId.equals(relatedRecordId),
          ))
        .go();
  }

  /// Checks whether any historical record depends on [taskId].
  Future<bool> hasHistoricalRecordsForTask(String taskId) async {
    final task = await getTaskById(taskId);
    if (task != null &&
        (task.completedAt != null || task.status == 'completed')) {
      return true;
    }

    final workedOccurrence = await (select(taskOccurrences)
          ..where(
            (t) =>
                t.taskId.equals(taskId) &
                t.status.isIn(const ['completed', 'skipped']),
          )
          ..limit(1))
        .getSingleOrNull();
    if (workedOccurrence != null) {
      return true;
    }

    final linkedSession = await (select(focusSessions)
          ..where((t) => t.taskId.equals(taskId))
          ..limit(1))
        .getSingleOrNull();
    return linkedSession != null;
  }

  /// Checks whether any [FocusSessions] row references [taskId].
  Future<bool> hasLinkedFocusSession(String taskId) async {
    final linkedSession = await (select(focusSessions)
          ..where((t) => t.taskId.equals(taskId))
          ..limit(1))
        .getSingleOrNull();
    return linkedSession != null;
  }

  Future<int> deleteUnworkedTaskRow(String taskId) {
    return (delete(tasks)..where((t) => t.id.equals(taskId))).go();
  }

  Future<int> deleteRulesForTask(String taskId) {
    return (delete(recurrenceRules)..where((t) => t.taskId.equals(taskId))).go();
  }

  Future<List<OccurrenceWithParent>> getOccurrencesInScheduledRange(
    String startDate,
    String endDate,
  ) async {
    final query = select(taskOccurrences).join([
      innerJoin(tasks, tasks.id.equalsExp(taskOccurrences.taskId)),
      leftOuterJoin(categories, categories.id.equalsExp(tasks.categoryId)),
    ])
      ..where(
        taskOccurrences.scheduledDate.isBiggerOrEqualValue(startDate) &
            taskOccurrences.scheduledDate.isSmallerOrEqualValue(endDate) &
            tasks.deletedAt.isNull(),
      )
      ..orderBy([OrderingTerm.asc(taskOccurrences.scheduledDate)]);

    final rows = await query.get();
    return rows
        .map(
          (row) => OccurrenceWithParent(
            occurrence: row.readTable(taskOccurrences),
            task: row.readTable(tasks),
            category: row.readTableOrNull(categories),
          ),
        )
        .toList();
  }
}
