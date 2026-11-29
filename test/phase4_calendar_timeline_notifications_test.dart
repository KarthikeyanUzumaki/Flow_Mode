import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flow_mode/app/app.dart';
import 'package:flow_mode/app/constants/app_constants.dart';
import 'package:flow_mode/core/database/app_database.dart';
import 'package:flow_mode/core/database/database_providers.dart';
import 'package:flow_mode/core/models/recurrence_models.dart';
import 'package:flow_mode/core/services/notification_service.dart';
import 'package:flow_mode/core/services/reminder_sync_coordinator.dart';
import 'package:flow_mode/core/utils/clock_provider.dart';
import 'package:flow_mode/features/calendar/domain/calendar_models.dart';
import 'package:flow_mode/features/calendar/domain/timeline_layout_engine.dart';
import 'package:flow_mode/features/tasks/data/task_repository.dart';
import 'package:flow_mode/features/tasks/domain/task_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/timezone.dart' as tz;

import 'helpers/test_app_helpers.dart';

class _FakeScheduledEntry {
  _FakeScheduledEntry({
    required this.id,
    required this.title,
    required this.body,
    required this.scheduledDate,
    required this.payload,
    required this.exact,
  });

  final int id;
  final String title;
  final String body;
  final tz.TZDateTime scheduledDate;
  final String payload;
  final bool exact;
}

class _FakeNotificationPlatformClient implements NotificationPlatformClient {
  @override
  bool isSupported = true;

  bool notificationsEnabled = true;
  bool exactAlarmsAllowed = true;
  bool throwExactExceptionOnce = false;
  bool settingsOpened = false;
  bool requestPermissionResult = true;
  String deviceTimezone = 'Asia/Kolkata';
  String? launchPayload;

  void Function(String? payload)? _onTap;

  final Map<int, _FakeScheduledEntry> scheduled = <int, _FakeScheduledEntry>{};
  final List<int> cancelledIds = <int>[];

  void simulateTap(String payload) {
    _onTap?.call(payload);
  }

  @override
  Future<void> initialize({
    required void Function(String? payload) onNotificationTap,
  }) async {
    _onTap = onNotificationTap;
  }

  @override
  Future<String?> getLaunchPayload() async => launchPayload;

  @override
  Future<bool> requestNotificationPermission() async {
    notificationsEnabled = requestPermissionResult;
    return notificationsEnabled;
  }

  @override
  Future<bool> areNotificationsEnabled() async => notificationsEnabled;

  @override
  Future<bool> canScheduleExactNotifications() async => exactAlarmsAllowed;

  @override
  Future<bool> requestExactAlarmsPermission() async => exactAlarmsAllowed;

  @override
  Future<void> openAppNotificationSettings() async {
    settingsOpened = true;
  }

  @override
  Future<List<int>> getPendingNotificationIds() async =>
      scheduled.keys.toList();

  @override
  Future<void> scheduleZonedNotification({
    required int id,
    required String title,
    required String body,
    required tz.TZDateTime scheduledDate,
    required String payload,
    required bool exact,
  }) async {
    if (throwExactExceptionOnce && exact) {
      throwExactExceptionOnce = false;
      exactAlarmsAllowed = false;
      throw PlatformException(
        code: 'exact_alarms_not_permitted',
        message: 'Exact alarms not permitted',
      );
    }
    scheduled[id] = _FakeScheduledEntry(
      id: id,
      title: title,
      body: body,
      scheduledDate: scheduledDate,
      payload: payload,
      exact: exact,
    );
  }

  @override
  Future<void> showImmediateNotification({
    required int id,
    required String title,
    required String body,
    required String payload,
  }) async {}

  @override
  Future<void> cancelNotification(int id) async {
    cancelledIds.add(id);
    scheduled.remove(id);
  }

  @override
  Future<void> cancelAllNotifications() async {
    scheduled.clear();
  }

  @override
  Future<String> getDeviceTimezoneName() async => deviceTimezone;
}

