import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flow_mode/app/app.dart';
import 'package:flow_mode/app/constants/app_constants.dart';
import 'package:flow_mode/app/presentation/animated_splash_screen.dart';
import 'package:flow_mode/app/theme/app_theme.dart';
import 'package:flow_mode/core/config/google_auth_config.dart';
import 'package:flow_mode/core/database/app_database.dart';
import 'package:flow_mode/core/database/database_providers.dart';
import 'package:flow_mode/core/models/recurrence_models.dart';
import 'package:flow_mode/core/services/app_preferences_service.dart';
import 'package:flow_mode/core/services/google_auth_service.dart';
import 'package:flow_mode/core/services/google_tasks_sync_service.dart';
import 'package:flow_mode/core/services/reminder_sync_coordinator.dart';
import 'package:flow_mode/core/utils/date_time_utils.dart';
import 'package:flow_mode/features/auth/presentation/google_sign_in_gate_screen.dart';
import 'package:flow_mode/features/settings/presentation/settings_screen.dart';
import 'package:flow_mode/features/settings/presentation/widgets/gemini_task_guide_sheet.dart';
import 'package:flow_mode/features/tasks/data/task_repository.dart';
import 'package:flow_mode/features/today/presentation/today_screen.dart';
import 'package:flow_mode/shared/widgets/floating_surface_style.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeGoogleAuthClient implements GoogleAuthClient {
  _FakeGoogleAuthClient({
    GoogleUserSummary? interactiveUser,
    this.isConfigured = true,
  }) : _interactiveUser = interactiveUser ??
            const GoogleUserSummary(
              id: 'user-123',
              email: 'alex@example.com',
              displayName: 'Alex Mercer',
            );

  @override
  final bool isConfigured;
  GoogleUserSummary? restoredUser;
  final GoogleUserSummary _interactiveUser;
  final Map<String, String> authHeaders = const <String, String>{
    'Authorization': 'Bearer fake-token',
  };
  final StreamController<GoogleUserSummary?> _controller =
      StreamController<GoogleUserSummary?>.broadcast();

  int initializeCalls = 0;
  int lightweightCalls = 0;
  int signInCalls = 0;
  int signOutCalls = 0;

  @override
  Stream<GoogleUserSummary?> get authStateChanges => _controller.stream;

  @override
  Future<void> initialize() async {
    initializeCalls++;
  }

  @override
  Future<GoogleUserSummary?> attemptLightweightAuthentication() async {
    lightweightCalls++;
    if (lightweightGate != null) {
      await lightweightGate!.future;
    }
    return restoredUser;
  }

  Completer<void>? lightweightGate;

  @override
  Future<GoogleUserSummary> signIn({
    List<String> scopeHint = const <String>[kGoogleTasksScope],
  }) async {
    signInCalls++;
    restoredUser = _interactiveUser;
    _controller.add(_interactiveUser);
    return _interactiveUser;
  }

  @override
  Future<void> signOut() async {
    signOutCalls++;
    restoredUser = null;
    _controller.add(null);
  }

  @override
  Future<Map<String, String>?> getAuthHeaders(
    List<String> scopes, {
    bool interactive = false,
  }) async {
    return restoredUser == null ? null : authHeaders;
  }

  Future<void> dispose() async {
    await _controller.close();
  }
}

class _StubReminderSyncCoordinator implements ReminderSyncCoordinator {
  int syncNowCalls = 0;

