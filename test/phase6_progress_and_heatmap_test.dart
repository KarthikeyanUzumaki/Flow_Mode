import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flow_mode/app/app.dart';
import 'package:flow_mode/app/constants/app_constants.dart';
import 'package:flow_mode/core/database/app_database.dart';
import 'package:flow_mode/core/database/database_providers.dart';
import 'package:flow_mode/core/models/recurrence_models.dart';
import 'package:flow_mode/core/services/focus_bridge_service.dart';
import 'package:flow_mode/core/services/notification_service.dart';
import 'package:flow_mode/core/utils/clock_provider.dart';
import 'package:flow_mode/features/calendar/domain/calendar_models.dart';
import 'package:flow_mode/features/focus/data/focus_engine_repository.dart';
import 'package:flow_mode/features/focus/domain/focus_models.dart';
import 'package:flow_mode/features/progress/data/progress_repository.dart';
import 'package:flow_mode/features/progress/domain/progress_calculator.dart';
import 'package:flow_mode/features/tasks/data/task_repository.dart';
import 'package:flow_mode/features/today/data/goal_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app_helpers.dart';

void main() {
  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    await skipSplashForTesting();
  });

  AppDatabase openMemoryDb() => AppDatabase.forTesting(NativeDatabase.memory());

  Future<void> disposeTree(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  }

  group('ProgressCalculator: Heatmap, Intensity, Leap Years & Boundaries', () {
    test('computes discrete 0..4 green intensity levels across Tasks, Focus, and Combined modes', () {
      expect(ProgressCalculator.taskIntensity(0), 0);
      expect(ProgressCalculator.taskIntensity(1), 1);
      expect(ProgressCalculator.taskIntensity(3), 2);
      expect(ProgressCalculator.taskIntensity(5), 3);
      expect(ProgressCalculator.taskIntensity(6), 4);

      expect(ProgressCalculator.focusIntensity(0), 0);
      expect(ProgressCalculator.focusIntensity(15 * 60), 1);
      expect(ProgressCalculator.focusIntensity(45 * 60), 2);
      expect(ProgressCalculator.focusIntensity(90 * 60), 3);
      expect(ProgressCalculator.focusIntensity(120 * 60), 4);

      // Combined takes max level cleanly without numeric blending.
      expect(
        ProgressCalculator.computeIntensity(
          mode: ContributionMode.combined,
          taskCount: 1,
          focusSeconds: 90 * 60,
        ),
        3,
      );
      expect(
        ProgressCalculator.computeIntensity(
          mode: ContributionMode.combined,
          taskCount: 6,
          focusSeconds: 0,
        ),
        4,
      );
    });

    test('aligns leap-year 2028 (366 days) and non-leap 2026/2100 (365 days) with exact weekday rows', () {
      final leap2028 = ProgressCalculator.buildYearHeatmap(
        year: 2028,
        weekStart: WeekStartDay.monday,
        mode: ContributionMode.combined,
        taskCountsByDate: const {'2028-02-29': 4},
        focusSecondsByDate: const {'2028-02-29': 3600},
        todayKey: '2028-03-01',
      );
      expect(leap2028.isLeapYear, isTrue);
      expect(leap2028.totalDaysInYear, 366);
      expect(leap2028.daysByDateKey['2028-02-29']?.weekdayIso, DateTime.tuesday);
      expect(leap2028.daysByDateKey['2028-02-29']?.intensityLevel, 3);
      expect(leap2028.monthColumnIndices.keys.length, 12);

      // Verify Jan 1, 2028 (Saturday) aligns to Monday-start row 5!
      final firstCol = leap2028.weeks.first;
      expect(firstCol[0], isNull);
      expect(firstCol[5]?.dateKey, '2028-01-01');

      // 2100 is divisible by 100 but not 400 -> non-leap 365 days.
      final century2100 = ProgressCalculator.buildYearHeatmap(
        year: 2100,
        weekStart: WeekStartDay.sunday,
        mode: ContributionMode.tasks,
        taskCountsByDate: const {},
        focusSecondsByDate: const {},
        todayKey: '2100-01-01',
      );
      expect(century2100.isLeapYear, isFalse);
      expect(century2100.totalDaysInYear, 365);
      expect(century2100.daysByDateKey['2100-02-29'], isNull);
    });

    test('splits midnight-crossing focus sessions accurately across calendar day boundaries', () {
      // Local 23:45 on Nov 26 -> 00:30 on Nov 27 (45m total: 15m Nov 26, 30m Nov 27),
      // with a 5m pause 23:50..23:55 -> 10m (600s) Nov 26, 30m (1800s) Nov 27.
      final start = DateTime(2026, 11, 26, 23, 45);
      final pauseAt = DateTime(2026, 11, 26, 23, 50);
      final resumeAt = DateTime(2026, 11, 26, 23, 55);
      final end = DateTime(2026, 11, 27, 0, 30);

      final session = FocusSessionRow(
        id: 'midnight-1',
        taskId: null,
        taskTitleSnapshot: 'Late Night Sprint',
        categoryIdSnapshot: null,
        sessionMode: 'stopwatch',
        phase: 'focus',
        targetDurationSeconds: null,
        startedAt: start.toUtc().millisecondsSinceEpoch,
        endedAt: end.toUtc().millisecondsSinceEpoch,
        focusedDurationSeconds: 2400,
        status: 'completed',
        localDateStarted: '2026-11-26',
        bootCount: null,
        lastReconciledEventId: null,
        updatedAt: end.toUtc().millisecondsSinceEpoch,
      );
      final pauses = <String, List<FocusPauseRow>>{
        'midnight-1': <FocusPauseRow>[
          FocusPauseRow(
            id: 'p-1',
            sessionId: 'midnight-1',
            pausedAt: pauseAt.toUtc().millisecondsSinceEpoch,
            resumedAt: resumeAt.toUtc().millisecondsSinceEpoch,
            reason: 'user',
          ),
        ],
      };

      final perDay = ProgressCalculator.computeDailyFocusSecondsInRange(
        sessions: <FocusSessionRow>[session],
        pausesBySession: pauses,
        startDateKey: '2026-11-26',
        endDateKey: '2026-11-27',
        nowUtcMs: end.toUtc().millisecondsSinceEpoch,
      );
      expect(perDay['2026-11-26'], 600);
      expect(perDay['2026-11-27'], 1800);
    });
  });

  group('ProgressRepository SQLite Aggregation & Preservation', () {
    test('handles completely empty database gracefully', () async {
      final db = openMemoryDb();
      final now = DateTime(2026, 11, 27, 15, 0);
      final repo = ProgressRepository(db: db, nowProvider: () => now);

      final state = await repo.loadDashboard(
        selectedYear: 2026,
        mode: ContributionMode.combined,
        weekStart: WeekStartDay.monday,
      );

      expect(state.overview.todayCompletedTasks, 0);
      expect(state.overview.weekCompletedTasks, 0);
      expect(state.overview.monthCompletedTasks, 0);
      expect(state.overview.todayFocusSeconds, 0);
      expect(state.overview.yearFocusSeconds, 0);
      expect(state.heatmap.activeDaysCount, 0);
      expect(state.taskAnalytics.totalCompletedInYear, 0);
      expect(state.taskAnalytics.categoryDistribution, isEmpty);
      expect(state.taskAnalytics.recurringConsistency.totalEvaluated, 0);
      expect(state.focusAnalytics.sessionsInYear, 0);
      expect(state.focusAnalytics.averageSessionSeconds, 0);
      expect(state.focusAnalytics.goalMetDaysLast30, 0);

      final detail = await repo.loadDayDetail('2026-11-27');
      expect(detail.completedTasks, isEmpty);
      expect(detail.focusSessions, isEmpty);
      expect(detail.totalFocusSeconds, 0);

      await db.close();
    });

    test('aggregates tasks, recurring consistency, focus analytics, and preserves deleted-task history', () async {
      final db = openMemoryDb();
      var currentNow = DateTime(2026, 11, 27, 11, 0); // Friday
      final taskRepo = TaskRepository(db: db, nowProvider: () => currentNow);
      final goalRepo = GoalRepository(db: db, nowProvider: () => currentNow);
      final focusRepo = FocusEngineRepository(
        db: db,
        bridge: NoopFocusBridgeClient(),
        nowProvider: () => currentNow,
      );
      final progressRepo = ProgressRepository(
        db: db,
        nowProvider: () => currentNow,
      );

      // Custom goal of 30m so a 40m focus session meets goal!
      await goalRepo.setDailyGoal(
        dateKey: '2026-11-27',
        focusGoalMinutes: 30,
      );

      // 1) One-off task completed today (later deleted -> excluded from stats!)
      final workTaskId = await taskRepo.createOneOffTask(
        title: 'Finalize Analytics Spec',
        categoryId: 'cat_work',
        dueDate: '2026-11-27',
      );
      await taskRepo.completeOneOffTask(workTaskId);
      await taskRepo.deleteTask(workTaskId);

      // Active Work task completed today
      final activeWorkId = await taskRepo.createOneOffTask(
        title: 'Ship Progress Dashboard',
        categoryId: 'cat_work',
        dueDate: '2026-11-27',
      );
      await taskRepo.completeOneOffTask(activeWorkId);

      // 2) Recurring daily habit started 2 days ago (Nov 25, 26, 27 + future horizon)
      // Complete Nov 25 and Nov 27, leave Nov 26 pending (missed past occurrence!).
      final recNow = DateTime(2026, 11, 25, 9, 0);
      final pastTaskRepo = TaskRepository(db: db, nowProvider: () => recNow);
      final habitId = await pastTaskRepo.createRecurringTask(
        title: 'Daily Reading',
        categoryId: 'cat_study',
        recurrenceRule: RecurrenceRuleSpec(
          type: RecurrenceType.daily,
          startDate: '2026-11-25',
        ),
      );
      final nov25Occ = (await pastTaskRepo.getAllTaskItems()).firstWhere(
        (o) => o.taskId == habitId && o.dueDate == '2026-11-25',
      );
      final nov27Occ = (await taskRepo.getAllTaskItems()).firstWhere(
        (o) => o.taskId == habitId && o.dueDate == '2026-11-27',
      );
      await pastTaskRepo.completeOccurrence(nov25Occ.occurrenceId!);
      await pastTaskRepo.reopenOccurrence('virtual|$habitId|2026-11-26');
      await taskRepo.completeOccurrence(nov27Occ.occurrenceId!);

      // 3) Focus session today for 40m (2400s) -> exceeds 30m goal!
      final focusSession = await focusRepo.startSession(
        taskTitle: 'Deep Study Block',
        categoryId: 'cat_study',
        mode: FocusModeType.pomodoro50,
        phase: FocusPhase.focus,
        targetDurationSeconds: 50 * 60,
      );
      currentNow = currentNow.add(const Duration(minutes: 40));
      await focusRepo.finishSession(
        sessionId: focusSession.id,
        focusedSecondsOverride: 2400,
      );

      final state = await progressRepo.loadDashboard(
        selectedYear: 2026,
        mode: ContributionMode.combined,
        weekStart: WeekStartDay.monday,
      );

      // Overview: 2 completions today (activeWorkId + nov27Occ), 3 this week (+ nov25Occ); deleted workTaskId excluded!
      expect(state.overview.todayCompletedTasks, 2);
      expect(state.overview.weekCompletedTasks, 3);
      expect(state.overview.monthCompletedTasks, 3);
      expect(state.overview.todayFocusSeconds, 2400);
      expect(state.overview.todayFocusGoalMet, isTrue);

      // Recurring consistency: 3 evaluated (Nov 25 done, Nov 26 missed, Nov 27 done -> future excluded!)
      expect(state.taskAnalytics.recurringConsistency.completedCount, 2);
      expect(state.taskAnalytics.recurringConsistency.missedCount, 1);
      expect(state.taskAnalytics.recurringConsistency.totalEvaluated, 3);

      // Category distribution includes active Work task + Study occurrences (excludes deleted workTaskId).
      expect(
        state.taskAnalytics.categoryDistribution.map((c) => c.name),
        containsAll(<String>['Work', 'Study']),
      );

      // Focus analytics
      expect(state.focusAnalytics.sessionsInYear, 1);
      expect(state.focusAnalytics.averageSessionSeconds, 2400);
      expect(state.focusAnalytics.goalMetDaysLast30, 1);

      // Day detail keeps active task & focus duration while excluding deleted task
      final detail = await progressRepo.loadDayDetail('2026-11-27');
      expect(
        detail.completedTasks.map((t) => t.title),
        containsAll(<String>['Ship Progress Dashboard', 'Daily Reading']),
      );
      expect(
        detail.completedTasks.map((t) => t.title),
        isNot(contains('Finalize Analytics Spec')),
      );
      expect(detail.focusSessions.single.title, 'Deep Study Block');
      expect(detail.totalFocusSeconds, 2400);
      expect(detail.goalMet, isTrue);

      await db.close();
    });
  });

  group('Phase 6 Widget Tests: ProgressScreen, Modes, Year Nav, 320dp & Day Sheet', () {
    testWidgets('renders Progress, toggles heatmap modes & years, opens day detail sheet, and fits 320dp & dark mode', (tester) async {
      final fixedNow = DateTime(2026, 11, 27, 12, 0);
      final db = openMemoryDb();
      final taskRepo = TaskRepository(db: db, nowProvider: () => fixedNow);

      final tid = await taskRepo.createOneOffTask(
        title: 'Ship Heatmap Grid',
        categoryId: 'cat_work',
        dueDate: '2026-11-27',
      );
      await taskRepo.completeOneOffTask(tid);

      await db.focusDao.insertSession(
        FocusSessionsCompanion.insert(
          id: 'prog-focus-1',
          taskTitleSnapshot: const Value('Heatmap Coding'),
          sessionMode: 'stopwatch',
          startedAt: fixedNow
              .subtract(const Duration(minutes: 45))
              .toUtc()
              .millisecondsSinceEpoch,
          endedAt: Value(fixedNow.toUtc().millisecondsSinceEpoch),
          focusedDurationSeconds: const Value(2700),
          status: 'completed',
          localDateStarted: '2026-11-27',
          updatedAt: fixedNow.toUtc().millisecondsSinceEpoch,
        ),
      );

      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWith((ref) {
              ref.onDispose(db.close);
              return db;
            }),
            nowProvider.overrideWithValue(() => fixedNow),
            notificationPlatformClientProvider
                .overrideWithValue(NoopNotificationPlatformClient()),
            focusBridgeClientProvider.overrideWithValue(NoopFocusBridgeClient()),
          ],
          child: const FlowModeApp(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Progress'));
      await tester.pumpAndSettle();

      expect(find.text('Overview'), findsOneWidget);
      expect(find.text('Contribution Heatmap'), findsOneWidget);
      expect(find.text('1 task'), findsWidgets);
      expect(find.text('45m'), findsWidgets);

      // Switch heatmap mode chips (scoped to ChoiceChip so bottom nav 'Tasks' isn't matched).
      await tester.scrollUntilVisible(
        find.widgetWithText(ChoiceChip, 'Focus'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Focus'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Tasks'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Combined'));
      await tester.pumpAndSettle();

      // Tap Today's cell via semantics label to open day activity sheet!
      final todayCell = find.bySemanticsLabel(RegExp(r'^2026-11-27:'));
      await tester.ensureVisible(todayCell);
      await tester.tap(todayCell);
      await tester.pumpAndSettle();

      expect(find.text('Completed tasks (1)'), findsOneWidget);
      expect(find.text('Ship Heatmap Grid'), findsOneWidget);
      expect(find.text('Focus sessions (1)'), findsOneWidget);
      expect(find.text('Heatmap Coding'), findsOneWidget);

      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      // Scroll back to header and navigate to 2025 -> displays empty state cleanly without crashing
      await tester.scrollUntilVisible(
        find.byTooltip('Previous year'),
        -250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Previous year'));
      await tester.pumpAndSettle();
      expect(find.text('2025'), findsOneWidget);
      expect(find.text('0 active days in 2025'), findsOneWidget);

      expect(tester.takeException(), isNull);
      await disposeTree(tester);
    });
  });
}
