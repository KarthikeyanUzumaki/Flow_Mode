import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flow_mode/app/app.dart';
import 'package:flow_mode/app/theme/app_theme.dart';
import 'package:flow_mode/core/database/app_database.dart';
import 'package:flow_mode/core/database/database_providers.dart';
import 'package:flow_mode/core/services/google_auth_service.dart';
import 'package:flow_mode/core/services/notification_service.dart';
import 'package:flow_mode/core/services/scoreboard_sync_service.dart';
import 'package:flow_mode/core/utils/clock_provider.dart';
import 'package:flow_mode/core/utils/date_time_utils.dart';
import 'package:flow_mode/features/auth/presentation/google_sign_in_gate_screen.dart';
import 'package:flow_mode/features/leaderboard/leaderboard_screen.dart';
import 'package:flow_mode/features/scoreboard/domain/scoreboard_models.dart';
import 'package:flow_mode/features/settings/presentation/settings_screen.dart';
import 'package:flow_mode/features/tasks/data/task_repository.dart';
import 'package:flow_mode/features/today/presentation/today_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

class _InMemorySquadRemoteStore implements ScoreboardRemoteStore {
  final Map<String, SquadInfo> squads = <String, SquadInfo>{};
  final Map<String, Map<String, ScoreboardEntry>> membersBySquad =
      <String, Map<String, ScoreboardEntry>>{};
  final Map<String, StreamController<List<ScoreboardEntry>>> _controllers =
      <String, StreamController<List<ScoreboardEntry>>>{};

  void _emit(String code) {
    final controller = _controllers[code];
    if (controller == null || controller.isClosed) return;
    final list = (membersBySquad[code]?.values.toList() ?? <ScoreboardEntry>[])
      ..sort((a, b) {
        final focusCmp = b.focusMinutes.compareTo(a.focusMinutes);
        if (focusCmp != 0) return focusCmp;
        return b.tasksCompleted.compareTo(a.tasksCompleted);
      });
    controller.add(list);
  }

  @override
  Future<SquadInfo?> fetchSquadByCode(String code) async => squads[code];

  @override
  Future<bool> createOrVerifySquad(SquadInfo squad) async {
    if (squads.containsKey(squad.code)) return false;
    squads[squad.code] = squad;
    return true;
  }

  @override
  Future<int> getSquadMemberCount(String squadCode) async {
    return membersBySquad[squadCode]?.length ?? 0;
  }

  @override
  Future<void> upsertSquadMember(
    String squadCode,
    ScoreboardEntry entry, {
    int? updatedMemberCount,
  }) async {
    membersBySquad.putIfAbsent(
      squadCode,
      () => <String, ScoreboardEntry>{},
    )[entry.uid] = entry;
    if (updatedMemberCount != null && squads.containsKey(squadCode)) {
      squads[squadCode] =
          squads[squadCode]!.copyWith(memberCount: updatedMemberCount);
    }
    _emit(squadCode);
  }

  @override
  Future<void> removeSquadMember(
    String squadCode,
    String uid, {
    bool recordKick = false,
    String? targetEmail,
  }) async {
    final removed = membersBySquad[squadCode]?.remove(uid);
    final squad = squads[squadCode];
    if (recordKick && squad != null) {
      final updatedKicked = <String>{
        ...squad.kickedMemberIds,
        uid,
        if (targetEmail != null && targetEmail.trim().isNotEmpty)
          targetEmail.trim().toLowerCase(),
        if (removed?.email != null && removed!.email!.trim().isNotEmpty)
          removed.email!.trim().toLowerCase(),
      }.toList(growable: false);
      squads[squadCode] = squad.copyWith(kickedMemberIds: updatedKicked);
    }
    _emit(squadCode);
  }

  @override
  Future<void> clearMemberKicked(
    String squadCode,
    List<String> identifiers,
  ) async {
    final squad = squads[squadCode];
    if (squad == null) return;
    final removeSet = identifiers.map((e) => e.trim().toLowerCase()).toSet();
    final remaining = squad.kickedMemberIds
        .where((id) => !removeSet.contains(id.trim().toLowerCase()))
        .toList(growable: false);
    squads[squadCode] = squad.copyWith(kickedMemberIds: remaining);
  }