  @override
  Future<void> syncNow() async {
    syncNowCalls++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('GoogleAuthConfig & unconfigured auth behavior', () {
    test('reports configured serverClientId and skips initialize when unconfigured', () async {
      expect(GoogleAuthConfig.serverClientId, isNotEmpty);
      expect(GoogleAuthConfig.isConfigured, isTrue);

      final fakeUnconfigured = _FakeGoogleAuthClient(isConfigured: false);
      addTearDown(fakeUnconfigured.dispose);

      final container = ProviderContainer(
        overrides: [
          googleAuthClientProvider.overrideWithValue(fakeUnconfigured),
        ],
      );
      addTearDown(container.dispose);

      container.read(googleAuthProvider);
      await Future<void>.delayed(Duration.zero);

      expect(fakeUnconfigured.initializeCalls, 0);
      expect(fakeUnconfigured.lightweightCalls, 0);

      final signedIn =
          await container.read(googleAuthProvider.notifier).signIn();
      expect(signedIn, isFalse);
      expect(
        container.read(googleAuthProvider).errorMessage,
        contains('GOOGLE_SERVER_CLIENT_ID'),
      );
    });
  });

  group('GoogleTasksSyncService parsing', () {
    test('parses notes, priority, time, category tags, and defaults dueDate to today', () {
      final todayKey = DateTimeUtils.toLocalDateKey(DateTime.now());

      final parsedHigh = GoogleTasksSyncService.parseGoogleTaskItem({
        'id': 'abc123',
        'status': 'needsAction',
        'title': 'Finish operating systems lab #HIGH #study @19:30',
        'notes': 'Review virtual memory & page replacement',
        'due': '2026-11-30T00:00:00.000Z',
      });

      expect(parsedHigh, isNotNull);
      expect(parsedHigh!.localTaskId, 'gtask_abc123');
      expect(parsedHigh.title, 'Finish operating systems lab');
      expect(parsedHigh.description, 'Review virtual memory & page replacement');
      expect(parsedHigh.dueDate, '2026-11-30');
      expect(parsedHigh.scheduledTimeMinutes, 19 * 60 + 30);
      expect(parsedHigh.priority, TaskPriority.high);
      expect(parsedHigh.categoryId, 'cat_study');

      final parsedBangAndAmPm = GoogleTasksSyncService.parseGoogleTaskItem(
        {
          'id': 'def456',
          'status': 'needsAction',
          'title': 'Gym session !low @7:30pm #fitness',
          'notes': 'Leg day',
        },
        defaultDueDate: todayKey,
      );

      expect(parsedBangAndAmPm, isNotNull);
      expect(parsedBangAndAmPm!.title, 'Gym session');
      expect(parsedBangAndAmPm.priority, TaskPriority.low);
      expect(parsedBangAndAmPm.scheduledTimeMinutes, 19 * 60 + 30);
      expect(parsedBangAndAmPm.categoryId, 'cat_fitness');
      expect(parsedBangAndAmPm.dueDate, todayKey);

      final parsedFromNotes = GoogleTasksSyncService.parseGoogleTaskItem({
        'id': 'ghi789',
        'status': 'needsAction',
        'title': 'Submit invoice',
        'notes': 'Send Q4 sheet !high #work @8:05am',
        'due': '',
      });

      expect(parsedFromNotes, isNotNull);
      expect(parsedFromNotes!.title, 'Submit invoice');
      expect(parsedFromNotes.priority, TaskPriority.high);
      expect(parsedFromNotes.scheduledTimeMinutes, 8 * 60 + 5);
      expect(parsedFromNotes.categoryId, 'cat_work');
      expect(parsedFromNotes.dueDate, todayKey);
    });

    test('parses natural-language daily, weekday, and weekly recurrence phrases cleanly', () {
      const todayKey = '2026-11-28';

      // 1. "Write everyday" / empty notes -> daily recurrence titled "Write"
      final everydayTitle = GoogleTasksSyncService.parseGoogleTaskItem(
        {
          'id': 'rec_1',
          'status': 'needsAction',
          'title': 'Write everyday',
          'notes': '',
        },
        defaultDueDate: todayKey,
      );
      expect(everydayTitle, isNotNull);
      expect(everydayTitle!.title, 'Write');
      expect(everydayTitle.recurrenceRule?.type, RecurrenceType.daily);
      expect(everydayTitle.recurrenceRule?.startDate, todayKey);

      // "Everyday write" -> stripped + capitalized cleanly to "Write"
      final leadingEveryday = GoogleTasksSyncService.parseGoogleTaskItem(
        {
          'id': 'rec_1b',
          'status': 'needsAction',
          'title': 'Everyday write',
          'notes': '',
        },
        defaultDueDate: todayKey,
      );
      expect(leadingEveryday!.title, 'Write');
      expect(leadingEveryday.recurrenceRule?.type, RecurrenceType.daily);

      // 2. title: "Write", notes: "Every day #high @19:30 #study"
      final everyDayInNotes = GoogleTasksSyncService.parseGoogleTaskItem(
        {
          'id': 'rec_2',
          'status': 'needsAction',
          'title': 'Write',
          'notes': 'Every day #high @19:30 #study',
        },
        defaultDueDate: todayKey,
      );
      expect(everyDayInNotes, isNotNull);
      expect(everyDayInNotes!.title, 'Write');
      expect(everyDayInNotes.recurrenceRule?.type, RecurrenceType.daily);
      expect(everyDayInNotes.priority, TaskPriority.high);
      expect(everyDayInNotes.scheduledTimeMinutes, 19 * 60 + 30);
      expect(everyDayInNotes.categoryId, 'cat_study');

      // 3. "Code review every Monday and Wednesday" -> weekly Mon & Wed
      final specificDays = GoogleTasksSyncService.parseGoogleTaskItem(
        {
          'id': 'rec_3',
          'status': 'needsAction',
          'title': 'Code review every Monday and Wednesday',
        },
        defaultDueDate: todayKey,
      );
      expect(specificDays, isNotNull);
      expect(specificDays!.title, 'Code review');
      expect(specificDays.recurrenceRule?.type, RecurrenceType.weekly);
      expect(
        specificDays.recurrenceRule?.weekdays,
        {DateTime.monday, DateTime.wednesday},
      );

      // Weekdays & weekends shortcuts
      final weekdaysParsed = GoogleTasksSyncService.parseGoogleTaskItem(
        {
          'id': 'rec_4',
          'status': 'needsAction',
          'title': 'Standup weekdays',
        },
        defaultDueDate: todayKey,
      );
      expect(weekdaysParsed!.title, 'Standup');
      expect(weekdaysParsed.recurrenceRule?.type, RecurrenceType.weekly);
      expect(
        weekdaysParsed.recurrenceRule?.weekdays,
        {
          DateTime.monday,
          DateTime.tuesday,
          DateTime.wednesday,
          DateTime.thursday,
          DateTime.friday,
        },
      );

      final weekendsParsed = GoogleTasksSyncService.parseGoogleTaskItem(
        {
          'id': 'rec_5',
          'status': 'needsAction',
          'title': 'Meal prep every weekend',
        },
        defaultDueDate: todayKey,
      );
      expect(weekendsParsed!.title, 'Meal prep');
      expect(
        weekendsParsed.recurrenceRule?.weekdays,
        {DateTime.saturday, DateTime.sunday},
      );
    });

    test('ignores completed, deleted, hidden, or blank tasks', () {
      expect(
        GoogleTasksSyncService.parseGoogleTaskItem({
          'id': '1',
          'status': 'completed',
          'title': 'Already done',
        }),
        isNull,
      );
      expect(
        GoogleTasksSyncService.parseGoogleTaskItem({
          'id': '2',
          'status': 'needsAction',
          'title': 'Deleted',
          'deleted': true,
        }),
        isNull,
      );
      expect(
        GoogleTasksSyncService.parseGoogleTaskItem({
          'id': '3',
          'status': 'needsAction',
          'title': '   ',
        }),
        isNull,
      );
    });
  });

  group('GoogleTasksSyncService pullFromGoogleTasks', () {
    late AppDatabase db;
    late TaskRepository repo;
    late _StubReminderSyncCoordinator reminders;

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      db = AppDatabase.forTesting(NativeDatabase.memory());
      // Ensure seeded categories are available via beforeOpen.
      await db.categoryDao.getAllCategories();
      repo = TaskRepository(db: db);
      reminders = _StubReminderSyncCoordinator();
    });

    tearDown(() async {
      await db.close();
    });

    test(
      'pulls pending tasks into Drift DB, sends completion PATCH by default, and deduplicates',
      () async {
        final patchedIds = <String>[];
        var getCalls = 0;

        final mockHttp = MockClient((request) async {
          if (request.method == 'GET' &&
              request.url.path == '/tasks/v1/lists/@default/tasks') {
            getCalls++;
            expect(request.headers['Authorization'], 'Bearer fake-token');
            return http.Response(
              jsonEncode({
                'items': [
                  {
                    'id': 'gt_1',
                    'status': 'needsAction',
                    'title': 'Prepare pitch deck #high',
                    'notes': 'Focus on Q4 roadmap',
                    'due': '2026-12-01T00:00:00.000Z',
                  },
                  {
                    'id': 'gt_2',
                    'status': 'completed',
                    'title': 'Ignore completed item',
                  },
                ],
              }),
              200,
            );
          }

          if (request.method == 'PATCH' &&
              request.url.path.startsWith('/tasks/v1/lists/@default/tasks/')) {
            final id = request.url.pathSegments.last;
            patchedIds.add(id);
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            expect(body['status'], 'completed');
            return http.Response(jsonEncode({'id': id, 'status': 'completed'}), 200);
          }

          return http.Response('Not found', 404);
        });

        var currentTime = DateTime(2026, 11, 28, 12, 0);
        final service = GoogleTasksSyncService(
          db: db,
          taskRepository: repo,
          reminderSyncCoordinator: reminders,
          httpClient: mockHttp,
          authHeadersLoader: ({required bool interactive}) async =>
              const {'Authorization': 'Bearer fake-token'},
          isSignedInReader: () => true,
          nowProvider: () => currentTime,
        );

        final firstCount = await service.pullFromGoogleTasks();
        expect(firstCount, 1);
        expect(getCalls, 1);
        expect(patchedIds, ['gt_1']);
        expect(reminders.syncNowCalls, 1);

        final savedRow = await db.taskDao.getTaskById('gtask_gt_1');
        expect(savedRow, isNotNull);
        expect(savedRow!.title, 'Prepare pitch deck');
        expect(savedRow.description, 'Focus on Q4 roadmap');
        expect(savedRow.dueDate, '2026-12-01');
        expect(savedRow.priority, 'high');
        expect(savedRow.categoryId, 'cat_other');

        // Within 20-second cooldown, sync is skipped cleanly.
        currentTime = currentTime.add(const Duration(seconds: 5));
        final skippedCooldown = await service.pullFromGoogleTasks(
          respectCooldown: true,
        );
        expect(skippedCooldown, 0);
        expect(getCalls, 1);

        // After cooldown expires, same Google Task is deduplicated and not re-inserted.
        currentTime = currentTime.add(const Duration(seconds: 30));
        final secondCount = await service.pullFromGoogleTasks(
          respectCooldown: true,
        );
        expect(secondCount, 0);
        expect(getCalls, 2);
        expect(patchedIds, ['gt_1']);
      },
    );

    test(
      'skips PATCH completion when google_tasks_mark_completed is disabled',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          kGoogleTasksMarkCompletedPrefKey: false,
        });

