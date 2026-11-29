import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flow_mode/app/constants/app_constants.dart';
import 'package:flow_mode/core/database/app_database.dart';
import 'package:flow_mode/core/models/recurrence_models.dart';
import 'package:flow_mode/core/utils/date_time_utils.dart';
import 'package:flow_mode/features/progress/data/activity_repository.dart';
import 'package:flow_mode/features/tasks/data/category_repository.dart';
import 'package:flow_mode/features/tasks/data/task_repository.dart';
import 'package:flow_mode/features/tasks/domain/task_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  DateTime fixedNow = DateTime(2026, 11, 27, 10, 0);

  AppDatabase openMemoryDb() => AppDatabase.forTesting(NativeDatabase.memory());

  group('SQLite schema, constraints, and seeding', () {
    late AppDatabase db;
    late CategoryRepository categoryRepo;

    setUp(() async {
      db = openMemoryDb();
      categoryRepo = CategoryRepository(db: db, nowProvider: () => fixedNow);
      await categoryRepo.getCategories(); // triggers beforeOpen seeding
    });

    tearDown(() async {
      await db.close();
    });

    test('seeds 6 default categories idempotently and enforces unique case-insensitive names', () async {
      final cats = await categoryRepo.getCategories();
      expect(
        cats.map((c) => c.name).toList(),
        ['Study', 'Work', 'Personal', 'Fitness', 'Health', 'Other'],
      );

      final custom = await categoryRepo.createCategory(
        name: 'Deep Research',
        colour: 0xFF123456,
      );
      expect(custom.isDefault, isFalse);

      await expectLater(
        () => categoryRepo.createCategory(
          name: 'deep research',
          colour: 0xFF654321,
        ),
        throwsA(isA<DuplicateCategoryException>()),
      );

      await expectLater(
        () => categoryRepo.deleteCustomCategory('cat_work'),
        throwsStateError,
      );
    });

    test('enforces single completion authority CHECK constraint on recurring parent tasks', () async {
      final nowMs = fixedNow.toUtc().millisecondsSinceEpoch;
      await db.taskDao.insertTask(
        TasksCompanion.insert(
          id: 't_parent',
          title: 'Daily Habit',
          priority: 'medium',
          status: 'todo',
          createdAt: nowMs,
          updatedAt: nowMs,
        ),
      );
      await db.taskDao.insertRecurrenceRule(
        RecurrenceRulesCompanion.insert(
          id: 'r_parent',
          taskId: 't_parent',
          recurrenceType: 'daily',
          recurrenceConfiguration: '{"interval":1}',
          startDate: '2026-11-27',
          createdAt: nowMs,
          updatedAt: nowMs,
        ),
      );

      // Attempting to mark a recurring parent task as 'completed' must fail DB CHECK.
      await expectLater(
        () => db.taskDao.updateTaskById(
          't_parent',
          TasksCompanion(
            recurrenceRuleId: const Value('r_parent'),
            status: const Value('completed'),
            completedAt: Value(nowMs),
          ),
        ),
        throwsA(isA<SqliteException>()),
      );
    });

    test('enforces UNIQUE(task_id, scheduled_date) on task_occurrences and single active focus session', () async {
      final nowMs = fixedNow.toUtc().millisecondsSinceEpoch;
      await db.taskDao.insertTask(
        TasksCompanion.insert(
          id: 't1',
          title: 'Focus Task',
          priority: 'high',
          status: 'todo',
          createdAt: nowMs,
          updatedAt: nowMs,
        ),
      );

      await db.into(db.taskOccurrences).insert(
            TaskOccurrencesCompanion.insert(
              id: 'occ1',
              taskId: 't1',
              scheduledDate: '2026-11-27',
              status: 'pending',
              createdAt: nowMs,
              updatedAt: nowMs,
            ),
          );

      await expectLater(
        () => db.into(db.taskOccurrences).insert(
              TaskOccurrencesCompanion.insert(
                id: 'occ2',
                taskId: 't1',
                scheduledDate: '2026-11-27',
                status: 'pending',
                createdAt: nowMs,
                updatedAt: nowMs,
              ),
            ),
        throwsA(isA<SqliteException>()),
      );

      await db.focusDao.insertSession(
        FocusSessionsCompanion.insert(
          id: 'fs1',
          sessionMode: 'stopwatch',
          startedAt: nowMs,
          status: 'running',
          localDateStarted: '2026-11-27',
          updatedAt: nowMs,
        ),
      );

      // Second simultaneous active (running/paused) session must be rejected.
      await expectLater(
        () => db.focusDao.insertSession(
              FocusSessionsCompanion.insert(
                id: 'fs2',
                sessionMode: 'pomodoro_25_5',
                startedAt: nowMs + 1000,
                status: 'paused',
                localDateStarted: '2026-11-27',
                updatedAt: nowMs + 1000,
              ),
            ),
        throwsA(isA<SqliteException>()),
      );

      // Completed sessions are allowed alongside an active one.
      await db.focusDao.insertSession(
        FocusSessionsCompanion.insert(
          id: 'fs3',
          sessionMode: 'stopwatch',
          startedAt: nowMs - 60000,
          endedAt: Value(nowMs - 30000),
          focusedDurationSeconds: const Value(30),
          status: 'completed',
          localDateStarted: '2026-11-27',
          updatedAt: nowMs - 30000,
        ),
      );
    });
  });

  group('TaskRepository CRUD, recurrence, overdue, and historical integrity', () {
    late AppDatabase db;
    late TaskRepository taskRepo;
    late ActivityRepository activityRepo;
    late DateTime clock;

    setUp(() {
      clock = DateTime(2026, 11, 27, 9, 30);
      db = openMemoryDb();
      taskRepo = TaskRepository(
        db: db,
        nowProvider: () => clock,
        rollingHorizonDays: 14,
      );
      activityRepo = ActivityRepository(db: db);
    });

    tearDown(() async {
      await db.close();
    });

    test('one-off task CRUD, priority changes, rescheduling, overdue buckets, and filtering', () async {
      final overdueId = await taskRepo.createOneOffTask(
        title: 'File tax receipt',
        dueDate: '2026-11-25',
        dueTimeMinutes: 10 * 60,
        priority: TaskPriority.high,
        categoryId: 'cat_work',
        reminderOffsetMinutes: 30,
      );
      final todayId = await taskRepo.createOneOffTask(
        title: 'Read paper',
        dueDate: '2026-11-27',
        priority: TaskPriority.medium,
        categoryId: 'cat_study',
      );
      final tomorrowId = await taskRepo.createOneOffTask(
        title: 'Grocery run',
        dueDate: '2026-11-28',
        priority: TaskPriority.low,
        categoryId: 'cat_personal',
      );
      final futureId = await taskRepo.createOneOffTask(
        title: 'Annual checkup',
        dueDate: '2027-06-15',
        priority: TaskPriority.medium,
        categoryId: 'cat_health',
      );

      final all = await taskRepo.getAllTaskItems();
      expect(all, hasLength(4));

      final overdueItem = all.firstWhere((t) => t.taskId == overdueId);
      expect(overdueItem.isOverdueOn('2026-11-27'), isTrue);
      expect(overdueItem.bucketOn('2026-11-27'), TaskBucket.pending);

      expect(
        all.firstWhere((t) => t.taskId == todayId).bucketOn('2026-11-27'),
        TaskBucket.today,
      );
      expect(
        all.firstWhere((t) => t.taskId == tomorrowId).bucketOn('2026-11-27'),
        TaskBucket.tomorrow,
      );
      expect(
        all.firstWhere((t) => t.taskId == futureId).bucketOn('2026-11-27'),
        TaskBucket.upcoming,
      );

      // Priority change & reschedule
      await taskRepo.changePriority(todayId, TaskPriority.high);
      await taskRepo.rescheduleOneOffTask(
        overdueId,
        newDueDate: '2026-11-27',
        newDueTimeMinutes: 14 * 60,
      );

      final filtered = await taskRepo.queryTasks(
        const TaskFilter(
          priority: TaskPriority.high,
          searchQuery: 'paper',
        ),
      );
      expect(filtered.map((e) => e.taskId), [todayId]);

      final pendingAfterReschedule = await taskRepo.queryTasks(
        const TaskFilter(bucket: TaskBucket.pending),
      );
      expect(pendingAfterReschedule, isEmpty);

      // Complete one-off task writes ActivityRecord
      await taskRepo.completeOneOffTask(todayId);
      final completed = await taskRepo.queryTasks(
        const TaskFilter(bucket: TaskBucket.completed),
      );
      expect(completed.map((e) => e.taskId), [todayId]);

      final activities = await activityRepo.getAllActivityRecords();
      expect(activities, hasLength(1));
      expect(activities.first.type, ActivityType.taskCompleted);
      expect(activities.first.relatedRecordId, todayId);
    });

    test('recurring occurrences isolate completion/skip states and expand lazily without duplicates', () async {
      final taskId = await taskRepo.createRecurringTask(
        title: 'Morning mobility',
        dueTimeMinutes: 7 * 60,
        priority: TaskPriority.medium,
        categoryId: 'cat_fitness',
        recurrenceRule: RecurrenceRuleSpec(
          type: RecurrenceType.daily,
          startDate: '2026-11-27',
        ),
      );

      // 0 pre-materialized rows in task_occurrences; virtual projection covers 14-day horizon (15 items).
      expect(await taskRepo.getOccurrenceHistory(taskId), isEmpty);
      var projected = (await taskRepo.getAllTaskItems())
          .where((t) => t.taskId == taskId)
          .toList();
      expect(projected, hasLength(15));

      // Cannot complete parent recurring task directly
      await expectLater(
        () => taskRepo.completeOneOffTask(taskId),
        throwsStateError,
      );

      final todayItem = projected.firstWhere((o) => o.dueDate == '2026-11-27');
      final tomorrowItem = projected.firstWhere((o) => o.dueDate == '2026-11-28');

      // Completing today does NOT complete tomorrow or future occurrences
      await taskRepo.completeOccurrence(todayItem.occurrenceId!);
      await taskRepo.skipOccurrence(tomorrowItem.occurrenceId!);

      final history = await taskRepo.getOccurrenceHistory(taskId);
      expect(history, hasLength(2));
      expect(
        history.firstWhere((o) => o.scheduledDate == '2026-11-27').status,
        'completed',
      );
      expect(
        history.firstWhere((o) => o.scheduledDate == '2026-11-28').status,
        'skipped',
      );

      projected = (await taskRepo.getAllTaskItems())
          .where((t) => t.taskId == taskId)
          .toList();
      expect(
        projected.firstWhere((o) => o.dueDate == '2026-11-29').isOpen,
        isTrue,
      );

      // In-memory Calendar projection into 2028-02 creates 29 items without persisting DB rows
      final leapProjected = (await taskRepo.getAllTaskItems(
        rangeStartDate: '2028-02-01',
        rangeEndDate: '2028-02-29',
      ))
          .where((t) => t.taskId == taskId && t.dueDate!.startsWith('2028-02'))
          .toList();
      expect(leapProjected, hasLength(29));
      expect(
        leapProjected.where((o) => o.dueDate == '2028-02-29'),
        hasLength(1),
      );
      expect(await taskRepo.getOccurrenceHistory(taskId), hasLength(2));
    });

    test('rescheduling a materialized occurrence persists without duplicates and detects conflicts', () async {
      final taskId = await taskRepo.createRecurringTask(
        title: 'Weekly review',
        recurrenceRule: RecurrenceRuleSpec(
          type: RecurrenceType.weekly,
          startDate: '2026-11-27',
          weekdays: {DateTime.friday},
        ),
      );

      final projected = await taskRepo.getAllTaskItems();
      final dec4 = projected.firstWhere(
        (o) => o.taskId == taskId && o.dueDate == '2026-12-04',
      );
      final dec11 = projected.firstWhere(
        (o) => o.taskId == taskId && o.dueDate == '2026-12-11',
      );

      // Move Dec 4 -> Dec 5 and materialize Dec 11
      await taskRepo.rescheduleOccurrence(dec4.occurrenceId!, newDate: '2026-12-05');
      await taskRepo.reopenOccurrence(dec11.occurrenceId!);

      final history = await taskRepo.getOccurrenceHistory(taskId);
      expect(history.where((o) => o.scheduledDate == '2026-12-04'), isEmpty);
      expect(history.where((o) => o.scheduledDate == '2026-12-05'), hasLength(1));

      final movedOcc = history.firstWhere((o) => o.scheduledDate == '2026-12-05');
      // Moving Dec 5 onto Dec 11 (already occupied) throws OccurrenceConflictException
      await expectLater(
        () => taskRepo.rescheduleOccurrence(movedOcc.id, newDate: '2026-12-11'),
        throwsA(isA<OccurrenceConflictException>()),
      );
    });

    test('editing rule, stopping recurrence, and deleting task preserve historical completions & activity records', () async {
      var localClock = DateTime(2026, 11, 25, 10, 0);
      final localRepo = TaskRepository(db: db, nowProvider: () => localClock);

      final taskId = await localRepo.createRecurringTask(
        title: 'Practice Piano',
        dueTimeMinutes: 18 * 60,
        recurrenceRule: RecurrenceRuleSpec(
          type: RecurrenceType.daily,
          startDate: '2026-11-25',
        ),
      );

      final projected = await localRepo.getAllTaskItems();
      final nov25 = projected.firstWhere(
        (o) => o.taskId == taskId && o.dueDate == '2026-11-25',
      );
      final nov26 = projected.firstWhere(
        (o) => o.taskId == taskId && o.dueDate == '2026-11-26',
      );

      await localRepo.completeOccurrence(nov25.occurrenceId!);
      await localRepo.skipOccurrence(nov26.occurrenceId!);

      // Advance clock to 2026-11-27, then edit title & default time -> propagates only to future pending occurrences
      localClock = DateTime(2026, 11, 27, 10, 0);
      await localRepo.updateTask(
        taskId: taskId,
        title: 'Practice Classical Piano',
        dueTimeMinutes: 19 * 60,
      );
      await localRepo.updateRecurrenceRule(
        taskId,
        RecurrenceRuleSpec(
          type: RecurrenceType.weekdays,
          startDate: '2026-11-27',
          weekdays: {DateTime.monday, DateTime.wednesday, DateTime.friday},
        ),
      );

      var occs = await localRepo.getOccurrenceHistory(taskId);
      final keptNov25 = occs.firstWhere((o) => o.scheduledDate == '2026-11-25');
      final keptNov26 = occs.firstWhere((o) => o.scheduledDate == '2026-11-26');
      expect(keptNov25.status, 'completed');
      expect(keptNov25.scheduledTime, 18 * 60);
      expect(keptNov26.status, 'skipped');
      expect(keptNov26.scheduledTime, 18 * 60);
      // Nov 27 is Friday -> projected with updated time; Nov 28 Saturday -> not matched
      final updatedProjected = await localRepo.getAllTaskItems();
      final updatedNov27 = updatedProjected.firstWhere(
        (o) => o.taskId == taskId && o.dueDate == '2026-11-27',
      );
      expect(updatedNov27.dueTimeMinutes, 19 * 60);
      expect(
        updatedProjected.any(
          (o) => o.taskId == taskId && o.dueDate == '2026-11-28',
        ),
        isFalse,
      );

      // Stop future recurrence keeps Nov 25 & Nov 26, removes >= Nov 27 pending
      await localRepo.stopFutureRecurrence(taskId);
      occs = await localRepo.getOccurrenceHistory(taskId);
      expect(occs.map((o) => o.scheduledDate), ['2026-11-25', '2026-11-26']);

      // Deleting task cleans up its occurrences & task completion activity records,
      // while deleting task linked to FocusSessions still preserves FocusSessions below.
      await localRepo.deleteTask(taskId);
      expect(await taskRepo.getAllTaskItems(), isEmpty);
      expect(await taskRepo.getOccurrenceHistory(taskId), isEmpty);
      final activities = await activityRepo.getAllActivityRecords();
      expect(activities, isEmpty);

      // Deleting unworked task hard-deletes cleanly
      final unworkedId = await taskRepo.createOneOffTask(
        title: 'Temporary scratch note',
        dueDate: DateTimeUtils.addCalendarDays('2026-11-27', 1),
      );
      await taskRepo.deleteTask(unworkedId);
      expect(await db.taskDao.getTaskById(unworkedId), isNull);

      // Deleting task linked to a historical FocusSession soft-deletes & preserves session
      final focusedTaskId = await taskRepo.createOneOffTask(
        title: 'Deep architecture review',
        dueDate: '2026-11-27',
      );
      final sessionNowMs = clock.toUtc().millisecondsSinceEpoch;
      await db.focusDao.insertSession(
        FocusSessionsCompanion.insert(
          id: 'fs_preserve',
          taskId: Value(focusedTaskId),
          taskTitleSnapshot: const Value('Deep architecture review'),
          sessionMode: 'pomodoro_25_5',
          startedAt: sessionNowMs - 1500000,
          endedAt: Value(sessionNowMs),
          focusedDurationSeconds: const Value(1500),
          status: 'completed',
          localDateStarted: '2026-11-27',
          updatedAt: sessionNowMs,
        ),
      );
      await taskRepo.deleteTask(focusedTaskId);
      expect(await taskRepo.getAllTaskItems(), isEmpty);
      final preservedSession = await db.focusDao.getSessionById('fs_preserve');
      expect(preservedSession, isNotNull);
      expect(preservedSession!.taskTitleSnapshot, 'Deep architecture review');
    });

    test('reactive streams emit Today, Tomorrow, Pending, and Completed updates from SQLite', () async {
      final todaySnapshots = <List<TaskItem>>[];
      final completedSnapshots = <List<TaskItem>>[];
      final todaySub = taskRepo.watchTodayTasks().listen(todaySnapshots.add);
      final completedSub =
          taskRepo.watchCompletedTasks().listen(completedSnapshots.add);
      addTearDown(() async {
        await todaySub.cancel();
        await completedSub.cancel();
      });

      await pumpEventQueue();
      expect(todaySnapshots.last, isEmpty);

      final overdueOneOffId = await taskRepo.createOneOffTask(
        title: 'Overdue One-Off',
        dueDate: '2026-11-26',
      );
      final recurringId = await taskRepo.createRecurringTask(
        title: 'Stretch',
        recurrenceRule: RecurrenceRuleSpec(
          type: RecurrenceType.daily,
          startDate: '2026-11-26',
        ),
      );
      await pumpEventQueue();

      final todayItems = await taskRepo.watchTodayTasks().first;
      final pendingItems = await taskRepo.watchPendingOverdueTasks().first;
      expect(todayItems.map((e) => e.taskId), [recurringId]);
      expect(todaySnapshots.last.map((e) => e.taskId), [recurringId]);
      expect(pendingItems.map((e) => e.taskId), [overdueOneOffId]);
      expect(pendingItems.map((e) => e.dueDate), ['2026-11-26']);

      await taskRepo.completeOccurrence(todayItems.first.occurrenceId!);
      await pumpEventQueue();

      expect(completedSnapshots.last, hasLength(1));
      expect(completedSnapshots.last.first.dueDate, '2026-11-27');
      expect(todaySnapshots.last, isEmpty);
    });
  });

  group('SQLite persistence across simulated application restart', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('flow_mode_db_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('tasks, custom categories, occurrences, and activity records survive DB close and reopen', () async {
      final dbFile = File(p.join(tempDir.path, 'flow_mode_restart.sqlite'));
      final fixedTime = DateTime(2026, 11, 27, 16, 0);

      // Session 1: create data and close database
      final db1 = AppDatabase.forTesting(NativeDatabase(dbFile));
      final catRepo1 = CategoryRepository(db: db1, nowProvider: () => fixedTime);
      final taskRepo1 = TaskRepository(
        db: db1,
        nowProvider: () => fixedTime,
        rollingHorizonDays: 7,
      );

      final customCat = await catRepo1.createCategory(
        name: 'Writing',
        colour: 0xFFAA4433,
      );
      final oneOffId = await taskRepo1.createOneOffTask(
        title: 'Draft architecture spec',
        dueDate: '2026-11-28',
        dueTimeMinutes: 9 * 60 + 30,
        priority: TaskPriority.high,
        categoryId: customCat.id,
      );
      final recurringId = await taskRepo1.createRecurringTask(
        title: 'Evening journal',
        recurrenceRule: RecurrenceRuleSpec(
          type: RecurrenceType.daily,
          startDate: '2026-11-27',
        ),
      );
      final recurringItem = (await taskRepo1.getAllTaskItems())
          .firstWhere((t) => t.taskId == recurringId);
      await taskRepo1.completeOccurrence(recurringItem.occurrenceId!);
      await db1.close();

      // Session 2: reopen database file as a cold app restart
      final db2 = AppDatabase.forTesting(NativeDatabase(dbFile));
      final catRepo2 = CategoryRepository(db: db2, nowProvider: () => fixedTime);
      final taskRepo2 = TaskRepository(db: db2, nowProvider: () => fixedTime);
      final activityRepo2 = ActivityRepository(db: db2);

      final categories2 = await catRepo2.getCategories();
      // 6 defaults + 1 custom (no duplicate seeding)
      expect(categories2, hasLength(7));
      expect(categories2.any((c) => c.id == customCat.id && c.name == 'Writing'), isTrue);

      final items2 = await taskRepo2.getAllTaskItems();
      final restoredOneOff = items2.firstWhere((i) => i.taskId == oneOffId);
      expect(restoredOneOff.title, 'Draft architecture spec');
      expect(restoredOneOff.dueDate, '2026-11-28');
      expect(restoredOneOff.dueTimeMinutes, 570);
      expect(restoredOneOff.priority, TaskPriority.high);
      expect(restoredOneOff.category?.name, 'Writing');

      final restoredCompleted = await taskRepo2.queryTasks(
        const TaskFilter(bucket: TaskBucket.completed),
      );
      expect(restoredCompleted.map((e) => e.taskId), [recurringId]);

      final activities2 = await activityRepo2.getAllActivityRecords();
      expect(activities2, hasLength(1));
      expect(activities2.first.type, ActivityType.occurrenceCompleted);

      await db2.close();
    });
  });
}
