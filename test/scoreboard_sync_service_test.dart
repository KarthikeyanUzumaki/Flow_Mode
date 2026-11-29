import 'dart:async';

import 'package:drift/native.dart';
import 'package:flow_mode/core/database/app_database.dart';
import 'package:flow_mode/core/services/google_auth_service.dart';
import 'package:flow_mode/core/services/scoreboard_sync_service.dart';
import 'package:flow_mode/core/utils/date_time_utils.dart';
import 'package:flow_mode/features/scoreboard/domain/scoreboard_models.dart';
import 'package:flow_mode/features/tasks/data/task_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Shared in-memory backend simulating Firestore `squads/{squadCode}` and
/// real-time `squads/{squadCode}/members/{uid}` streams.
class _InMemoryRealtimeBackend implements ScoreboardRemoteStore {
  final Map<String, SquadInfo> squads = <String, SquadInfo>{};
  final Map<String, Map<String, ScoreboardEntry>> squadMembers =
      <String, Map<String, ScoreboardEntry>>{};
  final Map<String, StreamController<List<ScoreboardEntry>>> _squadControllers =
      <String, StreamController<List<ScoreboardEntry>>>{};

  bool failRemoteWrites = false;

  void _emitSquad(String code) {
    final controller = _squadControllers[code];
    if (controller == null || controller.isClosed) return;
    final list = (squadMembers[code]?.values.toList() ?? <ScoreboardEntry>[])
      ..sort((a, b) {
        final focusCmp = b.focusMinutes.compareTo(a.focusMinutes);
        if (focusCmp != 0) return focusCmp;
        return b.tasksCompleted.compareTo(a.tasksCompleted);
      });
    controller.add(list);
  }

  @override
  Future<SquadInfo?> fetchSquadByCode(String code) async {
    return squads[code];
  }

  @override
  Future<bool> createOrVerifySquad(SquadInfo squad) async {
    if (failRemoteWrites) {
      throw Exception('permission-denied');
    }
    if (squads.containsKey(squad.code)) return false;
    squads[squad.code] = squad;
    return true;
  }

  @override
  Future<int> getSquadMemberCount(String squadCode) async {
    return squadMembers[squadCode]?.length ?? 0;
  }

  @override
  Future<void> upsertSquadMember(
    String squadCode,
    ScoreboardEntry entry, {
    int? updatedMemberCount,
  }) async {
    if (failRemoteWrites) {
      throw Exception('permission-denied');
    }
    squadMembers.putIfAbsent(squadCode, () => <String, ScoreboardEntry>{})[
        entry.uid] = entry;
    _emitSquad(squadCode);
  }

  @override
  Future<void> removeSquadMember(
    String squadCode,
    String uid, {
    bool recordKick = false,
    String? targetEmail,
  }) async {
    squadMembers[squadCode]?.remove(uid);
    _emitSquad(squadCode);
  }

  @override
  Future<void> clearMemberKicked(
    String squadCode,
    List<String> identifiers,
  ) async {}

  @override
  Stream<List<ScoreboardEntry>> watchSquadMembers(String squadCode) async* {
    final controller = _squadControllers.putIfAbsent(
      squadCode,
      () => StreamController<List<ScoreboardEntry>>.broadcast(),
    );
    final initial =
        (squadMembers[squadCode]?.values.toList() ?? <ScoreboardEntry>[])
          ..sort((a, b) {
            final focusCmp = b.focusMinutes.compareTo(a.focusMinutes);
            if (focusCmp != 0) return focusCmp;
            return b.tasksCompleted.compareTo(a.tasksCompleted);
          });
    yield initial;
    yield* controller.stream;
  }

  Future<void> dispose() async {
    for (final c in _squadControllers.values) {
      await c.close();
    }
  }
}

