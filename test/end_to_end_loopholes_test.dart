import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flow_mode/app/constants/app_constants.dart';
import 'package:flow_mode/core/database/app_database.dart';
import 'package:flow_mode/core/database/database_providers.dart';
import 'package:flow_mode/core/models/recurrence_models.dart';
import 'package:flow_mode/core/services/google_auth_service.dart';
import 'package:flow_mode/core/services/scoreboard_sync_service.dart';
import 'package:flow_mode/core/utils/clock_provider.dart';
import 'package:flow_mode/features/scoreboard/domain/scoreboard_models.dart';
import 'package:flow_mode/features/tasks/data/task_repository.dart';
import 'package:flow_mode/features/tasks/domain/task_models.dart';
import 'package:flow_mode/features/tasks/presentation/tasks_providers.dart';
import 'package:flow_mode/features/today/presentation/today_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FlakySquadStore implements ScoreboardRemoteStore {
  bool isOffline = false;
  final Map<String, SquadInfo> squads = <String, SquadInfo>{};
  final Map<String, Map<String, ScoreboardEntry>> members =
      <String, Map<String, ScoreboardEntry>>{};
  int upsertCount = 0;

  @override
  Future<SquadInfo?> fetchSquadByCode(String code) async {
    if (isOffline) throw StateError('Network unreachable');
    return squads[code];
  }

  @override
  Future<bool> createOrVerifySquad(SquadInfo squad) async {
    if (isOffline) throw StateError('Network unreachable');
    squads[squad.code] = squad;
    return true;
  }

  @override
  Future<void> upsertSquadMember(
    String squadCode,
    ScoreboardEntry entry, {
    int? updatedMemberCount,
  }) async {
    if (isOffline) throw StateError('Network unreachable');
    upsertCount++;
    members.putIfAbsent(squadCode, () => <String, ScoreboardEntry>{})[entry.uid] =
        entry;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  AppDatabase openMemoryDb() => AppDatabase.forTesting(NativeDatabase.memory());

  group('1. Midnight date rollover & reactive date providers', () {
    test('syncWithClock invalidates today/tomorrow keys and TodayDashboardState across midnight', () async {
      final db = openMemoryDb();
      addTearDown(db.close);

      var currentNow = DateTime(2026, 11, 29, 23, 59);
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          nowProvider.overrideWithValue(() => currentNow),
        ],
      );
      addTearDown(container.dispose);

      container.listen(allTasksProvider, (_, _) {});
      container.listen(todayDashboardProvider, (_, _) {});
      await container.read(allTasksProvider.future);

      expect(container.read(todayDateKeyProvider), '2026-11-29');
      expect(container.read(tomorrowDateKeyProvider), '2026-11-30');
      expect(
        container.read(todayDashboardProvider).requireValue.todayKey,
        '2026-11-29',
      );

      // Simulate clock crossing midnight.
      currentNow = DateTime(2026, 11, 30, 0, 1);
      container.read(currentDateKeyProvider.notifier).syncWithClock();

      expect(container.read(todayDateKeyProvider), '2026-11-30');
      expect(container.read(tomorrowDateKeyProvider), '2026-12-01');
      await container.read(allTasksProvider.future);
      expect(
        container.read(todayDashboardProvider).requireValue.todayKey,
        '2026-11-30',
      );
    });
  });

  group('2. Offline-to-online squad sync queue', () {
    test('queues dirtySquadSync on offline failure and flushes on reconnect', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final db = openMemoryDb();
      addTearDown(db.close);

      final fixedNow = DateTime(2026, 11, 30, 10, 0);
      final store = _FlakySquadStore();
      const user = GoogleUserSummary(
        id: 'google-u1',
        email: 'Alex@Example.com',
        displayName: 'Alex',
      );

      final service = ScoreboardSyncService(
        db: db,
        remoteStore: store,
        currentUserReader: () => user,
        remoteUidReader: () => 'anon-1',
        accountKey: 'acct_google_u1',
        nowProvider: () => fixedNow,
      );
      addTearDown(service.dispose);

      await service.createSquad('Focus Ninjas');
      expect(await service.hasDirtySquadSync(), isFalse);
      final initialUpserts = store.upsertCount;

      // Go offline and attempt sync -> dirtySquadSync becomes true.
      store.isOffline = true;
      await service.syncStatsToAllJoinedSquads();
      expect(await service.hasDirtySquadSync(), isTrue);
      expect(store.upsertCount, initialUpserts);

      // Reconnect and flush -> upserts queued stats and clears dirtySquadSync.
      store.isOffline = false;
      await service.flushPendingSquadSync();
      expect(await service.hasDirtySquadSync(), isFalse);
      expect(store.upsertCount, initialUpserts + 1);
    });
  });

  group('3. Recurrence edge cases (past startDate, uncheck, delete)', () {
    test('past startDate projects onto today + 14d without backfilling missed past days, and uncheck/delete stay consistent', () async {
      final db = openMemoryDb();
      addTearDown(db.close);

      final mondayNow = DateTime(2026, 11, 30, 9, 0);
      final repo = TaskRepository(db: db, nowProvider: () => mondayNow);

      // Start date 10 days in the past (2026-11-20).
      final taskId = await repo.createRecurringTask(
        title: 'Daily Reading',
        priority: TaskPriority.medium,
        recurrenceRule: RecurrenceRuleSpec(
          type: RecurrenceType.daily,
          startDate: '2026-11-20',
        ),
      );

      // 0 rows pre-materialized in task_occurrences.
      expect(await db.select(db.taskOccurrences).get(), isEmpty);

      final projected = (await repo.getAllTaskItems())
          .where((t) => t.taskId == taskId)
          .toList()
        ..sort((a, b) => a.dueDate!.compareTo(b.dueDate!));
      // Must start on today (2026-11-30), never backfilling 2026-11-20..2026-11-29!
      expect(projected.first.dueDate, '2026-11-30');
      expect(projected.length, 15); // today + 14 days

      // Complete today's virtual occurrence -> 1 persisted row + activity logged, then reopen -> rolled back.
      final todayItem = projected.first;
      await repo.completeOccurrence(todayItem.occurrenceId!);
      var activities = await db.select(db.activityRecords).get();
      expect(activities.length, 1);
      final persisted = (await repo.getOccurrenceHistory(taskId)).single;

      await repo.reopenOccurrence(persisted.id);
      activities = await db.select(db.activityRecords).get();
      expect(activities, isEmpty);
      final reopened = await db.taskDao.getOccurrenceById(persisted.id);
      expect(reopened!.status, OccurrenceStatus.pending.dbValue);
      expect(reopened.completedAt, isNull);

      // Deleting the master task clears occurrences and removes it from views.
      await repo.deleteTask(taskId);
      expect(await repo.getAllTaskItems(), isEmpty);
      expect(await db.select(db.taskOccurrences).get(), isEmpty);
    });
  });
}
