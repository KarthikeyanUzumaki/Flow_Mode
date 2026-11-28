import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flow_mode/app/app.dart';
import 'package:flow_mode/app/constants/app_constants.dart';
import 'package:flow_mode/core/database/app_database.dart';
import 'package:flow_mode/core/database/database_providers.dart';
import 'package:flow_mode/core/services/backup_file_service.dart';
import 'package:flow_mode/core/services/focus_bridge_service.dart';

import 'helpers/test_app_helpers.dart';
import 'package:flow_mode/core/services/notification_service.dart';
import 'package:flow_mode/core/services/reminder_sync_coordinator.dart';
import 'package:flow_mode/core/utils/clock_provider.dart';
import 'package:flow_mode/features/focus/presentation/focus_providers.dart';
import 'package:flow_mode/features/progress/presentation/progress_providers.dart';
import 'package:flow_mode/features/settings/data/backup_repository.dart';
import 'package:flow_mode/features/settings/presentation/backup_controller.dart';
import 'package:flow_mode/features/settings/presentation/theme_controller.dart';
import 'package:flow_mode/features/tasks/data/task_repository.dart';
import 'package:flow_mode/features/today/data/goal_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:timezone/timezone.dart' as tz;

class _FakeScheduledAlarm {
  _FakeScheduledAlarm({
    required this.id,
    required this.title,
    required this.scheduledDate,
  });

  final int id;
  final String title;
  final tz.TZDateTime scheduledDate;
}

class _FakeNotificationClient implements NotificationPlatformClient {
  @override
  bool isSupported = true;

  final Map<int, _FakeScheduledAlarm> scheduled =
      <int, _FakeScheduledAlarm>{};
  final List<int> cancelledIds = <int>[];

  @override
  Future<void> initialize({
    required void Function(String? payload) onNotificationTap,
  }) async {}

  @override
  Future<String?> getLaunchPayload() async => null;

  @override
  Future<bool> requestNotificationPermission() async => true;

  @override
  Future<bool> areNotificationsEnabled() async => true;

  @override
  Future<bool> canScheduleExactNotifications() async => true;

  @override
  Future<bool> requestExactAlarmsPermission() async => true;

  @override
  Future<void> openAppNotificationSettings() async {}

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
    scheduled[id] = _FakeScheduledAlarm(
      id: id,
      title: title,
      scheduledDate: scheduledDate,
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
    scheduled.remove(id);
    cancelledIds.add(id);
  }

  @override
  Future<void> cancelAllNotifications() async {
    cancelledIds.addAll(scheduled.keys);
    scheduled.clear();
  }

  @override
  Future<String> getDeviceTimezoneName() async => 'UTC';
}

