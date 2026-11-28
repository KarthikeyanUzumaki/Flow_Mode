import 'dart:async';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flow_mode/app/constants/app_constants.dart';
import 'package:flow_mode/app/theme/app_theme.dart';
import 'package:flow_mode/core/database/app_database.dart';
import 'package:flow_mode/core/database/database_providers.dart';
import 'package:flow_mode/core/services/google_auth_service.dart';
import 'package:flow_mode/core/services/scoreboard_sync_service.dart';
import 'package:flow_mode/core/utils/clock_provider.dart';
import 'package:flow_mode/core/utils/date_time_utils.dart';
import 'package:flow_mode/features/progress/data/progress_repository.dart';
import 'package:flow_mode/features/scoreboard/domain/scoreboard_models.dart';
import 'package:flow_mode/features/scoreboard/presentation/scoreboard_screen.dart';
import 'package:flow_mode/features/tasks/data/task_repository.dart';
import 'package:flow_mode/features/tasks/presentation/tasks_providers.dart';
import 'package:flow_mode/features/today/presentation/today_providers.dart';
import 'package:flow_mode/features/today/presentation/today_screen.dart';
import 'package:flow_mode/features/calendar/domain/calendar_models.dart';
import 'package:flow_mode/shared/widgets/user_avatar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeScoreboardRemoteStore implements ScoreboardRemoteStore {
  _FakeScoreboardRemoteStore({
    this.remoteEntries = const <ScoreboardEntry>[],
    Map<String, SquadInfo>? squadsByCode,
    this.shouldFailFetch = false,
  }) : squadsByCode = squadsByCode ?? <String, SquadInfo>{};

  List<ScoreboardEntry> remoteEntries;
  final Map<String, SquadInfo> squadsByCode;
  bool shouldFailFetch;
  final List<ScoreboardEntry> published = <ScoreboardEntry>[];

  @override
  Future<List<ScoreboardEntry>> fetchLeaderboard() async {
    if (shouldFailFetch) {
      throw Exception('Offline remote fetch failed');
    }
    return remoteEntries;
  }

  @override
  Future<void> upsertEntry(ScoreboardEntry entry) async {
    if (shouldFailFetch) {
      throw Exception('Offline publish failed');
    }
    published.add(entry);
  }

  @override
  Future<SquadInfo?> fetchSquadByCode(String code) async {
    if (shouldFailFetch) {
      throw Exception('Offline squad lookup failed');
    }
    return squadsByCode[code];
  }

  @override
  Future<bool> createOrVerifySquad(SquadInfo squad) async {
    if (shouldFailFetch) {
      throw Exception('Offline squad create failed');
    }
    if (squadsByCode.containsKey(squad.code)) {
      return false;
    }
    squadsByCode[squad.code] = squad;
    return true;
  }
}

class _FakeSignedInAuthClient implements GoogleAuthClient {
  _FakeSignedInAuthClient(this.user);

  final GoogleUserSummary? user;
  final StreamController<GoogleUserSummary?> _controller =
      StreamController<GoogleUserSummary?>.broadcast();

  @override
  bool get isConfigured => true;

  @override
  Stream<GoogleUserSummary?> get authStateChanges => _controller.stream;

  @override
  Future<void> initialize() async {}

  @override
  Future<GoogleUserSummary?> attemptLightweightAuthentication() async => user;

  @override
  Future<GoogleUserSummary> signIn({
    List<String> scopeHint = const <String>[kGoogleTasksScope],
  }) async {
    return user!;
  }

  @override
  Future<void> signOut() async {}

  @override
  Future<Map<String, String>?> getAuthHeaders(
    List<String> scopes, {
    bool interactive = false,
  }) async =>
      null;

