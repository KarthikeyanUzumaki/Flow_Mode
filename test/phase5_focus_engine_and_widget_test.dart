import 'dart:async';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flow_mode/app/app.dart';
import 'package:flow_mode/app/constants/app_constants.dart';
import 'package:flow_mode/core/database/app_database.dart';
import 'package:flow_mode/core/database/database_providers.dart';
import 'package:flow_mode/core/services/focus_bridge_service.dart';
import 'package:flow_mode/core/services/notification_service.dart';
import 'package:flow_mode/core/utils/clock_provider.dart';
import 'package:flow_mode/features/focus/data/focus_engine_repository.dart';
import 'package:flow_mode/features/focus/data/focus_stats_repository.dart';
import 'package:flow_mode/features/focus/domain/focus_models.dart';
import 'package:flow_mode/features/tasks/data/task_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app_helpers.dart';

class _FakeFocusBridgeClient implements FocusBridgeClient {
  final StreamController<FocusBridgeEvent> _controller =
      StreamController<FocusBridgeEvent>.broadcast();

  NativeActiveSessionSnapshot? activeSession;
  final List<NativeJournalEvent> pendingEvents = <NativeJournalEvent>[];
  int bootCount = 10;
  int acknowledgedMaxSeq = -1;
  String? initialRoute;
  final List<String> calls = <String>[];
  int syncWidgetCount = 0;

  @override
  bool get isSupported => false;

  @override
  Stream<FocusBridgeEvent> get events => _controller.stream;

  void emitEvent(FocusBridgeEvent event) => _controller.add(event);

  @override
  Future<String?> consumeInitialRoute() async {
    final route = initialRoute;
    initialRoute = null;
    return route;
  }

  @override
  Future<NativeFocusSnapshot> getState() async {
    return NativeFocusSnapshot(
      activeSession: activeSession,
      pendingJournalEvents: List<NativeJournalEvent>.from(pendingEvents),
      bootCount: bootCount,
      elapsedRealtimeMs: 50000,
      nowWallUtcMs: DateTime.utc(2026, 11, 27, 10, 0).millisecondsSinceEpoch,
    );
  }

  @override
  Future<NativeActiveSessionSnapshot?> startSession({
    required String sessionId,
    String? taskId,
    String? taskTitle,
    String? categoryId,
    required FocusModeType mode,
    required FocusPhase phase,
    int? targetDurationSeconds,
  }) async {
    calls.add('start:$sessionId');
    activeSession = NativeActiveSessionSnapshot(
      sessionId: sessionId,
      taskId: taskId,
      taskTitle: taskTitle,
      categoryId: categoryId,
      mode: mode,
      phase: phase,
      targetDurationSeconds: targetDurationSeconds,
      status: FocusSessionStatus.running,
      bootCount: bootCount,
      startedAtWallUtcMs:
          DateTime.utc(2026, 11, 27, 10, 0).millisecondsSinceEpoch,
      segmentStartElapsedMs: 1000,
      accumulatedFocusedBeforeSegmentMs: 0,
      lastKnownElapsedMs: 1000,
      lastKnownWallUtcMs:
          DateTime.utc(2026, 11, 27, 10, 0).millisecondsSinceEpoch,
      localDateStarted: '2026-11-27',
      interruptedByReboot: false,
      computedFocusedMs: 0,
    );
    return activeSession;
  }

  @override
  Future<NativeActiveSessionSnapshot?> pauseSession() async {
    calls.add('pause');
    if (activeSession == null) return null;
    activeSession = NativeActiveSessionSnapshot(
      sessionId: activeSession!.sessionId,
      taskId: activeSession!.taskId,
      taskTitle: activeSession!.taskTitle,
      categoryId: activeSession!.categoryId,
      mode: activeSession!.mode,
      phase: activeSession!.phase,
      targetDurationSeconds: activeSession!.targetDurationSeconds,
      status: FocusSessionStatus.paused,
      bootCount: bootCount,
      startedAtWallUtcMs: activeSession!.startedAtWallUtcMs,
      segmentStartElapsedMs: activeSession!.segmentStartElapsedMs,
      accumulatedFocusedBeforeSegmentMs: activeSession!.computedFocusedMs,
      lastKnownElapsedMs: activeSession!.lastKnownElapsedMs,
      lastKnownWallUtcMs: activeSession!.lastKnownWallUtcMs,
      localDateStarted: activeSession!.localDateStarted,
      interruptedByReboot: false,
      computedFocusedMs: activeSession!.computedFocusedMs,
    );
    return activeSession;
  }