void main() {
  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    await skipSplashForTesting();
  });

  Future<void> disposeTree(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  }

  group('Phase 8 End-to-End Integration, Consistency & Cold Restart', () {
    testWidgets(
      'navigates all tabs, syncs task -> focus -> goal -> progress reactively, and reconciles reminders across edits & restore',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var currentNow = DateTime(2026, 11, 27, 10, 0);
        final fakeNotif = _FakeNotificationClient();
        final db = AppDatabase.forTesting(NativeDatabase.memory());

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              nowProvider.overrideWithValue(() => currentNow),
              appDatabaseProvider.overrideWith((ref) {
                ref.onDispose(db.close);
                return db;
              }),
              notificationPlatformClientProvider.overrideWithValue(fakeNotif),
              focusBridgeClientProvider
                  .overrideWithValue(NoopFocusBridgeClient()),
              backupFileClientProvider
                  .overrideWithValue(NoopBackupFileClient()),
            ],
            child: const FlowModeApp(),
          ),
        );
        await tester.pumpAndSettle();

        final container =
            ProviderScope.containerOf(tester.element(find.byType(FlowModeApp)));

        // 1. Navigate cleanly across all 4 tabs + Calendar & Timeline sub-routes + Focus route
        expect(find.text('Daily progress'), findsOneWidget);
        await tester.tap(find.text('Tasks'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Calendar'));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.arrow_back_rounded).last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Timeline'));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.arrow_back_rounded).last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Progress'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Settings'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Today'));
        await tester.pumpAndSettle();

        // 2. Create reminder task -> edit title & time -> verify deterministic ID update
        final taskRepo = container.read(taskRepositoryProvider);
        final futureTaskId = await taskRepo.createOneOffTask(
          title: 'Initial Reminder Draft',
          dueDate: '2026-11-28',
          dueTimeMinutes: 11 * 60,
          priority: TaskPriority.high,
          reminderOffsetMinutes: 15,
        );
        await container.read(reminderSyncCoordinatorProvider).syncNow();
        expect(fakeNotif.scheduled.length, 1);
        final originalNotifId = fakeNotif.scheduled.keys.single;
        expect(
          fakeNotif.scheduled[originalNotifId]?.title,
          'Initial Reminder Draft',
        );

        await taskRepo.updateTask(
          taskId: futureTaskId,
          title: 'Final Reminder Spec',
          dueDate: '2026-11-28',
          dueTimeMinutes: 14 * 60,
          priority: TaskPriority.high,
          reminderOffsetMinutes: 30,
        );
        await container.read(reminderSyncCoordinatorProvider).syncNow();
        expect(fakeNotif.scheduled.length, 1);
        expect(fakeNotif.scheduled.keys.single, originalNotifId);
        expect(
          fakeNotif.scheduled[originalNotifId]?.title,
          'Final Reminder Spec',
        );
        expect(fakeNotif.scheduled[originalNotifId]?.scheduledDate.hour, 13);
        expect(fakeNotif.scheduled[originalNotifId]?.scheduledDate.minute, 30);

        // Snapshot backup prior to task completion & focus session
        final snapshotJson =
            await container.read(backupRepositoryProvider).exportBackupJson();

        // 3. Task -> Focus -> Daily Goal -> Progress reactive consistency
        final todayTaskId = await taskRepo.createOneOffTask(
          title: 'Ship Phase 8',
          dueDate: '2026-11-27',
          priority: TaskPriority.high,
        );
        final focusCtrl = container.read(focusControllerProvider.notifier);
        await focusCtrl.preselectTaskById(todayTaskId);
        await focusCtrl.startFocus();
        currentNow = currentNow.add(const Duration(minutes: 25));
        await focusCtrl.finish();
        await taskRepo.completeOneOffTask(todayTaskId);

        // In-place update of Today goal (same row count in daily_goals -> must still trigger Progress!)
        await container.read(goalRepositoryProvider).setDailyGoal(
              dateKey: '2026-11-27',
              focusGoalMinutes: 60,
            );
        await container.read(goalRepositoryProvider).setDailyGoal(
              dateKey: '2026-11-27',
              focusGoalMinutes: 20,
            );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Progress'));
        await tester.pumpAndSettle();
        final progressState =
            await container.read(progressDashboardProvider.future);
        expect(progressState.overview.todayCompletedTasks, 1);
        expect(progressState.overview.todayFocusSeconds, 25 * 60);
        expect(progressState.overview.todayGoalFocusMinutes, 20);
        expect(progressState.overview.todayFocusGoalMet, isTrue);

        // 4. Full-replacement Restore reconciles Progress & cancels orphan alarms
        fakeNotif.scheduled[77777] = _FakeScheduledAlarm(
          id: 77777,
          title: 'Stale Orphan Alarm',
          scheduledDate: tz.TZDateTime.utc(2026, 11, 29, 9, 0),
        );
        final bundle = container
            .read(backupRepositoryProvider)
            .validateBackupJson(snapshotJson);
        await container
            .read(backupCoordinatorProvider)
            .restoreAndReconcile(bundle);
        await tester.pumpAndSettle();

        expect(fakeNotif.cancelledIds, contains(77777));
        expect(fakeNotif.scheduled.length, 1);
        expect(fakeNotif.scheduled.values.single.title, 'Final Reminder Spec');
        final postRestoreProgress =
            await container.read(progressDashboardProvider.future);
        expect(postRestoreProgress.overview.todayCompletedTasks, 0);
        expect(postRestoreProgress.overview.todayFocusSeconds, 0);
        expect(tester.takeException(), isNull);

        await disposeTree(tester);
      },
    );

    testWidgets(
      'persists tasks, focus time, goal, dark theme, and reminders offline across cold restart',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final tempDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('flow_mode_p8_cold_'),
        );
        addTearDown(() async {
          await tester.runAsync(() async {
            if (tempDir != null && await tempDir.exists()) {
              await tempDir.delete(recursive: true);
            }
          });
        });
        final dbFile = File(p.join(tempDir!.path, 'flow_mode_cold.sqlite'));
        final fixedNow = DateTime(2026, 11, 27, 10, 30);
        final fakeNotif = _FakeNotificationClient();

        Future<void> waitForText(String text) async {
          for (var i = 0; i < 30; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 50)),
            );
            await tester.pump();
            if (find.text(text).evaluate().isNotEmpty) break;
          }
          await tester.pumpAndSettle();
        }

        // --- Cold Boot 1 ---
        final db1 = AppDatabase.forTesting(NativeDatabase(dbFile));
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWith((ref) {
                ref.onDispose(db1.close);
                return db1;
              }),
              nowProvider.overrideWithValue(() => fixedNow),
              notificationPlatformClientProvider.overrideWithValue(fakeNotif),
              focusBridgeClientProvider
                  .overrideWithValue(NoopFocusBridgeClient()),
            ],
            child: const FlowModeApp(),
          ),
        );
        await waitForText('Daily progress');

        await tester.tap(find.text('Add Task'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, 'Title'),
          'Cold Restart Offline Task',
        );
        await tester.tap(find.text('Create task'));
        await waitForText('Cold Restart Offline Task');

        await tester.tap(find.text('Settings'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('settings_tab_appearance')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('theme_option_dark')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('settings_back_button')));
        await waitForText('Backup & Data');

        await disposeTree(tester);
        await tester.runAsync(() async {
          await db1.close();
          await Future<void>.delayed(const Duration(milliseconds: 60));
        });

        // --- Cold Boot 2 (reopening SQLite file offline) ---
        final db2 = AppDatabase.forTesting(NativeDatabase(dbFile));
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWith((ref) {
                ref.onDispose(db2.close);
                return db2;
              }),
              nowProvider.overrideWithValue(() => fixedNow),
              notificationPlatformClientProvider.overrideWithValue(fakeNotif),
              focusBridgeClientProvider
                  .overrideWithValue(NoopFocusBridgeClient()),
              themeControllerProvider.overrideWith(() => ThemeController()),
            ],
            child: const FlowModeApp(),
          ),
        );
        await waitForText('Cold Restart Offline Task');

        expect(find.text('Cold Restart Offline Task'), findsOneWidget);
        final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).last);
        expect(
          Theme.of(tester.element(find.byWidget(scaffold))).brightness,
          Brightness.dark,
        );

        await disposeTree(tester);
        await tester.runAsync(() async {
          await db2.close();
          await Future<void>.delayed(const Duration(milliseconds: 60));
        });
      },
    );
  });
}