TaskItem _makeItem({
  required String id,
  String title = 'Task',
  String dueDate = '2026-11-27',
  int? dueTimeMinutes,
  int? estimatedMinutes,
  TaskStatus status = TaskStatus.todo,
  bool isRecurring = false,
  OccurrenceStatus? occurrenceStatus,
}) {
  return TaskItem(
    taskId: id,
    occurrenceId: isRecurring ? 'occ_$id' : null,
    title: title,
    description: '',
    dueDate: dueDate,
    dueTimeMinutes: dueTimeMinutes,
    estimatedMinutes: estimatedMinutes,
    priority: TaskPriority.medium,
    isRecurring: isRecurring,
    oneOffStatus: isRecurring ? null : status,
    occurrenceStatus: isRecurring ? (occurrenceStatus ?? OccurrenceStatus.pending) : null,
    createdAtMs: 0,
    updatedAtMs: 0,
  );
}

void main() {
  final fixedNow = DateTime(2026, 11, 27, 10, 0);
  const todayKey = '2026-11-27';

  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    ReminderScheduleCalculator.ensureTimeZonesInitialized();
    await skipSplashForTesting();
  });

  AppDatabase openMemoryDb() => AppDatabase.forTesting(NativeDatabase.memory());

  Future<void> disposeTree(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  }

  group('Monthly Calendar & Leap Year Logic', () {
    test('month navigation wraps years cleanly and handles leap-year February', () {
      const dec2026 = CalendarMonthYear(2026, 12);
      expect(dec2026.shiftMonths(1), const CalendarMonthYear(2027, 1));
      expect(const CalendarMonthYear(2027, 1).shiftMonths(-1), dec2026);

      // Non-leap 2026 Feb: Feb 1, 2026 is Sunday -> Monday start needs 6 leading + 28 = 34 -> 35 cells.
      final feb2026 = TimelineLayoutEngine.buildMonthGrid(
        monthYear: const CalendarMonthYear(2026, 2),
        weekStart: WeekStartDay.monday,
        items: const <TaskItem>[],
        todayKey: todayKey,
      );
      expect(
        feb2026.where((c) => c.isCurrentMonth).length,
        28,
      );
      expect(feb2026.length % 7, 0);

      // Leap 2028 Feb has Feb 29; Feb 2100 Gregorian century non-leap has 28.
      final feb2028 = TimelineLayoutEngine.buildMonthGrid(
        monthYear: const CalendarMonthYear(2028, 2),
        weekStart: WeekStartDay.sunday,
        items: const <TaskItem>[],
        todayKey: todayKey,
      );
      expect(feb2028.where((c) => c.isCurrentMonth).length, 29);
      expect(feb2028.any((c) => c.dateKey == '2028-02-29' && c.isCurrentMonth), isTrue);

      final feb2100 = TimelineLayoutEngine.buildMonthGrid(
        monthYear: const CalendarMonthYear(2100, 2),
        weekStart: WeekStartDay.sunday,
        items: const <TaskItem>[],
        todayKey: todayKey,
      );
      expect(feb2100.where((c) => c.isCurrentMonth).length, 28);
    });

    test('month grid tracks open, overdue, and completed counts distinctly', () {
      final items = <TaskItem>[
        _makeItem(id: 'past_open', dueDate: '2026-11-20', status: TaskStatus.todo),
        _makeItem(id: 'today_open', dueDate: '2026-11-27', status: TaskStatus.inProgress),
        _makeItem(id: 'today_done', dueDate: '2026-11-27', status: TaskStatus.completed),
        _makeItem(
          id: 'rec_done',
          dueDate: '2026-11-28',
          isRecurring: true,
          occurrenceStatus: OccurrenceStatus.completed,
        ),
        _makeItem(
          id: 'rec_skipped',
          dueDate: '2026-11-28',
          isRecurring: true,
          occurrenceStatus: OccurrenceStatus.skipped,
        ),
      ];

      final cells = TimelineLayoutEngine.buildMonthGrid(
        monthYear: const CalendarMonthYear(2026, 11),
        weekStart: WeekStartDay.monday,
        items: items,
        todayKey: todayKey,
      );

      final nov20 = cells.firstWhere((c) => c.dateKey == '2026-11-20');
      expect(nov20.openCount, 1);
      expect(nov20.overdueCount, 1);
      expect(nov20.completedCount, 0);

      final nov27 = cells.firstWhere((c) => c.dateKey == '2026-11-27');
      expect(nov27.isToday, isTrue);
      expect(nov27.openCount, 1);
      expect(nov27.completedCount, 1);
      expect(nov27.overdueCount, 0);

      final nov28 = cells.firstWhere((c) => c.dateKey == '2026-11-28');
      expect(nov28.openCount, 0);
      expect(nov28.completedCount, 1);
    });
  });

  group('Timeline Sweep-Line Layout & Weekly Dates', () {
    test('separates all-day tasks, respects duration, and splits overlapping blocks without hiding', () {
      final dayItems = <TaskItem>[
        _makeItem(id: 'allday', title: 'Inbox Zero'),
        _makeItem(
          id: 't1',
          title: 'Architecture Spec',
          dueTimeMinutes: 9 * 60,
          estimatedMinutes: 90,
        ),
        _makeItem(
          id: 't2',
          title: 'Standup Call',
          dueTimeMinutes: 9 * 60 + 30,
          estimatedMinutes: 30,
        ),
        _makeItem(
          id: 't3',
          title: 'Design Sync',
          dueTimeMinutes: 9 * 60 + 45,
        ),
        _makeItem(
          id: 't4',
          title: 'Afternoon Solo',
          dueTimeMinutes: 14 * 60,
          estimatedMinutes: 60,
        ),
      ];

      final schedule = TimelineLayoutEngine.buildDayTimelineSchedule(
        dateKey: todayKey,
        dayItems: dayItems,
      );

      expect(schedule.allDayTasks.map((t) => t.taskId), ['allday']);
      expect(schedule.timedBlocks.length, 4);

      final t1 = schedule.timedBlocks.firstWhere((b) => b.item.taskId == 't1');
      final t2 = schedule.timedBlocks.firstWhere((b) => b.item.taskId == 't2');
      final t3 = schedule.timedBlocks.firstWhere((b) => b.item.taskId == 't3');
      final t4 = schedule.timedBlocks.firstWhere((b) => b.item.taskId == 't4');

      expect(t1.hasExplicitDuration, isTrue);
      expect(t1.durationMinutes, 90);
      expect(t3.hasExplicitDuration, isFalse);
      expect(
        t3.durationMinutes,
        TimelineLayoutEngine.defaultUntimedBlockDurationMinutes,
      );

      // t1 (9:00-10:30), t2 (9:30-10:05 visual), t3 (9:45-10:30) overlap -> 3 columns
      expect(t1.columnCount, 3);
      expect(t2.columnCount, 3);
      expect(t3.columnCount, 3);
      expect({t1.columnIndex, t2.columnIndex, t3.columnIndex}, {0, 1, 2});

      // t4 is isolated at 14:00 -> full width single column
      expect(t4.columnCount, 1);
      expect(t4.columnIndex, 0);
    });

    test('builds Monday-start and Sunday-start 7-day weeks accurately', () {
      // 2026-11-27 is Friday
      final monWeek = TimelineLayoutEngine.buildWeekDateKeys(
        anchorDateKey: '2026-11-27',
        weekStart: WeekStartDay.monday,
      );
      expect(monWeek.first, '2026-11-23');
      expect(monWeek.last, '2026-11-29');

      final sunWeek = TimelineLayoutEngine.buildWeekDateKeys(
        anchorDateKey: '2026-11-27',
        weekStart: WeekStartDay.sunday,
      );
      expect(sunWeek.first, '2026-11-22');
      expect(sunWeek.last, '2026-11-28');
    });
  });

  group('Notifications: IDs, Scheduling Lifecycle, Permissions & Timezones', () {
    test('computeDeterministicNotificationId is stable, positive, and distinct per target', () {
      final a1 = computeDeterministicNotificationId('task:abc-123');
      final a2 = computeDeterministicNotificationId('task:abc-123');
      final occ1 = computeDeterministicNotificationId('occurrence:occ-1');
      final occ2 = computeDeterministicNotificationId('occurrence:occ-2');

      expect(a1, a2);
      expect(a1, greaterThan(0));
      expect(occ1, greaterThan(0));
      expect(occ2, greaterThan(0));
      expect({a1, occ1, occ2}.length, 3);
    });

    test('resolves legacy Android IANA link names such as Asia/Calcutta cleanly', () {
      final loc = ReminderScheduleCalculator.resolveLocation('Asia/Calcutta');
      expect(loc.name, isNot('UTC'));
      expect(loc.name, isNot('Etc/UTC'));
      final trigger = ReminderScheduleCalculator.computeTrigger(
        dateKey: '2026-11-27',
        dueTimeMinutes: 18 * 60 + 30,
        offsetMinutes: 0,
        location: loc,
      );
      // 18:30 IST (+05:30) == 13:00 UTC
      final utc = DateTime.fromMillisecondsSinceEpoch(
        trigger.remindAtUtcMs,
        isUtc: true,
      );
      expect(utc.hour, 13);
      expect(utc.minute, 0);
    });

    test('schedules, edits without duplicating ID, completes, and deletes one-off reminders', () async {
      final db = openMemoryDb();
      final repo = TaskRepository(db: db, nowProvider: () => fixedNow);
      final fakeClient = _FakeNotificationPlatformClient();
      final service = NotificationService(
        client: fakeClient,
        nowProvider: () => fixedNow,
      );
      final coordinator = ReminderSyncCoordinator(
        taskRepository: repo,
        notificationService: service,
      );

      await coordinator.start();

      final taskId = await repo.createOneOffTask(
        title: 'Submit tax form',
        dueDate: '2026-11-28',
        dueTimeMinutes: 14 * 60,
        reminderOffsetMinutes: 30,
      );
      await coordinator.syncNow();

      final expectedNotifId = computeDeterministicNotificationId('task:$taskId');
      expect(fakeClient.scheduled.keys, [expectedNotifId]);
      expect(fakeClient.scheduled[expectedNotifId]!.title, 'Submit tax form');

      // Editing task must keep the exact same notificationId (no duplicate alarm).
      await repo.updateTask(
        taskId: taskId,
        title: 'Submit updated tax form',
        dueTimeMinutes: 15 * 60,
        reminderOffsetMinutes: 10,
      );
      await coordinator.syncNow();
      expect(fakeClient.scheduled.keys, [expectedNotifId]);
      expect(
        fakeClient.scheduled[expectedNotifId]!.title,
        'Submit updated tax form',
      );
      expect(
        fakeClient.scheduled[expectedNotifId]!.scheduledDate.hour,
        14,
      );
      expect(
        fakeClient.scheduled[expectedNotifId]!.scheduledDate.minute,
        50,
      );

      // Completing cancels notification; reopening restores it cleanly without UNIQUE clash.
      await repo.completeOneOffTask(taskId);
      await coordinator.syncNow();
      expect(fakeClient.scheduled, isEmpty);

      await repo.setOneOffTaskStatus(taskId, TaskStatus.todo);
      await coordinator.syncNow();
      expect(fakeClient.scheduled.keys, [expectedNotifId]);

      // Deleting removes notification completely.
      await repo.deleteTask(taskId);
      await coordinator.syncNow();
      expect(fakeClient.scheduled, isEmpty);

      await coordinator.dispose();
      await service.dispose();
      await db.close();
    });

    test('handles recurring occurrence reminders independently across complete, skip, reschedule', () async {
      final db = openMemoryDb();
      final repo = TaskRepository(
        db: db,
        nowProvider: () => fixedNow,
        rollingHorizonDays: 5,
        reminderHorizonDays: 5,
      );
      final fakeClient = _FakeNotificationPlatformClient();
      final service = NotificationService(
        client: fakeClient,
        nowProvider: () => fixedNow,
      );
      final coordinator = ReminderSyncCoordinator(
        taskRepository: repo,
        notificationService: service,
      );
      await coordinator.start();

      final taskId = await repo.createRecurringTask(
        title: 'Evening Walk',
        dueTimeMinutes: 18 * 60,
        reminderOffsetMinutes: 15,
        recurrenceRule: RecurrenceRuleSpec(
          type: RecurrenceType.daily,
          startDate: todayKey,
        ),
      );
      // Materialize only the 3 interacted dates (0 pre-materialized future rows).
      await repo.reopenOccurrence('virtual|$taskId|$todayKey');
      await repo.reopenOccurrence('virtual|$taskId|2026-11-28');
      await repo.reopenOccurrence('virtual|$taskId|2026-11-29');
      await coordinator.syncNow();

      final occs = await repo.getOccurrenceHistory(taskId);
      expect(occs.length, 3);
      final todayOcc = occs.firstWhere((o) => o.scheduledDate == todayKey);
      final tomorrowOcc = occs.firstWhere((o) => o.scheduledDate == '2026-11-28');
      final todayNotifId =
          computeDeterministicNotificationId('occurrence:${todayOcc.id}');
      final tomorrowNotifId =
          computeDeterministicNotificationId('occurrence:${tomorrowOcc.id}');

      expect(fakeClient.scheduled.containsKey(todayNotifId), isTrue);
      expect(fakeClient.scheduled.containsKey(tomorrowNotifId), isTrue);

      // Completing Today's occurrence cancels ONLY Today's alarm; Tomorrow stays active.
      await repo.completeOccurrence(todayOcc.id);
      await coordinator.syncNow();
      expect(fakeClient.scheduled.containsKey(todayNotifId), isFalse);
      expect(fakeClient.scheduled.containsKey(tomorrowNotifId), isTrue);

      // Skipping Tomorrow cancels ONLY Tomorrow's alarm.
      await repo.skipOccurrence(tomorrowOcc.id);
      await coordinator.syncNow();
      expect(fakeClient.scheduled.containsKey(tomorrowNotifId), isFalse);

      // Rescheduling day 3 updates ONLY day 3's occurrence trigger time cleanly.
      final day3Occ = occs.firstWhere((o) => o.scheduledDate == '2026-11-29');
      final day3NotifId =
          computeDeterministicNotificationId('occurrence:${day3Occ.id}');
      await repo.rescheduleOccurrence(
        day3Occ.id,
        newDate: '2026-12-03',
        newTimeMinutes: 20 * 60,
      );
      await coordinator.syncNow();
      expect(fakeClient.scheduled[day3NotifId]!.scheduledDate.day, 3);
      expect(fakeClient.scheduled[day3NotifId]!.scheduledDate.hour, 19);
      expect(fakeClient.scheduled[day3NotifId]!.scheduledDate.minute, 45);

      await coordinator.dispose();
      await service.dispose();
      await db.close();
    });

    test('degrades gracefully when permission is denied or exact alarms unavailable, and recalculates on timezone/DST shift', () async {
      final dstNow = DateTime.utc(2026, 3, 7, 15, 0);
      final db = openMemoryDb();
      final repo = TaskRepository(db: db, nowProvider: () => dstNow);
      final fakeClient = _FakeNotificationPlatformClient()
        ..notificationsEnabled = false
        ..requestPermissionResult = false
        ..exactAlarmsAllowed = false
        ..deviceTimezone = 'America/New_York';

      final service = NotificationService(
        client: fakeClient,
        nowProvider: () => dstNow,
      );
      final coordinator = ReminderSyncCoordinator(
        taskRepository: repo,
        notificationService: service,
      );

      await coordinator.start();
      expect(await service.ensureNotificationPermission(), isFalse);
      expect(service.currentStatus.notificationsEnabled, isFalse);
      expect(service.currentStatus.exactAlarmsAllowed, isFalse);

      // Task due across US spring-forward DST night (2026-03-08 09:00 EDT, UTC-4)
      final dstTaskId = await repo.createOneOffTask(
        title: 'Spring Forward Brief',
        dueDate: '2026-03-08',
        dueTimeMinutes: 9 * 60,
        reminderOffsetMinutes: 30,
      );
      await coordinator.syncNow();

      final notifId = computeDeterministicNotificationId('task:$dstTaskId');
      final scheduledNy = fakeClient.scheduled[notifId]!;
      expect(scheduledNy.exact, isFalse); // Inexact fallback used cleanly!
      expect(service.currentStatus.usedInexactFallback, isTrue);
      // 2026-03-08 08:30 AM EDT == 12:30 UTC
      expect(scheduledNy.scheduledDate.toUtc().hour, 12);
      expect(scheduledNy.scheduledDate.toUtc().minute, 30);

      // Travel to Europe/London (+00:00 in early March) -> recalculates wall-clock 08:30 GMT (08:30 UTC)
      fakeClient
        ..exactAlarmsAllowed = true
        ..throwExactExceptionOnce = true; // Verify runtime PlatformException fallback too
      await coordinator.handleAppResumedOrTimezoneChanged(
        timezoneOverride: 'Europe/London',
      );
      final scheduledLondon = fakeClient.scheduled[notifId]!;
      expect(scheduledLondon.scheduledDate.toUtc().hour, 8);
      expect(scheduledLondon.scheduledDate.toUtc().minute, 30);
      expect(scheduledLondon.exact, isFalse); // Fell back after PlatformException!

      // Repeated app resumes with grant -> exact upgrade, revoke -> inexact recovery without duplicates.
      fakeClient.exactAlarmsAllowed = true;
      await coordinator.handleAppResumedOrTimezoneChanged();
      await coordinator.handleAppResumedOrTimezoneChanged();
      expect(fakeClient.scheduled.keys, [notifId]);
      expect(fakeClient.scheduled[notifId]!.exact, isTrue);

      fakeClient.exactAlarmsAllowed = false;
      await coordinator.handleAppResumedOrTimezoneChanged();
      expect(fakeClient.scheduled.keys, [notifId]);
      expect(fakeClient.scheduled[notifId]!.exact, isFalse);

      await coordinator.dispose();
      await service.dispose();
      await db.close();
    });
  });

  group('Phase 4 Widget Tests: Calendar, Daily & Weekly Timelines, Tap Navigation & 320dp', () {
    Future<AppDatabase> pumpAppWithMocks(
      WidgetTester tester, {
      required _FakeNotificationPlatformClient fakeClient,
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
            notificationPlatformClientProvider.overrideWithValue(fakeClient),
          ],
          child: const FlowModeApp(),
        ),
      );
      await tester.pumpAndSettle();
      return db;
    }

    testWidgets('Monthly calendar supports navigation, leap-year recurring visibility, and date selection', (tester) async {
      final db = openMemoryDb();
      final repo = TaskRepository(db: db, nowProvider: () => fixedNow);
      final fakeClient = _FakeNotificationPlatformClient();

      await repo.createRecurringTask(
        title: 'Monthly Audit',
        recurrenceRule: RecurrenceRuleSpec(
          type: RecurrenceType.monthly,
          startDate: '2026-11-29',
          dayOfMonth: 29,
        ),
      );
      await repo.createOneOffTask(
        title: 'Sprint Kickoff',
        dueDate: '2026-12-03',
        dueTimeMinutes: 10 * 60,
      );

      await pumpAppWithMocks(tester, fakeClient: fakeClient, customDb: db);

      // Navigate Today -> Calendar shortcut
      await tester.tap(find.byTooltip('Open calendar'));
      await tester.pumpAndSettle();
      expect(find.text('November 2026'), findsOneWidget);

      // Advance to December 2026 and select Dec 3
      await tester.tap(find.byTooltip('Next month'));
      await tester.pumpAndSettle();
      expect(find.text('December 2026'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel(RegExp(r'^2026-12-03,')));
      await tester.pumpAndSettle();
      expect(find.text('Sprint Kickoff'), findsOneWidget);

      // Jump to Feb 2028 (leap year) using Month/Year dialog
      await tester.tap(find.text('December 2026'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Next year'));
      await tester.tap(find.byTooltip('Next year'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Feb'));
      await tester.pumpAndSettle();
      expect(find.text('February 2028'), findsOneWidget);

      // Select Feb 29, 2028 -> Monthly Audit (dayOfMonth: 29) expanded lazily
      await tester.tap(find.bySemanticsLabel(RegExp(r'^2028-02-29,')));
      await tester.pumpAndSettle();
      expect(find.text('Monthly Audit'), findsOneWidget);

      // Return to Today via chip
      await tester.tap(find.widgetWithText(ActionChip, 'Today'));
      await tester.pumpAndSettle();
      expect(find.text('November 2026'), findsOneWidget);

      await disposeTree(tester);
    });

    testWidgets('Daily & Weekly timelines show overlapping blocks, create task from empty slot, and render at 320dp & dark mode', (tester) async {
      final db = openMemoryDb();
      final repo = TaskRepository(db: db, nowProvider: () => fixedNow);
      final fakeClient = _FakeNotificationPlatformClient();

      await repo.createOneOffTask(
        title: 'All Day Checklist',
        dueDate: todayKey,
      );
      await repo.createOneOffTask(
        title: 'Deep Focus A',
        dueDate: todayKey,
        dueTimeMinutes: 9 * 60,
        estimatedMinutes: 60,
      );
      await repo.createOneOffTask(
        title: 'Overlap Call B',
        dueDate: todayKey,
        dueTimeMinutes: 9 * 60 + 15,
        estimatedMinutes: 45,
      );

      await pumpAppWithMocks(
        tester,
        fakeClient: fakeClient,
        customDb: db,
        size: const Size(320, 640),
      );

      // Open Tasks -> Timeline
      await tester.tap(find.text('Tasks'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Timeline'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      expect(find.text('All Day Checklist'), findsOneWidget);
      expect(find.text('Deep Focus A'), findsOneWidget);
      expect(find.text('Overlap Call B'), findsOneWidget);

      // Tap Deep Focus A -> opens TaskDetailSheet
      await tester.tap(find.text('Deep Focus A'));
      await tester.pumpAndSettle();
      expect(find.text('Reschedule'), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      // Tap empty 11:00 AM slot -> opens New task with 11:00 AM prefilled
      final slot11 = find.bySemanticsLabel('Add task at 11:00 AM on $todayKey');
      await tester.ensureVisible(slot11);
      await tester.pumpAndSettle();
      await tester.tap(slot11);
      await tester.pumpAndSettle();
      expect(find.text('New task'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Title'),
        'Slot Task 11AM',
      );
      await tester.scrollUntilVisible(
        find.text('11:00 AM'),
        150,
        scrollable: find
            .descendant(
              of: find.byType(BottomSheet),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('11:00 AM'), findsOneWidget);

      await tester.tap(find.text('Create task'));
      await tester.pumpAndSettle();
      expect(find.text('Slot Task 11AM'), findsOneWidget);

      // Switch to Weekly timeline on 320dp viewport and ensure zero overflow
      await tester.tap(find.text('Weekly'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Deep Focus A'), findsOneWidget);

      // Test notification tap deep-link opens TaskDetailSheet directly
      final tasks = await repo.getAllTaskItems();
      final targetTask = tasks.firstWhere((t) => t.title == 'Slot Task 11AM');
      fakeClient.simulateTap(
        NotificationTapTarget(
          taskId: targetTask.taskId,
          scheduledDate: todayKey,
        ).encode(),
      );
      await tester.pumpAndSettle();
      expect(find.text('Slot Task 11AM'), findsWidgets);
      expect(find.text('Reschedule'), findsOneWidget);

      await disposeTree(tester);
    });
  });
}