  @override
  Stream<List<ScoreboardEntry>> watchSquadMembers(String squadCode) async* {
    final controller = _controllers.putIfAbsent(
      squadCode,
      () => StreamController<List<ScoreboardEntry>>.broadcast(),
    );
    final initial =
        (membersBySquad[squadCode]?.values.toList() ?? <ScoreboardEntry>[])
          ..sort((a, b) {
            final focusCmp = b.focusMinutes.compareTo(a.focusMinutes);
            if (focusCmp != 0) return focusCmp;
            return b.tasksCompleted.compareTo(a.tasksCompleted);
          });
    yield initial;
    yield* controller.stream;
  }

  Future<void> dispose() async {
    for (final c in _controllers.values) {
      await c.close();
    }
  }
}

class _FakeGoogleAuthClient implements GoogleAuthClient {
  _FakeGoogleAuthClient(this.user);

  final GoogleUserSummary? user;

  @override
  bool get isConfigured => true;

  @override
  Stream<GoogleUserSummary?> get authStateChanges =>
      const Stream<GoogleUserSummary?>.empty();

  @override
  Future<void> initialize() async {}

  @override
  Future<GoogleUserSummary?> attemptLightweightAuthentication() async => user;

  @override
  Future<GoogleUserSummary> signIn({
    List<String> scopeHint = const <String>['email', 'profile'],
  }) async =>
      user!;

  @override
  Future<void> signOut() async {}

  @override
  Future<Map<String, String>?> getAuthHeaders(
    List<String> scopes, {
    bool interactive = false,
  }) async =>
      null;
}