  Future<void> dispose() async {
    await _controller.close();
  }
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('ScoreboardCalculator math and ranking', () {
    test('computes composite Overall Performance score and formats focus duration', () {
      // tasks = 4 -> 40, focus = 150 min (2.5h -> (2.5 * 25).round() = 63), rate = 80% -> 160 => 263
      final score = ScoreboardCalculator.computeOverallScore(
        tasksCompleted: 4,
        focusMinutes: 150,
        completionRatePercent: 80.0,
      );
      expect(score, 263);
      expect(ScoreboardCalculator.formatFocusDuration(150), '2h 30m');
      expect(ScoreboardCalculator.formatFocusDuration(45), '0h 45m');
    });

    test('computes daily streak and filters Friends Squad cleanly', () {
      final streak = ScoreboardCalculator.computeCurrentStreak(
        {'2026-11-28', '2026-11-27', '2026-11-26', '2026-11-24'},
        '2026-11-28',
      );
      expect(streak, 3);

      const me = ScoreboardEntry(
        uid: 'u1',
        displayName: 'Alex',
        tasksCompleted: 3,
        focusMinutes: 120,
        currentStreakDays: 2,
        completionRatePercent: 75,
        overallScore: 230,
        squadCodes: ['SQUAD11'],
        activeSquadCode: 'SQUAD11',
        updatedAtMs: 1,
        isCurrentUser: true,
      );
      const squadFriend = ScoreboardEntry(
        uid: 'u2',
        displayName: 'Maya',
        tasksCompleted: 5,
        focusMinutes: 60,
        currentStreakDays: 1,
        completionRatePercent: 50,
        overallScore: 175,
        squadCodes: ['SQUAD11'],
        activeSquadCode: 'SQUAD11',
        updatedAtMs: 1,
      );
      const outsider = ScoreboardEntry(
        uid: 'u3',
        displayName: 'Ravi',
        tasksCompleted: 10,
        focusMinutes: 300,
        currentStreakDays: 5,
        completionRatePercent: 100,
        overallScore: 425,
        squadCodes: ['OTHER99'],
        activeSquadCode: 'OTHER99',
        updatedAtMs: 1,
      );

      final focusRankedAll = ScoreboardCalculator.rankEntries(
        entries: [me, squadFriend, outsider],
        category: ScoreboardCategory.focusHours,
        filter: ScoreboardScopeFilter.allUsers,
        squadCode: 'SQUAD11',
      );
      expect(focusRankedAll.map((e) => e.uid), ['u3', 'u1', 'u2']);

      final tasksSquadOnly = ScoreboardCalculator.rankEntries(
        entries: [me, squadFriend, outsider],
        category: ScoreboardCategory.tasksCompleted,
        filter: ScoreboardScopeFilter.friendsSquad,
        squadCode: 'SQUAD11',
      );
      expect(tasksSquadOnly.map((e) => e.uid), ['u2', 'u1']);
    });

    test('generateSevenCharSquadCode creates 7 unambiguous uppercase chars and normalizeSquadCode enforces 7 chars', () {
      final validPattern = RegExp(r'^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{7}$');
      for (var i = 0; i < 40; i++) {
        final code = ScoreboardCalculator.generateSevenCharSquadCode();
        expect(code.length, 7);
        expect(validPattern.hasMatch(code), isTrue);
        expect(code.contains('0'), isFalse);
        expect(code.contains('O'), isFalse);
        expect(code.contains('1'), isFalse);
        expect(code.contains('I'), isFalse);
        expect(ScoreboardCalculator.normalizeSquadCode(code), code);
      }

      expect(ScoreboardCalculator.normalizeSquadCode(' a7k-9m2x '), 'A7K9M2X');
      expect(ScoreboardCalculator.normalizeSquadCode('FLOW42'), isNull);
      expect(ScoreboardCalculator.normalizeSquadCode('TOOLONG8'), isNull);
    });
  });

