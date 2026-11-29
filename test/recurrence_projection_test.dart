import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flow_mode/app/constants/app_constants.dart';
import 'package:flow_mode/core/database/app_database.dart';
import 'package:flow_mode/core/database/database_providers.dart';
import 'package:flow_mode/core/models/recurrence_models.dart';
import 'package:flow_mode/core/services/recurrence_engine.dart';
import 'package:flow_mode/core/utils/clock_provider.dart';
import 'package:flow_mode/core/utils/date_time_utils.dart';
import 'package:flow_mode/features/tasks/data/task_repository.dart';
import 'package:flow_mode/features/tasks/domain/task_models.dart';
import 'package:flow_mode/features/tasks/presentation/tasks_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // 2026-11-30 is a Monday.
  final mondayNow = DateTime(2026, 11, 30, 9, 0);
  const mondayKey = '2026-11-30';

  AppDatabase openMemoryDb() => AppDatabase.forTesting(NativeDatabase.memory());

  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('RecurrenceRuleSpec & RecurrenceEngine exact date matching', () {
    const engine = RecurrenceEngine();

    test('weekly rule matches only startDate weekday (never Tue-Sun)', () {
      final rule = RecurrenceRuleSpec(
        type: RecurrenceType.weekly,
        startDate: mondayKey,
      );

      expect(rule.matchesDate(DateTime(2026, 11, 29)), isFalse); // prior Sun
      expect(rule.matchesDate(DateTime(2026, 11, 30)), isTrue); // Mon
      expect(rule.matchesDate(DateTime(2026, 12, 1)), isFalse); // Tue
      expect(rule.matchesDate(DateTime(2026, 12, 2)), isFalse); // Wed
      expect(rule.matchesDate(DateTime(2026, 12, 3)), isFalse); // Thu
      expect(rule.matchesDate(DateTime(2026, 12, 4)), isFalse); // Fri
      expect(rule.matchesDate(DateTime(2026, 12, 5)), isFalse); // Sat
      expect(rule.matchesDate(DateTime(2026, 12, 6)), isFalse); // Sun
      expect(rule.matchesDate(DateTime(2026, 12, 7)), isTrue); // next Mon
      expect(
        engine.matchesDate(rule: rule, date: DateTime(2026, 12, 7)),
        isTrue,
      );
      expect(
        engine.matchesDate(rule: rule, date: DateTime(2026, 12, 8)),
        isFalse,
      );
    });

    test('weekly (Mon, Tue) rule matches only Monday and Tuesday', () {
      final rule = RecurrenceRuleSpec(
        type: RecurrenceType.weekly,
        startDate: mondayKey,
        weekdays: const {DateTime.monday, DateTime.tuesday},
      );

      expect(rule.matchesDate(DateTime(2026, 11, 30)), isTrue); // Mon
      expect(rule.matchesDate(DateTime(2026, 12, 1)), isTrue); // Tue
      expect(rule.matchesDate(DateTime(2026, 12, 2)), isFalse); // Wed
      expect(rule.matchesDate(DateTime(2026, 12, 3)), isFalse); // Thu
      expect(rule.matchesDate(DateTime(2026, 12, 4)), isFalse); // Fri
      expect(rule.matchesDate(DateTime(2026, 12, 5)), isFalse); // Sat
      expect(rule.matchesDate(DateTime(2026, 12, 6)), isFalse); // Sun
      expect(rule.matchesDate(DateTime(2026, 12, 7)), isTrue); // Mon
      expect(rule.matchesDate(DateTime(2026, 12, 8)), isTrue); // Tue
    });
  });

  group('Zero pre-materialization & single-row list deduplication', () {
    late AppDatabase db;
    late TaskRepository repo;

    setUp(() {
      db = openMemoryDb();
      repo = TaskRepository(db: db, nowProvider: () => mondayNow);
    });

    tearDown(() async {
      await db.close();
    });

    test('weekly (Mon, Tue) writes 0 future rows to task_occurrences and shows at most 1 entry in All Open and Upcoming', () async {
      final taskId = await repo.createRecurringTask(
        title: 'Mon/Tue Sync',
        priority: TaskPriority.high,
        recurrenceRule: RecurrenceRuleSpec(
          type: RecurrenceType.weekly,
          startDate: mondayKey,
          weekdays: const {DateTime.monday, DateTime.tuesday},
        ),
      );

      // Strictly 1 master row in tasks, 0 pre-materialized rows in task_occurrences.
      final masterRows = await db.select(db.tasks).get();
      expect(masterRows.length, 1);
      expect(masterRows.single.id, taskId);
      expect(await db.select(db.taskOccurrences).get(), isEmpty);

      // In-memory projection still matches only Mon/Tue.
      final projected = await repo.getAllTaskItems();
      expect(projected.length, 5); // 11/30, 12/01, 12/07, 12/08, 12/14
      for (final item in projected) {
        expect(
          {DateTime.monday, DateTime.tuesday},
          contains(DateTimeUtils.isoWeekday(item.dueDate!)),
        );
      }

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          nowProvider.overrideWithValue(() => mondayNow),
        ],
      );
      addTearDown(container.dispose);

      container.listen(allTasksProvider, (_, _) {});
      container.listen(filteredTasksProvider, (_, _) {});
      await container.read(allTasksProvider.future);

      // All Open shows at most 1 entry (next matching date = today 2026-11-30).
      container.read(taskFilterProvider.notifier).setSection(
            TaskOrgSection.allOpen,
          );
      final allOpen = container.read(filteredTasksProvider).requireValue;
      expect(allOpen.length, 1);
      expect(allOpen.single.dueDate, mondayKey);

      // Upcoming shows at most 1 entry (next upcoming Mon/Tue = 2026-12-07).
      container.read(taskFilterProvider.notifier).setSection(
            TaskOrgSection.upcoming,
          );
      final upcoming = container.read(filteredTasksProvider).requireValue;
      expect(upcoming.length, 1);
      expect(upcoming.single.dueDate, '2026-12-07');
    });

    test('daily task produces at most 1 entry in Today, Tomorrow, All Open, and Upcoming, and persists only on completion', () async {
      final taskId = await repo.createRecurringTask(
        title: 'Daily Standup',
        priority: TaskPriority.medium,
        recurrenceRule: RecurrenceRuleSpec(
          type: RecurrenceType.daily,
          startDate: mondayKey,
        ),
      );

      // 0 rows in task_occurrences before user interacts.
      expect(await db.select(db.taskOccurrences).get(), isEmpty);

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          nowProvider.overrideWithValue(() => mondayNow),
        ],
      );
      addTearDown(container.dispose);

      container.listen(allTasksProvider, (_, _) {});
      container.listen(filteredTasksProvider, (_, _) {});
      await container.read(allTasksProvider.future);

      container.read(taskFilterProvider.notifier).setSection(
            TaskOrgSection.today,
          );
      final todayList = container.read(filteredTasksProvider).requireValue;
      expect(todayList.length, 1);
      expect(todayList.single.dueDate, mondayKey);

      container.read(taskFilterProvider.notifier).setSection(
            TaskOrgSection.tomorrow,
          );
      final tomorrowList = container.read(filteredTasksProvider).requireValue;
      expect(tomorrowList.length, 1);
      expect(tomorrowList.single.dueDate, '2026-12-01');

      container.read(taskFilterProvider.notifier).setSection(
            TaskOrgSection.allOpen,
          );
      final allOpen = container.read(filteredTasksProvider).requireValue;
      expect(allOpen.length, 1);
      expect(allOpen.single.dueDate, mondayKey);

      container.read(taskFilterProvider.notifier).setSection(
            TaskOrgSection.upcoming,
          );
      final upcoming = container.read(filteredTasksProvider).requireValue;
      expect(upcoming.length, 1);
      expect(upcoming.single.dueDate, '2026-12-02');

      // Completing today's virtual occurrence writes exactly 1 row to task_occurrences.
      await repo.completeOccurrence(todayList.single.occurrenceId!);
      final persisted = await (db.select(db.taskOccurrences)
            ..where((t) => t.taskId.equals(taskId)))
          .get();
      expect(persisted.length, 1);
      expect(persisted.single.scheduledDate, mondayKey);
      expect(persisted.single.status, OccurrenceStatus.completed.dbValue);
    });
  });
}