void main() {
  group('Squad-Only Leaderboard & ScoreboardSyncService', () {
    test('creates a squad, rejects non-existent invite codes, and enforces max 20 members', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final fixedNow = DateTime(2026, 11, 29, 10, 0);
      final backend = _InMemorySquadRemoteStore();
      addTearDown(backend.dispose);

      const userA = GoogleUserSummary(
        id: 'uid_a',
        email: 'a@flow.app',
        displayName: 'User A',
      );
      final dbA = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(dbA.close);

      final serviceA = ScoreboardSyncService(
        db: dbA,
        remoteStore: backend,
        currentUserReader: () => userA,
        nowProvider: () => fixedNow,
      );
      addTearDown(serviceA.dispose);

      // Creating a squad stores it remotely with memberCount = 1 and creator member doc.
      final created = await serviceA.createSquad('STM32 Crew');
      expect(created.code.length, 7);
      expect(backend.squads[created.code]?.name, 'STM32 Crew');
      expect(backend.membersBySquad[created.code]?.containsKey('uid_a'), isTrue);

      // Joining a non-existent code throws SquadJoinException instead of creating phantom squad.
      await expectLater(
        () => serviceA.joinSquad('ZZZZ999'),
        throwsA(
          isA<SquadJoinException>().having(
            (e) => e.message,
            'message',
            'Squad not found. Check the 7-character code.',
          ),
        ),
      );
      expect(backend.squads.containsKey('ZZZZ999'), isFalse);

      // Max 20 members enforcement.
      backend.squads['FULL20X'] = const SquadInfo(
        code: 'FULL20X',
        name: 'Full Team',
        memberCount: 20,
      );
      backend.membersBySquad['FULL20X'] = <String, ScoreboardEntry>{
        for (var i = 0; i < 20; i++)
          'u_$i': ScoreboardEntry(
            uid: 'u_$i',
            displayName: 'Member $i',
            tasksCompleted: 1,
            focusMinutes: 10,
            currentStreakDays: 1,
            completionRatePercent: 50,
            overallScore: 100,
            updatedAtMs: 1,
          ),
      };
      await expectLater(
        () => serviceA.joinSquad('full20x'),
        throwsA(
          isA<SquadJoinException>().having(
            (e) => e.message,
            'message',
            contains('20'),
          ),
        ),
      );
    });

    test('two accounts appear side-by-side sorted by focusMinutes desc then tasksCompleted desc, and leave cleanly', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final fixedNow = DateTime(2026, 11, 29, 12, 0);
      final todayKey = DateTimeUtils.toLocalDateKey(fixedNow);
      final backend = _InMemorySquadRemoteStore();
      addTearDown(backend.dispose);

      const userA = GoogleUserSummary(
        id: 'uid_a',
        email: 'a@flow.app',
        displayName: 'User A',
      );
      const userB = GoogleUserSummary(
        id: 'uid_b',
        email: 'b@flow.app',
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

      final squad = await serviceA.createSquad('Robotics Lab');
      await serviceB.joinSquad(squad.code.toLowerCase());

      // User A: 60 focus minutes, 1 completed task.
      final repoA = TaskRepository(db: dbA, nowProvider: () => fixedNow);
      final tA = await repoA.createOneOffTask(title: 'Task A1', dueDate: todayKey);
      await repoA.completeOneOffTask(tA);
      final endMs = fixedNow.toUtc().millisecondsSinceEpoch;
      await dbA.focusDao.insertSession(
        FocusSessionsCompanion.insert(
          id: 'fs_a',
          sessionMode: 'pomodoro_25_5',
          phase: const Value('focus'),
          status: 'completed',
          startedAt: endMs - const Duration(minutes: 60).inMilliseconds,
          endedAt: Value(endMs),
          focusedDurationSeconds: const Value(60 * 60),
          localDateStarted: todayKey,
          updatedAt: endMs,
        ),
      );
      await serviceA.syncStatsToAllJoinedSquads();

      // User B: 60 focus minutes (tie), 2 completed tasks -> ranks #1 ahead of User A!
      final repoB = TaskRepository(db: dbB, nowProvider: () => fixedNow);
      final tB1 = await repoB.createOneOffTask(title: 'Task B1', dueDate: todayKey);
      final tB2 = await repoB.createOneOffTask(title: 'Task B2', dueDate: todayKey);
      await repoB.completeOneOffTask(tB1);
      await repoB.completeOneOffTask(tB2);
      await dbB.focusDao.insertSession(
        FocusSessionsCompanion.insert(
          id: 'fs_b',
          sessionMode: 'pomodoro_25_5',
          phase: const Value('focus'),
          status: 'completed',
          startedAt: endMs - const Duration(minutes: 60).inMilliseconds,
          endedAt: Value(endMs),
          focusedDurationSeconds: const Value(60 * 60),
          localDateStarted: todayKey,
          updatedAt: endMs,
        ),
      );
      await serviceB.syncStatsToAllJoinedSquads();

      final emitted = <ScoreboardDashboardData>[];
      final sub = serviceA.watchDashboard().listen(emitted.add);
      addTearDown(sub.cancel);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final latest = emitted.last;
      expect(latest.rankedEntries.map((e) => e.uid), ['uid_b', 'uid_a']);
      expect(latest.rankedEntries[0].tasksCompleted, 2);
      expect(latest.rankedEntries[0].focusMinutes, 60);
      expect(latest.rankedEntries[1].isCurrentUser, isTrue);

      // User B leaves the squad cleanly -> remote member deleted & local joined squads empty.
      final nextActive = await serviceB.leaveSquad(squad.code);
      expect(nextActive, isNull);
      expect(await serviceB.getJoinedSquads(), isEmpty);
      expect(backend.membersBySquad[squad.code]?.containsKey('uid_b'), isFalse);
    });

    testWidgets('LeaderboardScreen shows empty state, rejects bad code, creates squad, displays members sorted cleanly, and leaves squad', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final fixedNow = DateTime(2026, 11, 29, 12, 0);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final backend = _InMemorySquadRemoteStore()
        ..squads['TEAM99X'] = const SquadInfo(
          code: 'TEAM99X',
          name: 'Night Owls',
          createdByUserId: 'friend_1',
        )
        ..membersBySquad['TEAM99X'] = <String, ScoreboardEntry>{
          'friend_1': const ScoreboardEntry(
            uid: 'friend_1',
            displayName: 'Maya',
            tasksCompleted: 4,
            focusMinutes: 120,
            currentStreakDays: 3,
            completionRatePercent: 80,
            overallScore: 280,
            squadCodes: ['TEAM99X'],
            activeSquadCode: 'TEAM99X',
            updatedAtMs: 100,
          ),
        };
      addTearDown(backend.dispose);

      final fakeAuth = _FakeGoogleAuthClient(
        const GoogleUserSummary(
          id: 'me_1',
          email: 'karthik@flow.app',
          displayName: 'Karthik',
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWith((ref) {
              ref.onDispose(db.close);
              return db;
            }),
            nowProvider.overrideWithValue(() => fixedNow),
            googleAuthClientProvider.overrideWithValue(fakeAuth),
            scoreboardRemoteStoreProvider.overrideWithValue(backend),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const LeaderboardScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Empty state with Create Squad and Join Squad actions (zero Global tabs).
      expect(find.text('Squad Leaderboard'), findsOneWidget);
      expect(find.text('No Squad Joined Yet'), findsOneWidget);
      expect(find.text('Global'), findsNothing);
      expect(find.byKey(const ValueKey('empty_create_squad_button')), findsOneWidget);
      expect(find.byKey(const ValueKey('empty_join_squad_button')), findsOneWidget);

      // Attempting to join non-existent squad code displays inline error.
      await tester.tap(find.byKey(const ValueKey('empty_join_squad_button')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('join_squad_code_input')),
        'BAD0000',
      );
      await tester.tap(find.byKey(const ValueKey('confirm_join_squad_button')));
      await tester.pumpAndSettle();
      expect(
        find.text('Squad not found. Check the 7-character code.'),
        findsOneWidget,
      );

      // Enter valid code TEAM99X -> joins Night Owls cleanly.
      await tester.enterText(
        find.byKey(const ValueKey('join_squad_code_input')),
        'team99x',
      );
      await tester.tap(find.byKey(const ValueKey('confirm_join_squad_button')));
      await tester.pumpAndSettle();

      expect(find.text('Night Owls'), findsOneWidget);
      expect(find.text('TEAM99X'), findsOneWidget);
      expect(find.text('TOP PERFORMERS'), findsOneWidget);
      expect(find.text('2 / 20 members'), findsOneWidget);
      expect(find.text('Maya'), findsWidgets);
      expect(find.text('2h 0m'), findsWidgets);
      expect(find.text('4 tasks'), findsOneWidget);
      expect(find.text('Karthik'), findsWidgets);
      expect(find.text('You'), findsOneWidget);

      // Create a second squad via '+' button -> pill selector appears with both squads.
      await tester.tap(find.byKey(const ValueKey('add_another_squad_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('picker_create_squad_button')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('create_squad_name_field')),
        'Embed Crew',
      );
      await tester.tap(find.byKey(const ValueKey('confirm_create_squad_button')));
      await tester.pumpAndSettle();

      expect(find.text('Embed Crew'), findsWidgets);
      expect(find.byKey(const ValueKey('squad_pill_TEAM99X')), findsOneWidget);

      // Leave Embed Crew via header menu -> returns to Night Owls.
      await tester.tap(find.byKey(const ValueKey('squad_header_menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Leave Squad'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Leave Squad'));
      await tester.pumpAndSettle();

      expect(find.text('Night Owls'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
    });

    test('squad creator gets leaderUid, can kick a teammate, and non-leaders cannot kick', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final fixedNow = DateTime(2026, 11, 29, 12, 0);
      final backend = _InMemorySquadRemoteStore();
      addTearDown(backend.dispose);

      const leaderUser = GoogleUserSummary(
        id: 'uid_leader',
        email: 'leader@flow.app',
        displayName: 'Leader',
      );
      const memberUser = GoogleUserSummary(
        id: 'uid_member',
        email: 'member@flow.app',
        displayName: 'Member',
      );

      final dbLeader = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(dbLeader.close);
      final dbMember = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(dbMember.close);

      final leaderService = ScoreboardSyncService(
        db: dbLeader,
        remoteStore: backend,
        currentUserReader: () => leaderUser,
        nowProvider: () => fixedNow,
      );
      addTearDown(leaderService.dispose);

      final memberService = ScoreboardSyncService(
        db: dbMember,
        remoteStore: backend,
        currentUserReader: () => memberUser,
        nowProvider: () => fixedNow,
      );
      addTearDown(memberService.dispose);

      final squad = await leaderService.createSquad('Alpha Leaders');
      expect(squad.leaderUid, 'uid_leader');
      expect(backend.squads[squad.code]?.leaderUid, 'uid_leader');

      await memberService.joinSquad(squad.code);

      final leaderEvents = <ScoreboardDashboardData>[];
      final memberEvents = <ScoreboardDashboardData>[];
      final leaderSub = leaderService.watchDashboard().listen(leaderEvents.add);
      final memberSub = memberService.watchDashboard().listen(memberEvents.add);
      addTearDown(leaderSub.cancel);
      addTearDown(memberSub.cancel);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(leaderEvents.last.rankedEntries.length, 2);

      // Non-leader attempting to kick throws StateError.
      await expectLater(
        () => memberService.kickMember(
          squadCode: squad.code,
          targetMemberUid: 'uid_leader',
        ),
        throwsA(isA<StateError>()),
      );

      // Leader kicks member -> member removed from stream and auto-cleared locally.
      await leaderService.kickMember(
        squadCode: squad.code,
        targetMemberUid: 'uid_member',
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(
        leaderEvents.last.rankedEntries.map((e) => e.uid),
        ['uid_leader'],
      );
      expect(
        memberEvents.any((e) => e.kickedFromSquadName == 'Alpha Leaders'),
        isTrue,
      );
      expect(await memberService.getJoinedSquads(), isEmpty);
    });

    test('startup restores cached Google auth state silently without forcing re-login', () async {
      const cachedUser = GoogleUserSummary(
        id: 'cached_u1',
        email: 'cached@flow.app',
        displayName: 'Cached User',
      );
      SharedPreferences.setMockInitialValues(<String, Object>{
        kCachedGoogleUserPrefKey: jsonEncode(cachedUser.toJson()),
      });

      final container = ProviderContainer(
        overrides: [
          googleAuthClientProvider.overrideWithValue(_FakeGoogleAuthClient(null)),
        ],
      );
      addTearDown(container.dispose);

      container.read(googleAuthProvider);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final authState = container.read(googleAuthProvider);
      expect(authState.authStatus, AuthStatus.authenticated);
      expect(authState.isSignedIn, isTrue);
      expect(authState.currentUser?.id, 'cached_u1');
    });

    testWidgets('account switch / logout resets navigation from Settings back to Home/Today', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prevGate = GoogleSignInGateScreen.skipInTests;
      GoogleSignInGateScreen.skipInTests = true;
      addTearDown(() => GoogleSignInGateScreen.skipInTests = prevGate);

      const userA = GoogleUserSummary(
        id: 'switch_a',
        email: 'a@flow.app',
        displayName: 'Switch A',
      );
      final db = AppDatabase.forTesting(NativeDatabase.memory());

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWith((ref) {
              ref.onDispose(db.close);
              return db;
            }),
            googleAuthClientProvider.overrideWithValue(_FakeGoogleAuthClient(userA)),
            scoreboardRemoteStoreProvider.overrideWithValue(_InMemorySquadRemoteStore()),
            notificationPlatformClientProvider.overrideWithValue(_NoopNotifPlatform()),
          ],
          child: const FlowModeApp(),
        ),
      );
      await tester.pumpAndSettle();

      // Navigate into Settings -> Account -> Log Out -> resets back to TodayScreen.
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);

      await tester.tap(find.text('Account'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings_logout_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Log Out'));
      await tester.pumpAndSettle();

      expect(find.byType(TodayScreen), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
    });

    test('re-logging in with a new anonymous FirebaseAuth UID updates single deterministic member row and preserves leader role', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final fixedNow = DateTime(2026, 11, 29, 12, 0);
      final todayKey = DateTimeUtils.toLocalDateKey(fixedNow);
      final backend = _InMemorySquadRemoteStore();
      addTearDown(backend.dispose);

      const googleAccount = GoogleUserSummary(
        id: 'google_1092837465',
        email: 'karthik@flow.app',
        displayName: 'Karthik',
      );
      var ephemeralFirebaseUid = 'anon_firebase_uid_1';

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      final serviceSession1 = ScoreboardSyncService(
        db: db,
        remoteStore: backend,
        currentUserReader: () => googleAccount,
        remoteUidReader: () => ephemeralFirebaseUid,
        nowProvider: () => fixedNow,
      );
      addTearDown(serviceSession1.dispose);

      // Session 1: Create squad -> member doc keyed by deterministic Google ID with role 'leader'.
      final squad = await serviceSession1.createSquad('Stable Squad');
      expect(squad.leaderUid, 'google_1092837465');
      expect(
        backend.membersBySquad[squad.code]?.keys.toList(),
        ['google_1092837465'],
      );
      expect(
        backend.membersBySquad[squad.code]?['google_1092837465']?.role,
        'leader',
      );

      // Simulate sign-out + re-login generating a brand-new anonymous FirebaseAuth UID.
      await serviceSession1.clearCachedSquadStateAndCancelStreams();
      ephemeralFirebaseUid = 'anon_firebase_uid_2_brand_new';

      final repo = TaskRepository(db: db, nowProvider: () => fixedNow);
      final taskId = await repo.createOneOffTask(
        title: 'Finish task after re-login',
        dueDate: todayKey,
      );
      await repo.completeOneOffTask(taskId);

      final serviceSession2 = ScoreboardSyncService(
        db: db,
        remoteStore: backend,
        currentUserReader: () => googleAccount,
        remoteUidReader: () => ephemeralFirebaseUid,
        nowProvider: () => fixedNow,
      );
      addTearDown(serviceSession2.dispose);

      await serviceSession2.syncStatsToAllJoinedSquads();

      // Still only 1 member row, updated in place with tasksCompleted == 1 and role == 'leader'.
      final squadMembers = backend.membersBySquad[squad.code]!;
      expect(squadMembers.length, 1);
      expect(squadMembers.keys.single, 'google_1092837465');
      expect(squadMembers['google_1092837465']?.tasksCompleted, 1);
      expect(squadMembers['google_1092837465']?.role, 'leader');
    });

    test('kicked User B cannot resurrect their deleted member row on task completion/sync and clears local squad', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final fixedNow = DateTime(2026, 11, 29, 12, 0);
      final todayKey = DateTimeUtils.toLocalDateKey(fixedNow);
      final backend = _InMemorySquadRemoteStore();
      addTearDown(backend.dispose);

      const userA = GoogleUserSummary(
        id: 'uid_leader_a',
        email: 'leader_a@flow.app',
        displayName: 'User A',
      );
      const userB = GoogleUserSummary(
        id: 'uid_member_b',
        email: 'member_b@flow.app',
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

      // 1. User A creates squad and User B joins.
      final squad = await serviceA.createSquad('No Zombies');
      await serviceB.joinSquad(squad.code);
      expect(backend.membersBySquad[squad.code]?.containsKey('uid_member_b'), isTrue);

      // 2. User A kicks User B -> User B removed remotely & recorded in kickedMemberIds.
      await serviceA.kickMember(
        squadCode: squad.code,
        targetMemberUid: 'uid_member_b',
      );
      expect(backend.membersBySquad[squad.code]?.containsKey('uid_member_b'), isFalse);
      expect(backend.squads[squad.code]?.kickedMemberIds, contains('uid_member_b'));

      // 3. User B completes a task, triggers syncStatsToAllJoinedSquads(), and opens watchDashboard().
      final repoB = TaskRepository(db: dbB, nowProvider: () => fixedNow);
      final taskB = await repoB.createOneOffTask(
        title: 'Task after being kicked',
        dueDate: todayKey,
      );
      await repoB.completeOneOffTask(taskB);
      await serviceB.syncStatsToAllJoinedSquads();

      final emittedB = <ScoreboardDashboardData>[];
      final subB = serviceB.watchDashboard().listen(emittedB.add);
      addTearDown(subB.cancel);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // 4. Assert User B is NOT re-added, local joined_squads is empty, and kickedFromSquadName is set.
      expect(backend.membersBySquad[squad.code]?.containsKey('uid_member_b'), isFalse);
      expect(await serviceB.getJoinedSquads(), isEmpty);
      expect(await serviceB.getActiveSquad(), isNull);
      expect(
        emittedB.any((d) => d.kickedFromSquadName == 'No Zombies'),
        isTrue,
      );
    });
  });
}

class _NoopNotifPlatform implements NotificationPlatformClient {
  @override
  bool get isSupported => false;

  @override
  Future<bool> areNotificationsEnabled() async => true;

  @override
  Future<bool> canScheduleExactNotifications() async => true;

  @override
  Future<void> cancelAllNotifications() async {}

  @override
  Future<void> cancelNotification(int id) async {}

  @override
  Future<String> getDeviceTimezoneName() async => 'UTC';

  @override
  Future<String?> getLaunchPayload() async => null;

  @override
  Future<List<int>> getPendingNotificationIds() async => const <int>[];

  @override
  Future<void> initialize({
    required void Function(String? payload) onNotificationTap,
  }) async {}

  @override
  Future<void> openAppNotificationSettings() async {}

  @override
  Future<bool> requestExactAlarmsPermission() async => true;

  @override
  Future<bool> requestNotificationPermission() async => true;

  @override
  Future<void> scheduleZonedNotification({
    required int id,
    required String title,
    required String body,
    required tz.TZDateTime scheduledDate,
    required String payload,
    required bool exact,
  }) async {}

  @override
  Future<void> showImmediateNotification({
    required int id,
    required String title,
    required String body,
    required String payload,
  }) async {}
}
