import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flow_mode/app/app.dart';
import 'package:flow_mode/app/constants/app_constants.dart';
import 'package:flow_mode/core/database/app_database.dart';
import 'package:flow_mode/core/database/database_providers.dart';
import 'package:flow_mode/core/models/recurrence_models.dart';
import 'package:flow_mode/core/utils/clock_provider.dart';
import 'package:flow_mode/core/utils/date_time_utils.dart';
import 'package:flow_mode/core/utils/format_utils.dart';
import 'package:flow_mode/features/focus/data/focus_stats_repository.dart';
import 'package:flow_mode/features/settings/presentation/theme_controller.dart';
import 'package:flow_mode/features/tasks/data/task_repository.dart';
import 'package:flow_mode/features/tasks/domain/task_models.dart';
import 'package:flow_mode/features/tasks/presentation/tasks_providers.dart';
import 'package:flow_mode/features/today/data/goal_repository.dart';
import 'package:flow_mode/features/today/presentation/today_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'helpers/test_app_helpers.dart';

void main() {
  final fixedNow = DateTime(2026, 11, 27, 10, 0);
  const todayKey = '2026-11-27';
  const tomorrowKey = '2026-11-28';

  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    await skipSplashForTesting();
  });

  AppDatabase openMemoryDb() => AppDatabase.forTesting(NativeDatabase.memory());

  Future<void> disposeTree(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  }

  group('Phase 3 unit tests: FocusStats, GoalRepository, FormatUtils, TodayProvider', () {
    test('FocusStatsRepository excludes pauses, ignores breaks/discarded, and splits midnight sessions', () {
      final bounds = DateTimeUtils.localDayBoundsUtcMs(todayKey);
      final dayStart = bounds.startUtcMs;

      final session1Start = dayStart - 30 * 60 * 1000;
      final session1End = dayStart + 60 * 60 * 1000;
      final pauseStart = dayStart + 10 * 60 * 1000;
      final pauseEnd = dayStart + 20 * 60 * 1000;

      final sessions = <FocusSessionRow>[
        FocusSessionRow(
          id: 's1',
          sessionMode: 'stopwatch',
          phase: 'focus',
          startedAt: session1Start,
          endedAt: session1End,
          focusedDurationSeconds: 80 * 60,
          status: 'completed',
          localDateStarted: '2026-11-26',
          updatedAt: session1End,
        ),
        FocusSessionRow(
          id: 's_break',
          sessionMode: 'pomodoro_25_5',
          phase: 'break',
          startedAt: dayStart + 70 * 60 * 1000,
          endedAt: dayStart + 75 * 60 * 1000,
          focusedDurationSeconds: 5 * 60,
          status: 'completed',
          localDateStarted: todayKey,
          updatedAt: dayStart + 75 * 60 * 1000,
        ),
        FocusSessionRow(
          id: 's_discarded',
          sessionMode: 'stopwatch',
          phase: 'focus',
          startedAt: dayStart + 80 * 60 * 1000,
          endedAt: dayStart + 90 * 60 * 1000,
          focusedDurationSeconds: 10 * 60,
          status: 'discarded',
          localDateStarted: todayKey,
          updatedAt: dayStart + 90 * 60 * 1000,
        ),
      ];

      final pausesBySession = <String, List<FocusPauseRow>>{
        's1': [
          FocusPauseRow(
            id: 'p1',
            sessionId: 's1',
            pausedAt: pauseStart,
            resumedAt: pauseEnd,
            reason: 'user',
          ),
        ],
      };

      final todaySeconds = FocusStatsRepository.computeFocusedSecondsInWindow(
        sessions: sessions,
        pausesBySession: pausesBySession,
        windowStartUtcMs: bounds.startUtcMs,
        windowEndUtcMs: bounds.endUtcMs,
        nowUtcMs: dayStart + 120 * 60 * 1000,
      );

      expect(todaySeconds, 50 * 60);
    });

    test('GoalRepository defaults to 180m and persists per-day goals', () async {
      final db = openMemoryDb();
      final repo = GoalRepository(db: db, nowProvider: () => fixedNow);

      final initial = await repo.watchGoalForDate(todayKey).first;
      expect(initial.focusGoalMinutes, 180);
      expect(initial.isCustomForToday, isFalse);

      await repo.setDailyGoal(
        dateKey: todayKey,
        focusGoalMinutes: 120,
        taskGoalCount: 4,
      );

      final updated = await repo.watchGoalForDate(todayKey).first;
      expect(updated.focusGoalMinutes, 120);
      expect(updated.taskGoalCount, 4);
      expect(updated.isCustomForToday, isTrue);

      await db.close();
    });

    test('FormatUtils formats durations, goals, and due labels cleanly', () {
      expect(FormatUtils.formatDurationSummary(0), '0m');
      expect(FormatUtils.formatDurationSummary(2700), '45m');
      expect(FormatUtils.formatDurationSummary(8100), '2h 15m');
      expect(FormatUtils.formatGoalMinutes(180), '3 hours');
      expect(
        FormatUtils.formatTaskDueLabel(
          dueDate: todayKey,
          dueTimeMinutes: 9 * 60 + 30,
          todayKey: todayKey,
        ),
        'Today \u00B7 9:30 AM',
      );
    });

    test('todayDashboardProvider classifies Today, Tomorrow, Pending, High Priority, and hides far future tasks', () async {
      final db = openMemoryDb();
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWith((ref) {
            ref.onDispose(db.close);
            return db;
          }),
          nowProvider.overrideWithValue(() => fixedNow),
        ],
      );
      addTearDown(container.dispose);

      // Keep providers subscribed while loading streams.
      final sub = container.listen(todayDashboardProvider, (_, _) {});
      addTearDown(sub.close);

      final taskRepo = container.read(taskRepositoryProvider);
      await taskRepo.createOneOffTask(
        title: 'Overdue urgent fix',
        dueDate: '2026-11-25',
        priority: TaskPriority.high,
      );
      final todayInProgress = await taskRepo.createOneOffTask(
        title: 'Today design spec',
        dueDate: todayKey,
        priority: TaskPriority.high,
        initialStatus: TaskStatus.inProgress,
      );
      await taskRepo.createOneOffTask(
        title: 'Tomorrow groceries',
        dueDate: tomorrowKey,
        priority: TaskPriority.low,
      );
      await taskRepo.createOneOffTask(
        title: 'Next month trip',
        dueDate: '2026-12-20',
        priority: TaskPriority.medium,
      );

      final nowMs = fixedNow.toUtc().millisecondsSinceEpoch;
      await db.focusDao.insertSession(
        FocusSessionsCompanion.insert(
          id: 'fs_today',
          sessionMode: 'stopwatch',
          startedAt: nowMs - 1800 * 1000,
          endedAt: Value(nowMs),
          focusedDurationSeconds: const Value(1800),
          status: 'completed',
          localDateStarted: todayKey,
          updatedAt: nowMs,
        ),
      );

      await container.read(allTasksProvider.future);
      await container.read(todayGoalProvider.future);
      await container.read(todayFocusSecondsProvider.future);
      await pumpEventQueue();

      final state = container.read(todayDashboardProvider).requireValue;
      expect(state.pendingTasks.map((t) => t.title), ['Overdue urgent fix']);
      expect(state.todayTasks.map((t) => t.taskId), [todayInProgress]);
      expect(state.tomorrowTasks.map((t) => t.title), ['Tomorrow groceries']);
      expect(
        [...state.todayTasks, ...state.tomorrowTasks, ...state.pendingTasks]
            .any((t) => t.title == 'Next month trip'),
        isFalse,
      );
      expect(state.inProgressCount, 1);
      expect(state.totalHighPriorityOpenCount, 2);
      expect(
        state.urgentHighPriorityTasks.first.title,
        'Overdue urgent fix',
      );
      expect(state.todayFocusSeconds, 1800);
      expect(state.remainingFocusSeconds, 180 * 60 - 1800);
    });
  });

  group('Phase 3 widget tests: Today Dashboard & Complete Task Management', () {
    Future<AppDatabase> pumpWithDb(
      WidgetTester tester, {
      AppDatabase? customDb,
      Size size = const Size(412, 915),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final db = customDb ?? openMemoryDb();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWith((ref) {
              ref.onDispose(db.close);
              return db;
            }),
            nowProvider.overrideWithValue(() => fixedNow),
          ],
          child: const FlowModeApp(),
        ),
      );
      await tester.pumpAndSettle();
      return db;
    }

    testWidgets('validates task form, creates, completes, edits, reschedules, and deletes task', (tester) async {
      await pumpWithDb(tester);

      expect(find.text('No tasks for today'), findsOneWidget);

      await tester.tap(find.text('Add Task'));
      await tester.pumpAndSettle();

      // Empty title triggers validation error
      await tester.tap(find.text('Create task'));
      await tester.pumpAndSettle();
      expect(find.text('Please enter a task title.'), findsOneWidget);

      // Create High priority task due today
      await tester.enterText(
        find.widgetWithText(TextField, 'Title'),
        'Review Sprint Docs',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Description (optional)'),
        'Check API contracts',
      );
      await tester.tap(find.text('High').last);
      await tester.tap(find.text('Create task'));
      await tester.pumpAndSettle();

      expect(find.text('Review Sprint Docs'), findsWidgets);

      // Complete via checkbox
      await tester.tap(find.bySemanticsLabel('Mark complete').first);
      await tester.pumpAndSettle();

      // Open Task Detail Sheet via edit action -> Edit title
      await tester.tap(find.byTooltip('Edit task').first);
      await tester.pumpAndSettle();
      expect(find.text('Check API contracts'), findsWidgets);

      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Title'),
        'Review Final Docs',
      );
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(find.text('Review Final Docs'), findsWidgets);

      // Open Task Detail Sheet via edit action -> Reopen, Reschedule to Tomorrow, then Delete
      await tester.tap(find.byTooltip('Edit task').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reopen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reschedule'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tomorrow').last);
      await tester.tap(find.text('Apply schedule'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      // Scroll to Tomorrow's tasks, open detail via edit action, and delete with confirmation
      await tester.scrollUntilVisible(
        find.text('Review Final Docs'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Edit task').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Delete task?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(find.text('Review Final Docs'), findsNothing);
      await disposeTree(tester);
    });

    testWidgets('recurring task completion isolates today occurrence from tomorrow and future occurrences', (tester) async {
      final db = openMemoryDb();
      final repo = TaskRepository(
        db: db,
        nowProvider: () => fixedNow,
        rollingHorizonDays: 7,
      );
      await repo.createRecurringTask(
        title: 'Daily Hydration',
        priority: TaskPriority.medium,
        recurrenceRule: RecurrenceRuleSpec(
          type: RecurrenceType.daily,
          startDate: todayKey,
        ),
      );

      await pumpWithDb(tester, customDb: db);

      // Today's occurrence is visible right away.
      expect(find.text('Daily Hydration'), findsOneWidget);

      // Complete Today's occurrence
      await tester.tap(find.bySemanticsLabel('Mark complete').first);
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Mark incomplete'), findsOneWidget);

      // Scroll down to Tomorrow's tasks section and verify tomorrow's occurrence is still open
      await tester.scrollUntilVisible(
        find.text("Tomorrow's tasks"),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.bySemanticsLabel('Mark complete'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Mark complete'), findsOneWidget);

      await disposeTree(tester);
    });

    testWidgets('Tasks tab supports search, bucket tabs, priority filters, and dark mode on 320px width', (tester) async {
      final db = openMemoryDb();
      final repo = TaskRepository(db: db, nowProvider: () => fixedNow);
      await repo.createOneOffTask(
        title: 'Overdue invoice',
        dueDate: '2026-11-24',
        priority: TaskPriority.high,
        categoryId: 'cat_work',
      );
      await repo.createOneOffTask(
        title: 'Future vacation prep',
        dueDate: '2027-03-10',
        priority: TaskPriority.low,
        categoryId: 'cat_personal',
      );

      await pumpWithDb(
        tester,
        customDb: db,
        size: const Size(320, 640),
      );

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings_tab_appearance')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('theme_option_dark')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('theme_option_dark')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Today'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Overdue invoice'), findsWidgets);
      expect(find.text('Future vacation prep'), findsNothing);

      await tester.tap(find.text('Tasks'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Overdue invoice'), findsOneWidget);
      expect(find.text('Future vacation prep'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'Search tasks or notes...'),
        'vacation',
      );
      await tester.pumpAndSettle();
      expect(find.text('Future vacation prep'), findsOneWidget);
      expect(find.text('Overdue invoice'), findsNothing);

      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      final pendingChip = find.widgetWithText(ChoiceChip, 'Pending');
      await tester.ensureVisible(pendingChip);
      await tester.pumpAndSettle();
      await tester.tap(pendingChip);
      await tester.pumpAndSettle();
      expect(find.text('Overdue invoice'), findsOneWidget);
      expect(find.text('Future vacation prep'), findsNothing);
      expect(tester.takeException(), isNull);

      await disposeTree(tester);
    });

    testWidgets('tasks created in UI persist across simulated app restart', (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final tempDir = await tester.runAsync(
        () => Directory.systemTemp.createTemp('flow_mode_ui_restart_'),
      );
      addTearDown(() async {
        await tester.runAsync(() async {
          if (tempDir != null && await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });
      });
      final dbFile = File(p.join(tempDir!.path, 'ui_restart.sqlite'));

      // Run 1: create task via UI backed by file SQLite
      final db1 = AppDatabase.forTesting(NativeDatabase(dbFile));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWith((ref) {
              ref.onDispose(db1.close);
              return db1;
            }),
            nowProvider.overrideWithValue(() => fixedNow),
          ],
          child: const FlowModeApp(),
        ),
      );
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        if (find.text('Daily progress').evaluate().isNotEmpty) break;
      }
      await tester.pumpAndSettle();

      await tester.tap(find.text('Add Task'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Title'),
        'Persisted UI Task',
      );
      await tester.tap(find.text('Create task'));
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        if (find.text('Persisted UI Task').evaluate().isNotEmpty) break;
      }
      await tester.pumpAndSettle();
      expect(find.text('Persisted UI Task'), findsOneWidget);

      await disposeTree(tester);
      await tester.runAsync(() async {
        await db1.close();
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });

      // Run 2: mount fresh FlowModeApp opening the same SQLite file
      final db2 = AppDatabase.forTesting(NativeDatabase(dbFile));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWith((ref) {
              ref.onDispose(db2.close);
              return db2;
            }),
            nowProvider.overrideWithValue(() => fixedNow),
            themeControllerProvider.overrideWith(() => ThemeController()),
          ],
          child: const FlowModeApp(),
        ),
      );
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        if (find.text('Persisted UI Task').evaluate().isNotEmpty) break;
      }
      await tester.pumpAndSettle();

      expect(find.text('Persisted UI Task'), findsOneWidget);
      await disposeTree(tester);
      await tester.runAsync(() async {
        await db2.close();
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
    });
  });
}