        var patchCalled = false;
        final mockHttp = MockClient((request) async {
          if (request.method == 'GET') {
            return http.Response(
              jsonEncode({
                'items': [
                  {
                    'id': 'gt_keep_open',
                    'status': 'needsAction',
                    'title': 'Read chapter 5 #low',
                  },
                ],
              }),
              200,
            );
          }
          if (request.method == 'PATCH') {
            patchCalled = true;
          }
          return http.Response('{}', 200);
        });

        final service = GoogleTasksSyncService(
          db: db,
          taskRepository: repo,
          reminderSyncCoordinator: reminders,
          httpClient: mockHttp,
          authHeadersLoader: ({required bool interactive}) async =>
              const {'Authorization': 'Bearer fake-token'},
          isSignedInReader: () => true,
        );

        final count = await service.pullFromGoogleTasks();
        expect(count, 1);
        expect(patchCalled, isFalse);

        final row = await db.taskDao.getTaskById('gtask_gt_keep_open');
        expect(row, isNotNull);
        expect(row!.priority, 'low');
      },
    );

    test(
      'returns 0 silently when signed out or offline in background mode, throws on interactive failure',
      () async {
        final failingHttp = MockClient((_) async {
          throw http.ClientException('No internet connection');
        });

        final signedOutService = GoogleTasksSyncService(
          db: db,
          taskRepository: repo,
          reminderSyncCoordinator: reminders,
          httpClient: failingHttp,
          authHeadersLoader: ({required bool interactive}) async => null,
          isSignedInReader: () => false,
        );

        expect(await signedOutService.pullFromGoogleTasks(), 0);
        expect(
          () => signedOutService.pullFromGoogleTasks(interactive: true),
          throwsA(isA<GoogleTasksSyncException>()),
        );

        final offlineSignedInService = GoogleTasksSyncService(
          db: db,
          taskRepository: repo,
          reminderSyncCoordinator: reminders,
          httpClient: failingHttp,
          authHeadersLoader: ({required bool interactive}) async =>
              const {'Authorization': 'Bearer fake-token'},
          isSignedInReader: () => true,
        );

        expect(await offlineSignedInService.pullFromGoogleTasks(), 0);
        expect(
          () => offlineSignedInService.pullFromGoogleTasks(interactive: true),
          throwsA(isA<GoogleTasksSyncException>()),
        );
      },
    );

    test(
      'creates recurring tasks in Drift DB when natural-language recurrence is synced',
      () async {
        final mockHttp = MockClient((request) async {
          if (request.method == 'GET') {
            return http.Response(
              jsonEncode({
                'items': [
                  {
                    'id': 'nl_rec_1',
                    'status': 'needsAction',
                    'title': 'Write everyday',
                    'notes': '',
                  },
                  {
                    'id': 'nl_rec_2',
                    'status': 'needsAction',
                    'title': 'Code review every Monday and Wednesday',
                    'notes': '#work @19:30',
                  },
                ],
              }),
              200,
            );
          }
          return http.Response('{}', 200);
        });

        final service = GoogleTasksSyncService(
          db: db,
          taskRepository: repo,
          reminderSyncCoordinator: reminders,
          httpClient: mockHttp,
          authHeadersLoader: ({required bool interactive}) async =>
              const {'Authorization': 'Bearer fake-token'},
          isSignedInReader: () => true,
        );

        final count = await service.pullFromGoogleTasks();
        expect(count, 2);

        final row1 = await db.taskDao.getTaskById('gtask_nl_rec_1');
        expect(row1, isNotNull);
        expect(row1!.title, 'Write');
        expect(row1.recurrenceRuleId, isNotNull);
        final rule1 = await db.taskDao.getRuleById(row1.recurrenceRuleId!);
        expect(rule1?.recurrenceType, 'daily');
        final occs1 = await db.taskDao.getOccurrencesForTask(row1.id);
        expect(occs1.length, greaterThan(1));

        final row2 = await db.taskDao.getTaskById('gtask_nl_rec_2');
        expect(row2, isNotNull);
        expect(row2!.title, 'Code review');
        expect(row2.categoryId, 'cat_work');
        expect(row2.dueTime, 19 * 60 + 30);
        expect(row2.recurrenceRuleId, isNotNull);
        final rule2 = await db.taskDao.getRuleById(row2.recurrenceRuleId!);
        expect(rule2?.recurrenceType, 'weekly');
      },
    );
  });

  group('SettingsScreen Google Account & Tasks Sync card', () {
    testWidgets(
      'supports Sign in with Google, manual sync SnackBar, completion toggle, and Sign Out',
      (tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final db = AppDatabase.forTesting(NativeDatabase.memory());

        final fakeAuth = _FakeGoogleAuthClient();
        addTearDown(fakeAuth.dispose);

        final reminders = _StubReminderSyncCoordinator();

        final mockHttp = MockClient((request) async {
          if (request.method == 'GET') {
            return http.Response(
              jsonEncode({
                'items': [
                  {
                    'id': 'ui_1',
                    'status': 'needsAction',
                    'title': 'Morning workout #high',
                  },
                  {
                    'id': 'ui_2',
                    'status': 'needsAction',
                    'title': 'Email mentor',
                  },
                ],
              }),
              200,
            );
          }
          if (request.method == 'PATCH') {
            return http.Response('{}', 200);
          }
          return http.Response('Not found', 404);
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWith((ref) {
                ref.onDispose(db.close);
                return db;
              }),
              googleAuthClientProvider.overrideWithValue(fakeAuth),
              httpClientProvider.overrideWithValue(mockHttp),
              reminderSyncCoordinatorProvider.overrideWithValue(reminders),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const SettingsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open Account category tab inside Settings hub.
        await tester.tap(find.byKey(const ValueKey('settings_tab_account')));
        await tester.pumpAndSettle();

        expect(find.text('Not signed in'), findsOneWidget);
        expect(find.text('Sign in with Google'), findsOneWidget);

        // Tap Sign in with Google.
        await tester.tap(find.text('Sign in with Google'));
        await tester.pumpAndSettle();

        expect(fakeAuth.signInCalls, 1);
        expect(find.text('Alex Mercer'), findsOneWidget);
        expect(find.text('alex@example.com'), findsOneWidget);
        expect(find.text('Sync Google Tasks Now'), findsOneWidget);

        // Toggle "Mark synced tasks completed" off & confirm persistence.
        final toggleFinder = find.text('Mark synced tasks completed');
        await tester.scrollUntilVisible(
          toggleFinder,
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(toggleFinder);
        await tester.pumpAndSettle();

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool(kGoogleTasksMarkCompletedPrefKey), isFalse);

        // Trigger manual sync and verify SnackBar feedback.
        await tester.ensureVisible(find.text('Sync Google Tasks Now'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sync Google Tasks Now'));
        await tester.pumpAndSettle();

        expect(
          find.text('Synced 2 task(s) from Google Tasks'),
          findsOneWidget,
        );
        expect(await db.taskDao.getTaskById('gtask_ui_1'), isNotNull);
        expect(await db.taskDao.getTaskById('gtask_ui_2'), isNotNull);

        // Log out via confirmation dialog returns card cleanly to signed-out UI.
        await tester.ensureVisible(
          find.byKey(const ValueKey('settings_logout_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('settings_logout_button')));
        await tester.pumpAndSettle();
        expect(find.text('Log out of Flow Mode?'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Log Out'));
        await tester.pumpAndSettle();

        expect(fakeAuth.signOutCalls, 1);
        expect(prefs.getBool(kOfflineModeAcknowledgedPrefKey), isNull);
        await tester.scrollUntilVisible(
          find.text('Not signed in'),
          -150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Not signed in'), findsOneWidget);
        expect(find.text('Sign in with Google'), findsOneWidget);

        // Open Gemini AI Task Logging Guide and verify Clipboard copy + cheat-sheet.
        String? copiedClipboardText;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            final args = call.arguments as Map<dynamic, dynamic>;
            copiedClipboardText = args['text'] as String?;
          }
          return null;
        });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        await tester.ensureVisible(find.text('Gemini AI Task Logging Guide'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Gemini AI Task Logging Guide'));
        await tester.pumpAndSettle();

        expect(find.text('Log Tasks with Gemini'), findsOneWidget);
        expect(find.text('Repeat Daily'), findsOneWidget);
        expect(find.text('@daily'), findsOneWidget);
        expect(
          find.textContaining('Write STM32 driver'),
          findsOneWidget,
        );

        await tester.ensureVisible(find.text('Copy Gemini Instruction'));
        await tester.tap(find.text('Copy Gemini Instruction'));
        await tester.pumpAndSettle();

        expect(copiedClipboardText, kGeminiSavedInfoInstruction);
        expect(
          find.text('Copied! Paste into Gemini Saved Info'),
          findsWidgets,
        );

        // Drain Drift stream query disposal timers cleanly.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(Duration.zero);
      },
    );
  });

  group('GoogleSignInGateScreen & Floating Notification Panel UI', () {
    testWidgets(
      'keeps plain background during initialization, transitions to TodayScreen via Continue Offline, and matches floating notification panel to tab bar',
      (tester) async {
        final previousSplashSkip = AnimatedSplashScreen.skipInTests;
        final previousGateSkip = GoogleSignInGateScreen.skipInTests;
        AnimatedSplashScreen.skipInTests = true;
        GoogleSignInGateScreen.skipInTests = false;
        addTearDown(() {
          AnimatedSplashScreen.skipInTests = previousSplashSkip;
          GoogleSignInGateScreen.skipInTests = previousGateSkip;
        });

        SharedPreferences.setMockInitialValues(<String, Object>{});
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        final authGateCompleter = Completer<void>();
        final fakeAuth = _FakeGoogleAuthClient()
          ..lightweightGate = authGateCompleter;
        addTearDown(fakeAuth.dispose);

        final emptyHttp = MockClient((_) async => http.Response('{"items":[]}', 200));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWith((ref) {
                ref.onDispose(db.close);
                return db;
              }),
              googleAuthClientProvider.overrideWithValue(fakeAuth),
              httpClientProvider.overrideWithValue(emptyHttp),
            ],
            child: const FlowModeApp(),
          ),
        );

        // Advance past splash into Today route while silent auth is still initializing.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.byType(GoogleSignInGateScreen), findsOneWidget);
        expect(find.byType(TodayScreen), findsNothing);
        expect(find.text('Continue with Google'), findsNothing);

        // Complete silent initialization: gate displays minimalist sign-in actions with no Today behind it.
        authGateCompleter.complete();
        await tester.pumpAndSettle();

        expect(
          find.text('Sync your tasks effortlessly across devices'),
          findsOneWidget,
        );
        expect(find.text('Continue with Google'), findsOneWidget);
        expect(find.text('Continue Offline'), findsOneWidget);
        expect(find.byType(TodayScreen), findsNothing);

        // Acknowledge offline mode -> AnimatedSwitcher + TodayScreen entrance.
        await tester.tap(find.text('Continue Offline'));
        await tester.pumpAndSettle();

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool(kOfflineModeAcknowledgedPrefKey), isTrue);
        expect(find.byType(GoogleSignInGateScreen), findsNothing);
        expect(find.byType(TodayScreen), findsOneWidget);

        // Open notifications panel and verify floating container geometry above floating tab bar.
        await tester.tap(find.byIcon(Icons.notifications_none_rounded));
        await tester.pumpAndSettle();

        final panelFinder = find.byKey(
          const ValueKey('floating_notifications_panel'),
        );
        expect(panelFinder, findsOneWidget);

        final panelContainer = tester.widget<Container>(panelFinder);
        final panelDecoration = panelContainer.decoration! as BoxDecoration;
        expect(panelDecoration.borderRadius, FloatingSurfaceStyle.borderRadius);

        final panelRect = tester.getRect(panelFinder);
        final navBarRect = tester.getRect(find.byType(NavigationBar));
        final screenSize = tester.view.physicalSize / tester.view.devicePixelRatio;

        expect(
          panelRect.left,
          greaterThanOrEqualTo(FloatingSurfaceStyle.horizontalMargin - 0.1),
        );
        expect(
          screenSize.width - panelRect.right,
          greaterThanOrEqualTo(FloatingSurfaceStyle.horizontalMargin - 0.1),
        );
        // Clean gap (~10px) above floating tab bar without sticking to it.
        expect(navBarRect.top - panelRect.bottom, greaterThanOrEqualTo(9.0));

        // Tap outside barrier dismisses cleanly.
        await tester.tapAt(const Offset(20, 80));
        await tester.pumpAndSettle();
        expect(panelFinder, findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(Duration.zero);
      },
    );

    testWidgets(
      'Settings customization updates ThemeMode & AccentPreset in AppTheme and Log Out transitions back to GoogleSignInGateScreen',
      (tester) async {
        final previousSplashSkip = AnimatedSplashScreen.skipInTests;
        final previousGateSkip = GoogleSignInGateScreen.skipInTests;
        AnimatedSplashScreen.skipInTests = true;
        GoogleSignInGateScreen.skipInTests = false;
        addTearDown(() {
          AnimatedSplashScreen.skipInTests = previousSplashSkip;
          GoogleSignInGateScreen.skipInTests = previousGateSkip;
        });

        SharedPreferences.setMockInitialValues(<String, Object>{
          kOfflineModeAcknowledgedPrefKey: true,
        });
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        const signedInUser = GoogleUserSummary(
          id: 'u_settings',
          email: 'karthik@flow.app',
          displayName: 'Karthik',
        );
        final fakeAuth = _FakeGoogleAuthClient(
          interactiveUser: signedInUser,
        )..restoredUser = signedInUser;
        addTearDown(fakeAuth.dispose);

        final emptyHttp =
            MockClient((_) async => http.Response('{"items":[]}', 200));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWith((ref) {
                ref.onDispose(db.close);
                return db;
              }),
              googleAuthClientProvider.overrideWithValue(fakeAuth),
              httpClientProvider.overrideWithValue(emptyHttp),
            ],
            child: const FlowModeApp(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(TodayScreen), findsOneWidget);

        // Navigate to Settings hub, verify all 5 stacked category tabs & default terracotta accent.
        await tester.tap(find.text('Settings'));
        await tester.pumpAndSettle();
        expect(find.byType(SettingsScreen), findsOneWidget);
        expect(find.byKey(const ValueKey('settings_tab_account')), findsOneWidget);
        expect(find.byKey(const ValueKey('settings_tab_appearance')), findsOneWidget);
        expect(find.byKey(const ValueKey('settings_tab_tasks_focus')), findsOneWidget);
        expect(find.byKey(const ValueKey('settings_tab_backup')), findsOneWidget);
        expect(find.byKey(const ValueKey('settings_tab_about')), findsOneWidget);

        final container = ProviderScope.containerOf(
          tester.element(find.byType(SettingsScreen)),
        );
        expect(
          container.read(appPreferencesProvider).accentPreset,
          AppAccentPreset.terracotta,
        );

        // Tap Appearance category tab to open dedicated Appearance sub-view.
        await tester.tap(find.byKey(const ValueKey('settings_tab_appearance')));
        await tester.pumpAndSettle();

        // Selecting Monochrome in Light Mode produces dark onPrimary contrast (no white-on-white).
        final lightChip = find.byKey(const ValueKey('theme_option_light'));
        await tester.ensureVisible(lightChip);
        await tester.pumpAndSettle();
        await tester.tap(lightChip);
        await tester.pumpAndSettle();

        final monoSwatch = find.byKey(const ValueKey('accent_swatch_monochrome'));
        await tester.ensureVisible(monoSwatch);
        await tester.pumpAndSettle();
        await tester.tap(monoSwatch);
        await tester.pumpAndSettle();

        final monoLightTheme = Theme.of(
          tester.element(find.byType(SettingsScreen)),
        );
        expect(
          ThemeData.estimateBrightnessForColor(
            monoLightTheme.colorScheme.onPrimary,
          ),
          Brightness.dark,
        );

        // Switch Theme to Dark and Accent Color to Cobalt -> AppTheme rebuilds.
        final darkChip = find.byKey(const ValueKey('theme_option_dark'));
        await tester.ensureVisible(darkChip);
        await tester.pumpAndSettle();
        await tester.tap(darkChip);
        await tester.pumpAndSettle();

        final cobaltSwatch = find.byKey(const ValueKey('accent_swatch_cobalt'));
        await tester.ensureVisible(cobaltSwatch);
        await tester.pumpAndSettle();
        await tester.tap(cobaltSwatch);
        await tester.pumpAndSettle();

        final settingsTheme = Theme.of(
          tester.element(find.byType(SettingsScreen)),
        );
        expect(settingsTheme.brightness, Brightness.dark);
        expect(
          settingsTheme.colorScheme.primary,
          AppAccentPreset.cobalt.darkAccent,
        );

        final appPrefs = container.read(appPreferencesProvider);
        expect(appPrefs.themeMode, ThemeMode.dark);
        expect(appPrefs.accentPreset, AppAccentPreset.cobalt);

        // Back button returns cleanly to stacked Settings hub, and hardware back pops sub-sections.
        await tester.tap(find.byKey(const ValueKey('settings_back_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('settings_tab_account')), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('settings_tab_about')));
        await tester.pumpAndSettle();
        expect(find.text('Architecture'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('settings_tab_account')), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('settings_tab_account')));
        await tester.pumpAndSettle();

        // Tap Log Out -> confirmation dialog -> clears offline flag & shows Sign-In Gate.
        final logoutBtn = find.byKey(const ValueKey('settings_logout_button'));
        await tester.ensureVisible(logoutBtn);
        await tester.pumpAndSettle();
        await tester.tap(logoutBtn);
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(FilledButton, 'Log Out'));
        await tester.pumpAndSettle();

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool(kOfflineModeAcknowledgedPrefKey), isNull);
        expect(fakeAuth.signOutCalls, 1);
        expect(find.byType(GoogleSignInGateScreen), findsOneWidget);
        expect(find.text('Continue with Google'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(Duration.zero);
      },
    );
  });
}