  @override
  Future<NativeActiveSessionSnapshot?> resumeSession() async {
    calls.add('resume');
    if (activeSession == null) return null;
    activeSession = NativeActiveSessionSnapshot(
      sessionId: activeSession!.sessionId,
      taskId: activeSession!.taskId,
      taskTitle: activeSession!.taskTitle,
      categoryId: activeSession!.categoryId,
      mode: activeSession!.mode,
      phase: activeSession!.phase,
      targetDurationSeconds: activeSession!.targetDurationSeconds,
      status: FocusSessionStatus.running,
      bootCount: bootCount,
      startedAtWallUtcMs: activeSession!.startedAtWallUtcMs,
      segmentStartElapsedMs: activeSession!.segmentStartElapsedMs,
      accumulatedFocusedBeforeSegmentMs:
          activeSession!.accumulatedFocusedBeforeSegmentMs,
      lastKnownElapsedMs: activeSession!.lastKnownElapsedMs,
      lastKnownWallUtcMs: activeSession!.lastKnownWallUtcMs,
      localDateStarted: activeSession!.localDateStarted,
      interruptedByReboot: false,
      computedFocusedMs: activeSession!.computedFocusedMs,
    );
    return activeSession;
  }

  @override
  Future<void> finishSession({int? focusedDurationSeconds}) async {
    calls.add('finish:$focusedDurationSeconds');
    activeSession = null;
  }

  @override
  Future<void> discardSession() async {
    calls.add('discard');
    activeSession = null;
  }

  @override
  Future<void> syncWidgetConfig({
    String? selectedTaskId,
    String? selectedTaskTitle,
    String? selectedCategoryId,
    required int todayCompletedFocusSeconds,
    required String todayDateKey,
    required FocusModeType defaultMode,
    int? defaultTargetSeconds,
  }) async {
    syncWidgetCount++;
  }

  @override
  Future<void> acknowledgeJournalEvents(int maxSeq) async {
    acknowledgedMaxSeq = maxSeq;
    pendingEvents.removeWhere((e) => e.seq <= maxSeq);
  }