  group('Tap-on-task-name completion UX', () {
    testWidgets(
      'tapping the task title toggles completion in Drift DB while Edit opens details',
      (tester) async {
        final fixedNow = DateTime(2026, 11, 28, 10, 0);
        final todayKey = DateTimeUtils.toLocalDateKey(fixedNow);
        SharedPreferences.setMockInitialValues(<String, Object>{});

        final db = AppDatabase.forTesting(NativeDatabase.memory());
        final repo = TaskRepository(db: db, nowProvider: () => fixedNow);
        final taskId = await repo.createOneOffTask(
          title: 'Write design spec',
          description: 'Cover tap completion details',
          dueDate: todayKey,
          priority: TaskPriority.medium,
        );

        final fakeAuth = _FakeSignedInAuthClient(null);
        addTearDown(fakeAuth.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWith((ref) {
                ref.onDispose(db.close);
                return db;
              }),
              nowProvider.overrideWithValue(() => fixedNow),
              googleAuthClientProvider.overrideWithValue(fakeAuth),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: TodayScreen(nowOverride: fixedNow),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('Write design spec'),
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Write design spec'), findsOneWidget);

        // Tap directly on the task title text -> marks task completed.
        await tester.tap(find.text('Write design spec'));
        await tester.pumpAndSettle();

        var row = await db.taskDao.getTaskById(taskId);
        expect(row?.status, 'completed');

        // Tap the Edit button -> opens TaskDetailSheet without toggling back to todo.
        await tester.ensureVisible(find.byTooltip('Edit task').first);
        await tester.tap(find.byTooltip('Edit task').first);
        await tester.pumpAndSettle();

        expect(find.text('Cover tap completion details'), findsWidgets);
        expect(find.text('Reopen'), findsOneWidget);
        row = await db.taskDao.getTaskById(taskId);
        expect(row?.status, 'completed');

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(Duration.zero);
      },
    );
  });

  group('ScoreboardScreen 3-category scoreboard & offline resilience', () {
    testWidgets(
      'computes local 3 categories accurately, switches categories, and handles squad filter & offline cache',
      (tester) async {
        final fixedNow = DateTime(2026, 11, 28, 15, 0);
        final todayKey = DateTimeUtils.toLocalDateKey(fixedNow);
        SharedPreferences.setMockInitialValues(<String, Object>{
          kScoreboardSquadCodePrefKey: 'FLOW42X',
          kScoreboardSquadNamePrefKey: 'Flow Squad',
        });

        final db = AppDatabase.forTesting(NativeDatabase.memory());
        final repo = TaskRepository(db: db, nowProvider: () => fixedNow);

        // Seed 2 completed tasks + 2 open tasks -> tasksCompleted = 2, rate = 50%
        final completed1 = await repo.createOneOffTask(
          title: 'Task 1',
          dueDate: todayKey,
        );
        final completed2 = await repo.createOneOffTask(
          title: 'Task 2',
          dueDate: todayKey,
        );
        await repo.createOneOffTask(title: 'Open 1', dueDate: todayKey);
        await repo.createOneOffTask(title: 'Open 2', dueDate: todayKey);
        await repo.completeOneOffTask(completed1);
        await repo.completeOneOffTask(completed2);

        // Seed a completed 90-minute focus session -> 1h 30m (1.5h)
        final endMs = fixedNow.toUtc().millisecondsSinceEpoch;
        final startMs = endMs - const Duration(minutes: 90).inMilliseconds;
        await db.focusDao.insertSession(
          FocusSessionsCompanion.insert(
            id: 'fs_1',
            sessionMode: 'pomodoro_25_5',
            phase: const Value('focus'),
            status: 'completed',
            startedAt: startMs,
            endedAt: Value(endMs),
            focusedDurationSeconds: const Value(90 * 60),
            localDateStarted: todayKey,
            updatedAt: endMs,
          ),
        );

        // Expected local overallScore:
        // (2 * 10) + (1.5 * 25).round() + (50.0 * 2).round() = 20 + 38 + 100 = 158
        final fakeAuth = _FakeSignedInAuthClient(
          const GoogleUserSummary(
            id: 'user_me',
            email: 'me@flow.app',
            displayName: 'Karthik',
          ),
        );
        addTearDown(fakeAuth.dispose);

        final fakeRemote = _FakeScoreboardRemoteStore(
          remoteEntries: const <ScoreboardEntry>[
            ScoreboardEntry(
              uid: 'friend_1',
              displayName: 'Sam',
              tasksCompleted: 6,
              focusMinutes: 45,
              currentStreakDays: 3,
              completionRatePercent: 80,
              overallScore: 239,
              squadCodes: ['FLOW42X'],
              activeSquadCode: 'FLOW42X',
              activeSquadName: 'Flow Squad',
              updatedAtMs: 100,
            ),
            ScoreboardEntry(
              uid: 'other_1',
              displayName: 'Zoe',
              tasksCompleted: 1,
              focusMinutes: 240,
              currentStreakDays: 2,
              completionRatePercent: 100,
              overallScore: 310,
              squadCodes: ['ZZZZ999'],
              activeSquadCode: 'ZZZZ999',
              activeSquadName: 'Zebra Squad',
              updatedAtMs: 100,
            ),
          ],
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
              scoreboardRemoteStoreProvider.overrideWithValue(fakeRemote),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const ScoreboardScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Initial Overall Performance view: podium, telemetry card, and gap indicator.
        expect(find.text('Leaderboard'), findsOneWidget);
        expect(find.text('Overall'), findsOneWidget);
        expect(find.text('Focus'), findsOneWidget);
        expect(find.text('Tasks'), findsOneWidget);
        expect(find.text('Flow Squad \u2022 FLOW42X'), findsOneWidget);
        expect(find.text('Global'), findsOneWidget);
        expect(find.text('Rank #3'), findsOneWidget);
        expect(find.text('158'), findsWidgets);
        expect(find.text('152 pts behind #1'), findsOneWidget);

        // Switch to Focus category -> telemetry updates hero metric & gap vs #1 (Zoe 4h 0m).
        await tester.tap(
          find.byKey(const ValueKey('scoreboard_category_focusHours')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Rank #2'), findsOneWidget);
        expect(find.text('1h 30m'), findsWidgets);
        expect(find.text('2h 30m behind #1'), findsOneWidget);
        expect(find.text('4h 0m'), findsWidgets);

        // Switch to Tasks category -> Sam (6 tasks) leads; Karthik (2) is 4 tasks behind.
        await tester.tap(
          find.byKey(const ValueKey('scoreboard_category_tasksCompleted')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Rank #2'), findsOneWidget);
        expect(find.text('4 tasks behind #1'), findsOneWidget);

        // Tap Sam on the podium -> Head-to-Head comparison modal opens with all 3 metrics + streak.
        await tester.tap(find.text('Sam').first);
        await tester.pumpAndSettle();
        expect(find.text('You vs. Sam'), findsOneWidget);
        expect(find.text('Overall Score'), findsOneWidget);
        expect(find.text('Tasks Completed'), findsWidgets);
        expect(find.text('Focus Hours'), findsOneWidget);
        expect(find.text('Streak'), findsOneWidget);

        // Dismiss Head-to-Head modal.
        await tester.tapAt(const Offset(20, 40));
        await tester.pumpAndSettle();

        // Toggle scope to Friends Squad -> Zoe disappears, empty #3 slot renders '+ Invite'.
        await tester.tap(find.byKey(const ValueKey('leaderboard_scope_toggle')));
        await tester.pumpAndSettle();
        expect(find.text('Squad'), findsOneWidget);
        expect(find.text('+ Invite'), findsOneWidget);
        expect(find.text('Zoe'), findsNothing);

        // Switch offline -> pull down refresh still keeps cached friend Sam + live Karthik.
        fakeRemote.shouldFailFetch = true;
        await tester.drag(find.byType(CustomScrollView), const Offset(0, 250));
        await tester.pumpAndSettle();
        expect(find.text('Sam'), findsWidgets);
        expect(find.text('Live local sync'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(Duration.zero);
      },
    );

    testWidgets(
      'UserAvatar renders monogram fallback & TodayScreen header DP navigates to Settings',
      (tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final fixedNow = DateTime(2026, 11, 28, 10, 0);
        final db = AppDatabase.forTesting(NativeDatabase.memory());

        final fakeAuth = _FakeSignedInAuthClient(
          const GoogleUserSummary(
            id: 'user_dp',
            email: 'alex@flow.app',
            displayName: 'Alex Mercer',
            photoUrl: 'https://invalid.local/avatar.png',
          ),
        );
        addTearDown(fakeAuth.dispose);

        final router = GoRouter(
          initialLocation: '/today',
          routes: [
            GoRoute(
              path: '/today',
              builder: (_, _) => TodayScreen(nowOverride: fixedNow),
            ),
            GoRoute(
              path: '/settings',
              builder: (_, _) =>
                  const Scaffold(body: Center(child: Text('Settings Destination'))),
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWith((ref) {
                ref.onDispose(db.close);
                return db;
              }),
              nowProvider.overrideWithValue(() => fixedNow),
              googleAuthClientProvider.overrideWithValue(fakeAuth),
            ],
            child: MaterialApp.router(
              theme: AppTheme.light(),
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(UserAvatar), findsOneWidget);
        expect(find.text('AM'), findsOneWidget);

        await tester.tap(find.byType(UserAvatar));
        await tester.pumpAndSettle();
        expect(find.text('Settings Destination'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(Duration.zero);
      },
    );

    test('ScoreboardEntry propagates photoUrl, squadCodes, and parses legacy squadCode JSON', () {
      const entry = ScoreboardEntry(
        uid: 'u_photo',
        displayName: 'Alex Mercer',
        email: 'alex@flow.app',
        photoUrl: 'https://example.com/photo.jpg',
        tasksCompleted: 3,
        focusMinutes: 60,
        currentStreakDays: 2,
        completionRatePercent: 75,
        overallScore: 205,
        squadCodes: ['AB12CD3', 'EF45GH6'],
        activeSquadCode: 'AB12CD3',
        activeSquadName: 'Embed Crew',
        updatedAtMs: 123,
      );

      final roundTripped = ScoreboardEntry.fromJson(entry.toJson());
      expect(roundTripped.photoUrl, 'https://example.com/photo.jpg');
      expect(roundTripped.squadCodes, ['AB12CD3', 'EF45GH6']);
      expect(roundTripped.squadCode, 'AB12CD3');
      expect(roundTripped.squadName, 'Embed Crew');
      expect(
        roundTripped.copyWith(photoUrl: 'https://example.com/next.jpg').photoUrl,
        'https://example.com/next.jpg',
      );

      // Backward compatibility with legacy single-squad JSON docs.
      final legacyParsed = ScoreboardEntry.fromJson(<String, dynamic>{
        'uid': 'legacy_1',
        'displayName': 'Legacy Friend',
        'tasksCompleted': 2,
        'focusMinutes': 30,
        'squadCode': 'K9M4X2P',
        'squadName': 'Old Team',
      });
      expect(legacyParsed.squadCodes, ['K9M4X2P']);
      expect(legacyParsed.squadCode, 'K9M4X2P');
      expect(legacyParsed.squadName, 'Old Team');
    });

    testWidgets(
      'ScoreboardScreen renders redesigned Leaderboard podium, Bento cards, #4+ list & Invite friend slots',
      (tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          kScoreboardSquadCodePrefKey: 'X7K9P2M',
          kScoreboardSquadNamePrefKey: 'Alpha Squad',
        });
        final fixedNow = DateTime(2026, 11, 28, 12, 0);
        final db = AppDatabase.forTesting(NativeDatabase.memory());

        final fakeAuth = _FakeSignedInAuthClient(
          const GoogleUserSummary(
            id: 'me_1',
            email: 'me@flow.app',
            displayName: 'Alex Mercer',
          ),
        );
        addTearDown(fakeAuth.dispose);

        final fakeRemote = _FakeScoreboardRemoteStore(
          squadsByCode: <String, SquadInfo>{
            'NEW999X': const SquadInfo(
              code: 'NEW999X',
              name: 'Night Owls',
              createdByUserId: 'p1',
            ),
          },
          remoteEntries: const <ScoreboardEntry>[
            ScoreboardEntry(
              uid: 'p1',
              displayName: 'Aria',
              tasksCompleted: 12,
              focusMinutes: 180,
              currentStreakDays: 7,
              completionRatePercent: 90,
              overallScore: 375,
              squadCodes: ['X7K9P2M'],
              activeSquadCode: 'X7K9P2M',
              activeSquadName: 'Alpha Squad',
              updatedAtMs: 1,
            ),
            ScoreboardEntry(
              uid: 'p2',
              displayName: 'Liam',
              tasksCompleted: 8,
              focusMinutes: 120,
              currentStreakDays: 4,
              completionRatePercent: 80,
              overallScore: 290,
              squadCodes: ['X7K9P2M'],
              activeSquadCode: 'X7K9P2M',
              activeSquadName: 'Alpha Squad',
              updatedAtMs: 1,
            ),
            ScoreboardEntry(
              uid: 'p3',
              displayName: 'Nora',
              tasksCompleted: 5,
              focusMinutes: 90,
              currentStreakDays: 2,
              completionRatePercent: 70,
              overallScore: 228,
              squadCodes: ['X7K9P2M'],
              activeSquadCode: 'X7K9P2M',
              activeSquadName: 'Alpha Squad',
              updatedAtMs: 1,
            ),
          ],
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
              scoreboardRemoteStoreProvider.overrideWithValue(fakeRemote),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const ScoreboardScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Leaderboard'), findsOneWidget);
        expect(find.text('Alpha Squad \u2022 X7K9P2M'), findsOneWidget);
        expect(find.text('Overall'), findsOneWidget);
        expect(find.text('Focus'), findsOneWidget);
        expect(find.text('Tasks'), findsOneWidget);
        expect(find.text('Rank #4'), findsOneWidget);
        expect(find.text('04'), findsOneWidget);
        expect(find.textContaining('Alex Mercer'), findsWidgets);

        // Tap rank #4 row in the bottom tray -> opens Head-to-Head sheet cleanly.
        await tester.scrollUntilVisible(
          find.text('04'),
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.textContaining('Alex Mercer').last);
        await tester.pumpAndSettle();
        expect(find.textContaining('You vs.'), findsOneWidget);

        // Dismiss Head-to-Head sheet, open Friends Squad sheet while focusing TextField,
        // enter a 7-character code, join, and finish exit transition without assertions.
        await tester.tapAt(const Offset(20, 40));
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Manage squad'));
        await tester.pumpAndSettle();
        expect(find.text('Friends Squad'), findsOneWidget);
        expect(find.text('YOUR TEAMS'), findsOneWidget);

        await tester.enterText(
          find.byKey(const ValueKey('join_squad_code_field')),
          'new999x',
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('join_squad_button')),
        );
        await tester.tap(find.byKey(const ValueKey('join_squad_button')));
        await tester.pumpAndSettle();

        expect(find.text('Friends Squad'), findsNothing);
        expect(find.text('Night Owls \u2022 NEW999X'), findsOneWidget);

        // Open sheet again: BOTH Alpha Squad and Night Owls are in YOUR TEAMS!
        await tester.tap(find.byTooltip('Manage squad'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('team_row_X7K9P2M')), findsOneWidget);
        expect(find.byKey(const ValueKey('team_row_NEW999X')), findsOneWidget);

        // Switch back to Alpha Squad and leave Night Owls cleanly.
        await tester.tap(find.byKey(const ValueKey('team_row_X7K9P2M')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('leave_squad_NEW999X')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('team_row_NEW999X')), findsNothing);

        await tester.tap(find.widgetWithText(TextButton, 'Done'));
        await tester.pumpAndSettle();
        expect(find.text('Alpha Squad \u2022 X7K9P2M'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(Duration.zero);
      },
    );

    testWidgets(
      'creating a custom named squad generates a 7-char code, updates Leaderboard header, and closes cleanly',
      (tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final fixedNow = DateTime(2026, 11, 28, 12, 0);
        final db = AppDatabase.forTesting(NativeDatabase.memory());

        final fakeAuth = _FakeSignedInAuthClient(
          const GoogleUserSummary(
            id: 'creator_1',
            email: 'creator@flow.app',
            displayName: 'Karthik',
          ),
        );
        addTearDown(fakeAuth.dispose);

        final fakeRemote = _FakeScoreboardRemoteStore();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWith((ref) {
                ref.onDispose(db.close);
                return db;
              }),
              nowProvider.overrideWithValue(() => fixedNow),
              googleAuthClientProvider.overrideWithValue(fakeAuth),
              scoreboardRemoteStoreProvider.overrideWithValue(fakeRemote),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const ScoreboardScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Create / Join Squad'), findsOneWidget);

        await tester.tap(find.byTooltip('Manage squad'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('squad_name_field')),
          'Embed Crew',
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('create_squad_button')),
        );
        await tester.tap(find.byKey(const ValueKey('create_squad_button')));
        await tester.pumpAndSettle();

        expect(fakeRemote.squadsByCode.length, 1);
        final created = fakeRemote.squadsByCode.values.single;
        expect(created.name, 'Embed Crew');
        expect(created.code.length, 7);

        expect(
          find.byKey(const ValueKey('active_squad_code_text')),
          findsOneWidget,
        );
        expect(find.text(created.code), findsOneWidget);

        await tester.tap(find.widgetWithText(TextButton, 'Done'));
        await tester.pumpAndSettle();

        expect(find.text('Friends Squad'), findsNothing);
        expect(
          find.text('Embed Crew \u2022 ${created.code}'),
          findsOneWidget,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(Duration.zero);
      },
    );

    test('ScoreboardSyncService joins multiple teams, switches active team, and publishes squadCodes', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      final fakeRemote = _FakeScoreboardRemoteStore(
        squadsByCode: <String, SquadInfo>{
          'K9M4X2P': const SquadInfo(
            code: 'K9M4X2P',
            name: 'Robotics Lab',
            createdByUserId: 'friend_1',
          ),
        },
        remoteEntries: const <ScoreboardEntry>[
          ScoreboardEntry(
            uid: 'friend_1',
            displayName: 'Maya',
            tasksCompleted: 7,
            focusMinutes: 120,
            currentStreakDays: 3,
            completionRatePercent: 80,
            overallScore: 280,
            squadCodes: ['K9M4X2P'],
            activeSquadCode: 'K9M4X2P',
            activeSquadName: 'Robotics Lab',
            updatedAtMs: 100,
          ),
          ScoreboardEntry(
            uid: 'outsider_1',
            displayName: 'Noah',
            tasksCompleted: 12,
            focusMinutes: 300,
            currentStreakDays: 5,
            completionRatePercent: 100,
            overallScore: 445,
            squadCodes: ['R8P3T6V'],
            activeSquadCode: 'R8P3T6V',
            activeSquadName: 'Other Group',
            updatedAtMs: 100,
          ),
        ],
      );

      final service = ScoreboardSyncService(
        db: db,
        remoteStore: fakeRemote,
        currentUserReader: () => const GoogleUserSummary(
          id: 'me_join',
          email: 'me@flow.app',
          displayName: 'Alex',
        ),
      );

      expect(await service.getActiveSquad(), isNull);
      expect(await service.getJoinedSquads(), isEmpty);

      final created = await service.createSquad('Embed Crew');
      final joined = await service.joinSquadByCode(' k9m4x2p ');
      expect(joined.code, 'K9M4X2P');
      expect(joined.name, 'Robotics Lab');

      final joinedSquads = await service.getJoinedSquads();
      expect(joinedSquads.map((s) => s.code).toList(), [created.code, 'K9M4X2P']);

      final dashboard = await service.loadDashboard(
        category: ScoreboardCategory.overallPerformance,
        filter: ScoreboardScopeFilter.friendsSquad,
      );
      expect(dashboard.joinedSquads.length, 2);
      expect(dashboard.activeSquad?.name, 'Robotics Lab');
      expect(dashboard.squadCode, 'K9M4X2P');
      expect(
        dashboard.currentUserEntry.squadCodes,
        [created.code, 'K9M4X2P'],
      );
      expect(
        dashboard.rankedEntries.map((e) => e.uid).toSet(),
        {'friend_1', 'me_join'},
      );

      // Switching back to created squad updates activeSquad while preserving both memberships.
      final switched = await service.switchActiveSquad(created.code);
      expect(switched?.code, created.code);
      final afterSwitch = await service.getActiveSquad();
      expect(afterSwitch?.name, 'Embed Crew');

      // Leaving Robotics Lab leaves only Embed Crew in squadCodes.
      final remainingActive = await service.leaveSquad('K9M4X2P');
      expect(remainingActive?.code, created.code);
      expect((await service.getJoinedSquads()).map((s) => s.code), [created.code]);
    });

    test('falls back cleanly to live local metrics when remote fetch fails without cache', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      final fakeRemote = _FakeScoreboardRemoteStore(shouldFailFetch: true);
      final service = ScoreboardSyncService(
        db: db,
        remoteStore: fakeRemote,
        currentUserReader: () => null,
      );

      final offlineSnapshot = await service.loadDashboard(
        category: ScoreboardCategory.overallPerformance,
        filter: ScoreboardScopeFilter.allUsers,
      );
      expect(offlineSnapshot.isOfflineOrCached, isTrue);
      expect(offlineSnapshot.isSignedIn, isFalse);
      expect(offlineSnapshot.rankedEntries.length, 1);
      expect(offlineSnapshot.rankedEntries.first.isCurrentUser, isTrue);
    });

    test(
      'deleting a completed task resets Today progress, Progress analytics, ActivityRecords, and Scoreboard metrics',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final fixedNow = DateTime(2026, 11, 28, 14, 0);
        final todayKey = DateTimeUtils.toLocalDateKey(fixedNow);
        final db = AppDatabase.forTesting(NativeDatabase.memory());

        final fakeAuth = _FakeSignedInAuthClient(
          const GoogleUserSummary(
            id: 'del_user',
            email: 'del@flow.app',
            displayName: 'Alex',
          ),
        );
        addTearDown(fakeAuth.dispose);

        final fakeRemote = _FakeScoreboardRemoteStore();

        final container = ProviderContainer(
          overrides: [
            appDatabaseProvider.overrideWith((ref) {
              ref.onDispose(db.close);
              return db;
            }),
            nowProvider.overrideWithValue(() => fixedNow),
            googleAuthClientProvider.overrideWithValue(fakeAuth),
            scoreboardRemoteStoreProvider.overrideWithValue(fakeRemote),
          ],
        );
        addTearDown(container.dispose);

        container.read(googleAuthProvider);
        await Future<void>.delayed(Duration.zero);

        final repo = container.read(taskRepositoryProvider);
        final actions = container.read(taskActionsProvider);
        final scoreboardService = container.read(scoreboardSyncServiceProvider);
        final progressRepo = ProgressRepository(
          db: db,
          nowProvider: () => fixedNow,
        );

        final taskId = await repo.createOneOffTask(
          title: 'Temporary Completed Task',
          dueDate: todayKey,
        );
        await repo.completeOneOffTask(taskId);
        await Future<void>.delayed(Duration.zero);

        final todaySub = container.listen(todayDashboardProvider, (_, _) {});
        addTearDown(todaySub.close);
        await container.read(allTasksProvider.future);
        await Future<void>.delayed(Duration.zero);

        var todayState = container.read(todayDashboardProvider).requireValue;
        expect(todayState.completedTodayCount, 1);
        expect(todayState.todayTaskDenominator, 1);

        var progressBefore = await progressRepo.loadDashboard(
          selectedYear: 2026,
          mode: ContributionMode.tasks,
          weekStart: WeekStartDay.monday,
        );
        expect(progressBefore.overview.todayCompletedTasks, 1);

        var metricsBefore = await scoreboardService.computeLocalMetrics();
        expect(metricsBefore.tasksCompleted, 1);
        expect(metricsBefore.overallScore, greaterThan(0));

        // Delete the completed task via TaskActions -> cleans DB + publishes updated Scoreboard.
        await actions.deleteTask(taskId);
        await Future<void>.delayed(Duration.zero);

        expect(await db.taskDao.getTaskById(taskId), isNull);
        expect(await db.activityDao.getAllActivityRecords(), isEmpty);

        todayState = container.read(todayDashboardProvider).requireValue;
        expect(todayState.completedTodayCount, 0);
        expect(todayState.todayTaskDenominator, 0);

        final progressAfter = await progressRepo.loadDashboard(
          selectedYear: 2026,
          mode: ContributionMode.tasks,
          weekStart: WeekStartDay.monday,
        );
        expect(progressAfter.overview.todayCompletedTasks, 0);

        final metricsAfter = await scoreboardService.computeLocalMetrics();
        expect(metricsAfter.tasksCompleted, 0);
        expect(metricsAfter.overallScore, 0);

        expect(fakeRemote.published, isNotEmpty);
        expect(fakeRemote.published.last.tasksCompleted, 0);
      },
    );
  });
}