void main() {
  test(
    'User A and User B joining the same 7-char squad code and completing 1 task each both appear in real-time leaderboard stream',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final fixedNow = DateTime(2026, 11, 28, 12, 0);
      final todayKey = DateTimeUtils.toLocalDateKey(fixedNow);

      final backend = _InMemoryRealtimeBackend();
      addTearDown(backend.dispose);

      const userA = GoogleUserSummary(
        id: 'uid_user_a',
        email: 'alice@flow.app',
        displayName: 'User A',
      );
      const userB = GoogleUserSummary(
        id: 'uid_user_b',
        email: 'bob@flow.app',
        displayName: 'User B',
      );

      final dbA = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(dbA.close);
      final dbB = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(dbB.close);

      final serviceA = ScoreboardSyncService(
        db: dbA,
        remoteStore: backend,
        currentUserReader: () => userA,
        nowProvider: () => fixedNow,
      );
      addTearDown(serviceA.dispose);

      final serviceB = ScoreboardSyncService(
        db: dbB,
        remoteStore: backend,
        currentUserReader: () => userB,
        nowProvider: () => fixedNow,
      );
      addTearDown(serviceB.dispose);

      // User A creates a squad (7-char code) and User B joins using lowercase + whitespace.
      final createdSquad = await serviceA.createSquad('Study Sprint');
      expect(createdSquad.code.length, 7);

      final joinedSquadB =
          await serviceB.joinSquadByCode(' ${createdSquad.code.toLowerCase()} ');
      expect(joinedSquadB.code, createdSquad.code);
      expect(joinedSquadB.name, 'Study Sprint');

      // Start watching real-time squad dashboard on User A's device before tasks complete.
      final emitted = <ScoreboardDashboardData>[];
      final sub = serviceA
          .watchDashboard(category: ScoreboardCategory.tasksCompleted)
          .listen(emitted.add);
      addTearDown(sub.cancel);

      // User A completes 1 task and syncs stats.
      final repoA = TaskRepository(db: dbA, nowProvider: () => fixedNow);
      final taskA = await repoA.createOneOffTask(
        title: 'User A task',
        dueDate: todayKey,
      );
      await repoA.completeOneOffTask(taskA);
      await serviceA.syncStatsToAllJoinedSquads();

      // User B completes 1 task and syncs stats.
      final repoB = TaskRepository(db: dbB, nowProvider: () => fixedNow);
      final taskB = await repoB.createOneOffTask(
        title: 'User B task',
        dueDate: todayKey,
      );
      await repoB.completeOneOffTask(taskB);
      await serviceB.syncStatsToAllJoinedSquads();

      // Pump microtasks/streams so real-time updates settle.
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(emitted, isNotEmpty);
      final latest = emitted.last;
      expect(latest.rankedEntries.length, 2);

      final entryA =
          latest.rankedEntries.firstWhere((e) => e.uid == 'uid_user_a');
      final entryB =
          latest.rankedEntries.firstWhere((e) => e.uid == 'uid_user_b');

      expect(entryA.displayName, 'User A');
      expect(entryA.isCurrentUser, isTrue);
      expect(entryA.tasksCompleted, 1);

      expect(entryB.displayName, 'User B');
      expect(entryB.isCurrentUser, isFalse);
      expect(entryB.tasksCompleted, 1);
      expect(latest.syncError, isNull);
    },
  );

  test(
    'syncStatsToAllJoinedSquads surfaces non-blocking permission error without crashing offline flow',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final fixedNow = DateTime(2026, 11, 28, 12, 0);
      final backend = _InMemoryRealtimeBackend()
        ..squads['A7K9M2X'] = const SquadInfo(
          code: 'A7K9M2X',
          name: 'Existing Crew',
        )
        ..failRemoteWrites = true;
      addTearDown(backend.dispose);

      const userA = GoogleUserSummary(
        id: 'uid_user_a',
        email: 'alice@flow.app',
        displayName: 'User A',
      );
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      final service = ScoreboardSyncService(
        db: db,
        remoteStore: backend,
        currentUserReader: () => userA,
        nowProvider: () => fixedNow,
      );
      addTearDown(service.dispose);

      final squad = await service.joinSquadByCode('A7K9M2X');
      expect(squad.code, 'A7K9M2X');
      expect(service.lastSyncError, 'Permission denied by Firestore rules');
    },
  );

  test(
    'syncStatsToAllJoinedSquads surfaces "Firebase Auth not signed in" when FirebaseAuth session is absent',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final fixedNow = DateTime(2026, 11, 28, 12, 0);
      final backend = _InMemoryRealtimeBackend()
        ..squads['A7K9M2X'] = const SquadInfo(
          code: 'A7K9M2X',
          name: 'Existing Crew',
        );
      addTearDown(backend.dispose);

      const userA = GoogleUserSummary(
        id: 'uid_user_a',
        email: 'alice@flow.app',
        displayName: 'User A',
      );
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      final service = ScoreboardSyncService(
        db: db,
        remoteStore: backend,
        currentUserReader: () => userA,
        nowProvider: () => fixedNow,
      );
      addTearDown(service.dispose);

      await service.createSquad('Local Crew');

      // Simulate missing Firebase Auth error during sync.
      final authFailBackend = _MissingAuthRealtimeBackend()
        ..squads.addAll(backend.squads);
      addTearDown(authFailBackend.dispose);
      final serviceAuthMissing = ScoreboardSyncService(
        db: db,
        remoteStore: authFailBackend,
        currentUserReader: () => userA,
        nowProvider: () => fixedNow,
      );
      addTearDown(serviceAuthMissing.dispose);

      await serviceAuthMissing.syncStatsToAllJoinedSquads();
      expect(
        serviceAuthMissing.lastSyncError,
        'Firebase Auth not signed in',
      );
    },
  );
}

class _MissingAuthRealtimeBackend extends _InMemoryRealtimeBackend {
  @override
  Future<void> upsertSquadMember(
    String squadCode,
    ScoreboardEntry entry, {
    int? updatedMemberCount,
  }) async {
    throw StateError('Firebase Auth not signed in');
  }
}