  Future<void> dispose() => _controller.close();
}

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

  group('Focus Engine Repository & Journal Reconciliation', () {
    test('tracks pause/resume intervals accurately and preserves snapshot after task deletion', () async {
      final db = openMemoryDb();
      var currentNow = DateTime(2026, 11, 27, 14, 0, 0);
      final bridge = _FakeFocusBridgeClient();
      final tasks = TaskRepository(db: db, nowProvider: () => currentNow);
      final focusRepo = FocusEngineRepository(
        db: db,
        bridge: bridge,
        nowProvider: () => currentNow,
      );

      final taskId = await tasks.createOneOffTask(
        title: 'Write Focus Engine',
        categoryId: 'cat_work',
        dueDate: '2026-11-27',
      );

      final session = await focusRepo.startSession(
        taskId: taskId,
        taskTitle: 'Write Focus Engine',
        categoryId: 'cat_work',
        mode: FocusModeType.stopwatch,
        phase: FocusPhase.focus,
      );
      expect(bridge.calls, ['start:${session.id}']);

      // Focus 10m
      currentNow = currentNow.add(const Duration(minutes: 10));
      await focusRepo.pauseSession(sessionId: session.id);

      // Paused 30m (must NOT count toward focus time)
      currentNow = currentNow.add(const Duration(minutes: 30));
      await focusRepo.resumeSession(sessionId: session.id);

      // Focus another 5m -> total 15m (900s)
      currentNow = currentNow.add(const Duration(minutes: 5));
      final completed = await focusRepo.finishSession(sessionId: session.id);

      expect(completed, isNotNull);
      expect(completed!.status, 'completed');
      expect(completed.focusedDurationSeconds, 900);

      // FocusStatsRepository must agree (15m = 900s).
      final statsRepo = FocusStatsRepository(
        db: db,
        nowProvider: () => currentNow,
      );
      final todaySec =
          await statsRepo.watchFocusedSecondsForDate('2026-11-27').first;
      expect(todaySec, 900);

      // ActivityRecord inserted for focus_completed.
      final activities = await db.activityDao.getAllActivityRecords();
      final focusActs =
          activities.where((a) => a.activityType == 'focus_completed').toList();
      expect(focusActs.length, 1);
      expect(focusActs.single.relatedRecordId, session.id);
      expect(focusActs.single.durationSeconds, 900);

      // Soft-deleting the linked task preserves both the deleted parent row's
      // FK reference AND the session's immutable snapshot columns.
      await tasks.deleteTask(taskId);
      final afterDelete = await db.focusDao.getSessionById(session.id);
      expect(afterDelete, isNotNull);
      expect(afterDelete!.taskTitleSnapshot, 'Write Focus Engine');
      expect(afterDelete.categoryIdSnapshot, 'cat_work');
      final deletedRow = await db.taskDao.getTaskById(taskId);
      expect(deletedRow, isNotNull);
      expect(deletedRow!.deletedAt, isNotNull);

      await bridge.dispose();
      await db.close();
    });

    test('reconciles widget outbox events idempotently without duplicate records', () async {
      final db = openMemoryDb();
      final now = DateTime(2026, 11, 27, 16, 0, 0);
      final bridge = _FakeFocusBridgeClient();
      final focusRepo = FocusEngineRepository(
        db: db,
        bridge: bridge,
        nowProvider: () => now,
      );

      final t0 = DateTime.utc(2026, 11, 27, 10, 0, 0).millisecondsSinceEpoch;
      final events = <NativeJournalEvent>[
        NativeJournalEvent(
          seq: 1,
          eventId: 'evt-1',
          sessionId: 'sess-widget-1',
          type: 'start',
          wallUtcMs: t0,
          elapsedMs: 1000,
          bootCount: 10,
          taskId: 'deleted-or-missing-task',
          taskTitleSnapshot: 'Widget Deep Work',
          categoryIdSnapshot: 'cat_work',
          mode: FocusModeType.pomodoro25,
          phase: FocusPhase.focus,
          targetDurationSeconds: 1500,
          focusedDurationSeconds: 0,
          reason: 'user',
          localDateStarted: '2026-11-27',
        ),
        NativeJournalEvent(
          seq: 2,
          eventId: 'evt-2',
          sessionId: 'sess-widget-1',
          type: 'pause',
          wallUtcMs: t0 + 300 * 1000,
          elapsedMs: 301000,
          bootCount: 10,
          taskId: null,
          taskTitleSnapshot: 'Widget Deep Work',
          categoryIdSnapshot: 'cat_work',
          mode: FocusModeType.pomodoro25,
          phase: FocusPhase.focus,
          targetDurationSeconds: 1500,
          focusedDurationSeconds: 300,
          reason: 'user',
          localDateStarted: '2026-11-27',
        ),
        NativeJournalEvent(
          seq: 3,
          eventId: 'evt-3',
          sessionId: 'sess-widget-1',
          type: 'resume',
          wallUtcMs: t0 + 600 * 1000,
          elapsedMs: 601000,
          bootCount: 10,
          taskId: null,
          taskTitleSnapshot: 'Widget Deep Work',
          categoryIdSnapshot: 'cat_work',
          mode: FocusModeType.pomodoro25,
          phase: FocusPhase.focus,
          targetDurationSeconds: 1500,
          focusedDurationSeconds: 300,
          reason: 'user',
          localDateStarted: '2026-11-27',
        ),
        NativeJournalEvent(
          seq: 4,
          eventId: 'evt-4',
          sessionId: 'sess-widget-1',
          type: 'finish',
          wallUtcMs: t0 + 1800 * 1000,
          elapsedMs: 1801000,
          bootCount: 10,
          taskId: null,
          taskTitleSnapshot: 'Widget Deep Work',
          categoryIdSnapshot: 'cat_work',
          mode: FocusModeType.pomodoro25,
          phase: FocusPhase.focus,
          targetDurationSeconds: 1500,
          focusedDurationSeconds: 1500,
          reason: 'user',
          localDateStarted: '2026-11-27',
        ),
      ];
      bridge.pendingEvents.addAll(events);

      final appliedFirst = await focusRepo.reconcileJournalEvents(events);
      expect(appliedFirst, 4);
      expect(bridge.acknowledgedMaxSeq, 4);
      expect(bridge.pendingEvents, isEmpty);

      // Replaying the exact same events must be an idempotent no-op.
      final appliedSecond = await focusRepo.reconcileJournalEvents(events);
      expect(appliedSecond, 0);

      final row = await db.focusDao.getSessionById('sess-widget-1');
      expect(row, isNotNull);
      expect(row!.status, 'completed');
      expect(row.taskId, isNull); // Safely nullified missing FK while keeping snapshot.
      expect(row.taskTitleSnapshot, 'Widget Deep Work');
      expect(row.focusedDurationSeconds, 1500);

      final pauses = await db.focusDao.getPausesForSession('sess-widget-1');
      expect(pauses.length, 1);
      expect(pauses.single.resumedAt, t0 + 600 * 1000);

      final activities = await db.activityDao.getAllActivityRecords();
      expect(activities.where((a) => a.relatedRecordId == 'sess-widget-1').length, 1);

      await bridge.dispose();
      await db.close();
    });

    test('recovers interrupted running session on reboot without counting powered-off time', () async {
      final db = openMemoryDb();
      final checkpointAt = DateTime.utc(2026, 11, 27, 9, 10, 0);
      final bridge = _FakeFocusBridgeClient()..bootCount = 11; // Incremented on reboot!
      final focusRepo = FocusEngineRepository(
        db: db,
        bridge: bridge,
        nowProvider: () => checkpointAt.add(const Duration(hours: 3)),
      );

      // Simulate an active DB row from prior bootCount=10 running for 10m up to checkpointAt.
      await db.focusDao.insertSession(
        FocusSessionsCompanion.insert(
          id: 'sess-reboot-1',
          taskTitleSnapshot: const Value('Morning Study'),
          sessionMode: 'stopwatch',
          startedAt:
              checkpointAt.subtract(const Duration(minutes: 10)).millisecondsSinceEpoch,
          focusedDurationSeconds: const Value(600),
          status: 'running',
          localDateStarted: '2026-11-27',
          bootCount: const Value(10),
          updatedAt: checkpointAt.millisecondsSinceEpoch,
        ),
      );

      await focusRepo.syncAndRecoverOnStartup();

      final recovered = await db.focusDao.getSessionById('sess-reboot-1');
      expect(recovered, isNotNull);
      expect(recovered!.status, 'paused');
      expect(recovered.bootCount, 11);
      // 3 hours powered off NOT counted!
      expect(recovered.focusedDurationSeconds, 600);

      final pauses = await db.focusDao.getPausesForSession('sess-reboot-1');
      expect(pauses.length, 1);
      expect(pauses.single.reason, 'device_reboot');
      expect(pauses.single.pausedAt, checkpointAt.millisecondsSinceEpoch);

      await bridge.dispose();
      await db.close();
    });
  });

  group('Phase 5 Widget Tests: FocusScreen, Task Deep Link, Light/Dark & 320dp', () {
    testWidgets('runs Stopwatch & Pomodoro, links task via TaskDetailSheet, and renders at 320dp & dark mode', (tester) async {
      var fakeNow = DateTime(2026, 11, 27, 10, 0, 0);
      final db = openMemoryDb();
      final bridge = _FakeFocusBridgeClient();
      final tasksRepo = TaskRepository(db: db, nowProvider: () => fakeNow);

      await tasksRepo.createOneOffTask(
        title: 'Prepare Architecture Slides',
        dueDate: '2026-11-27',
      );

      tester.view.physicalSize = const Size(320, 680);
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
            nowProvider.overrideWithValue(() => fakeNow),
            notificationPlatformClientProvider
                .overrideWithValue(NoopNotificationPlatformClient()),
            focusBridgeClientProvider.overrideWithValue(bridge),
          ],
          child: const FlowModeApp(),
        ),
      );
      await tester.pumpAndSettle();

      // Launch Focus via TaskDetailSheet "Focus" action button.
      final taskFinder = find.text('Prepare Architecture Slides');
      await tester.scrollUntilVisible(
        taskFinder,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.longPress(taskFinder.first);
      await tester.pumpAndSettle();
      expect(find.text('Focus'), findsWidgets);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Focus'));
      await tester.pumpAndSettle();

      // Should arrive at FocusScreen with linked task preselected & 25:00 Pomodoro default.
      expect(find.text('Focus Mode'), findsOneWidget);
      expect(find.text('Prepare Architecture Slides'), findsOneWidget);
      expect(find.text('25:00'), findsOneWidget);

      // Switch to Stopwatch and start timer.
      await tester.tap(find.text('Stopwatch'));
      await tester.pumpAndSettle();
      expect(find.text('00:00'), findsOneWidget);

      await tester.tap(find.text('Start Focus'));
      await tester.pumpAndSettle();
      expect(find.text('Pause'), findsOneWidget);

      // Advance fake clock 65 seconds and pump periodic timer ticks.
      fakeNow = fakeNow.add(const Duration(seconds: 65));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('01:05'), findsOneWidget);

      // Pause & Finish -> saves session to Today & Recent sessions!
      await tester.tap(find.text('Pause'));
      await tester.pumpAndSettle();
      expect(find.text('Resume'), findsOneWidget);

      await tester.tap(find.text('Finish'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Recent sessions'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Recent sessions'), findsOneWidget);
      expect(find.textContaining('1m'), findsWidgets);
      expect(tester.takeException(), isNull);

      await disposeTree(tester);
      await bridge.dispose();
    });

    testWidgets('shows reboot recovery banner when reopened after device restart', (tester) async {
      final db = openMemoryDb();
      final bridge = _FakeFocusBridgeClient()..bootCount = 22;

      final pauseAt = DateTime.utc(2026, 11, 27, 8, 30, 0);
      await db.focusDao.insertSession(
        FocusSessionsCompanion.insert(
          id: 'sess-ui-reboot',
          taskTitleSnapshot: const Value('Deep Coding'),
          sessionMode: 'pomodoro_25_5',
          targetDurationSeconds: const Value(1500),
          startedAt:
              pauseAt.subtract(const Duration(minutes: 5)).millisecondsSinceEpoch,
          focusedDurationSeconds: const Value(300),
          status: 'paused',
          localDateStarted: '2026-11-27',
          bootCount: const Value(22),
          updatedAt: pauseAt.millisecondsSinceEpoch,
        ),
      );
      await db.focusDao.insertPause(
        FocusPausesCompanion.insert(
          id: 'pause-reboot-1',
          sessionId: 'sess-ui-reboot',
          pausedAt: pauseAt.millisecondsSinceEpoch,
          reason: const Value('device_reboot'),
        ),
      );

      bridge.initialRoute = '/focus';

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWith((ref) {
              ref.onDispose(db.close);
              return db;
            }),
            nowProvider.overrideWithValue(() => pauseAt.add(const Duration(minutes: 2))),
            notificationPlatformClientProvider
                .overrideWithValue(NoopNotificationPlatformClient()),
            focusBridgeClientProvider.overrideWithValue(bridge),
          ],
          child: const FlowModeApp(),
        ),
      );
      await tester.pumpAndSettle();

      // Cold-start route '/focus' opened directly and displays reboot recovery banner & frozen 20:00 remaining.
      expect(find.text('Focus Mode'), findsOneWidget);
      expect(find.text('Deep Coding'), findsOneWidget);
      expect(find.text('20:00'), findsOneWidget);
      expect(
        find.text('Session paused after device restart — Resume or Finish.'),
        findsOneWidget,
      );

      await disposeTree(tester);
      await bridge.dispose();
    });
  });
}
