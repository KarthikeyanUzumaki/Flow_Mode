import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flow_mode/app/app.dart';
import 'package:flow_mode/core/config/supabase_config.dart';
import 'package:flow_mode/core/database/app_database.dart';
import 'package:flow_mode/core/database/database_providers.dart';
import 'package:flow_mode/core/services/notification_service.dart';
import 'package:flow_mode/core/services/reminder_sync_coordinator.dart';
import 'package:flow_mode/core/services/supabase_sync_service.dart';
import 'package:flow_mode/features/tasks/data/task_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/timezone.dart' as tz;

import 'helpers/test_app_helpers.dart';

class _FakeIncomingTaskRemoteClient implements IncomingTaskRemoteClient {
  _FakeIncomingTaskRemoteClient({List<Map<String, dynamic>>? initialRows})
      : rows = initialRows ?? <Map<String, dynamic>>[];

  final List<Map<String, dynamic>> rows;
  final List<String> markedSyncedIds = <String>[];
  Object? errorToThrow;
  int fetchCalls = 0;

  @override
  Future<List<Map<String, dynamic>>> fetchUnsyncedTasks() async {
    fetchCalls++;
    if (errorToThrow != null) {
      throw errorToThrow!;
    }
    return rows
        .where((row) => row['synced'] != true)
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  @override
  Future<void> markTaskSynced(String remoteId) async {
    markedSyncedIds.add(remoteId);
    for (final row in rows) {
      if (row['id'] == remoteId) {
        row['synced'] = true;
      }
    }
  }
}

class _FakeNotificationPlatformClient implements NotificationPlatformClient {
  @override
  bool isSupported = true;

  final Map<int, String> scheduledTitles = <int, String>{};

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
      scheduledTitles.keys.toList();

  @override
  Future<void> scheduleZonedNotification({
    required int id,
    required String title,
    required String body,
    required tz.TZDateTime scheduledDate,
    required String payload,
    required bool exact,
  }) async {
    scheduledTitles[id] = title;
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
    scheduledTitles.remove(id);
  }

  @override
  Future<void> cancelAllNotifications() async {
    scheduledTitles.clear();
  }

  @override
  Future<String> getDeviceTimezoneName() async => 'UTC';
}

void main() {
  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    ReminderScheduleCalculator.ensureTimeZonesInitialized();
    await skipSplashForTesting();
  });

  group('SupabaseSyncService', () {
    test('pulls unsynced tasks into Drift, validates categories/fields, schedules reminders, and marks synced', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      var now = DateTime(2026, 11, 28, 10, 0);
      final repo = TaskRepository(db: db, nowProvider: () => now);
      final fakeClient = _FakeNotificationPlatformClient();
      final notifService = NotificationService(
        client: fakeClient,
        nowProvider: () => now,
      );
      final coordinator = ReminderSyncCoordinator(
        taskRepository: repo,
        notificationService: notifService,
      );
      await coordinator.start();
      addTearDown(coordinator.dispose);

      final remote = _FakeIncomingTaskRemoteClient(
        initialRows: [
          {
            'id': '11111111-1111-1111-1111-111111111111',
            'title': 'Review Supabase bridge',
            'description': 'Check RLS and constraints',
            'priority': 'high',
            'category_id': 'cat_work',
            'due_date': '2026-11-29',
            'scheduled_time': 600,
            'estimated_minutes': 45,
            'synced': false,
          },
          {
            'id': '22222222-2222-2222-2222-222222222222',
            'title': 'Fallback category & sanitized bounds',
            'description': null,
            'priority': 'UNKNOWN_PRIORITY',
            'category_id': 'cat_nonexistent',
            'due_date': 'bad-date',
            'scheduled_time': 2000,
            'estimated_minutes': -5,
            'synced': false,
          },
          {
            'id': '33333333-3333-3333-3333-333333333333',
            'title': '   ',
            'synced': false,
          },
        ],
      );

      final syncService = SupabaseSyncService(
        db: db,
        taskRepository: repo,
        reminderSyncCoordinator: coordinator,
        remoteClient: remote,
        nowProvider: () => now,
      );

      final syncedCount = await syncService.pullIncomingTasks();
      expect(syncedCount, 2);
      expect(syncService.lastSyncError, isNull);
      expect(
        remote.markedSyncedIds,
        [
          '11111111-1111-1111-1111-111111111111',
          '22222222-2222-2222-2222-222222222222',
        ],
      );

      final task1 =
          await db.taskDao.getTaskById('11111111-1111-1111-1111-111111111111');
      expect(task1, isNotNull);
      expect(task1!.title, 'Review Supabase bridge');
      expect(task1.priority, 'high');
      expect(task1.categoryId, 'cat_work');
      expect(task1.dueDate, '2026-11-29');
      expect(task1.dueTime, 600);
      expect(task1.estimatedMinutes, 45);
      expect(task1.status, 'todo');
      expect(task1.reminderOffsetMinutes, 0);

      // Reminder was registered and scheduled via coordinator.
      expect(
        fakeClient.scheduledTitles.values,
        contains('Review Supabase bridge'),
      );

      final task2 =
          await db.taskDao.getTaskById('22222222-2222-2222-2222-222222222222');
      expect(task2, isNotNull);
      expect(task2!.priority, 'medium');
      expect(task2.categoryId, 'cat_other');
      expect(task2.dueDate, isNull);
      expect(task2.dueTime, isNull);
      expect(task2.estimatedMinutes, isNull);

      // Cooldown prevents redundant rapid automatic pulls.
      expect(
        await syncService.pullIncomingTasks(respectCooldown: true),
        0,
      );
      expect(remote.fetchCalls, 1);

      // After cooldown expires, remote has no remaining unsynced rows.
      now = now.add(const Duration(seconds: 30));
      expect(
        await syncService.pullIncomingTasks(respectCooldown: true),
        0,
      );
      expect(remote.fetchCalls, 2);
    });

    test('fails silently offline and when Supabase is unconfigured', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = TaskRepository(db: db);
      final coordinator = ReminderSyncCoordinator(
        taskRepository: repo,
        notificationService:
            NotificationService(client: _FakeNotificationPlatformClient()),
      );
      addTearDown(coordinator.dispose);

      // 1. Default unconfigured build mode
      expect(SupabaseConfig.isConfigured, isFalse);
      final unconfiguredService = SupabaseSyncService(
        db: db,
        taskRepository: repo,
        reminderSyncCoordinator: coordinator,
      );
      expect(await unconfiguredService.pullIncomingTasks(), 0);
      expect(unconfiguredService.lastSyncError, isNotNull);

      // 2. Network error during pull
      final failingRemote = _FakeIncomingTaskRemoteClient()
        ..errorToThrow = const SocketException('Network unreachable');
      final offlineService = SupabaseSyncService(
        db: db,
        taskRepository: repo,
        reminderSyncCoordinator: coordinator,
        remoteClient: failingRemote,
      );
      expect(await offlineService.pullIncomingTasks(), 0);
      expect(offlineService.lastSyncError, contains('Network unreachable'));
    });
  });

  testWidgets(
    'Settings Sync Cloud Inbox triggers sync and displays accurate SnackBar feedback',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final fakeRemote = _FakeIncomingTaskRemoteClient(
        initialRows: [
          {
            'id': '44444444-4444-4444-4444-444444444444',
            'title': 'Cloud Synced Widget Task',
            'priority': 'high',
            'category_id': 'cat_personal',
            'due_date': '2026-11-28',
            'synced': false,
          },
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWith((ref) {
              ref.onDispose(db.close);
              return db;
            }),
            notificationServiceProvider.overrideWithValue(
              NotificationService(
                client: _FakeNotificationPlatformClient(),
              ),
            ),
            supabaseSyncServiceProvider.overrideWith((ref) {
              return SupabaseSyncService(
                db: db,
                taskRepository: ref.watch(taskRepositoryProvider),
                reminderSyncCoordinator:
                    ref.watch(reminderSyncCoordinatorProvider),
                remoteClient: fakeRemote,
              );
            }),
          ],
          child: const FlowModeApp(),
        ),
      );
      await tester.pumpAndSettle();

      // TodayScreen startup auto-sync already pulled the 1 high-priority task
      // into both the High Priority bento card and Tasks today.
      expect(find.text('Cloud Synced Widget Task'), findsNWidgets(2));

      // Navigate to Settings and tap Sync Cloud Inbox.
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Sync Cloud Inbox'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      // Queue one more remote task and trigger manual sync.
      fakeRemote.rows.add({
        'id': '55555555-5555-5555-5555-555555555555',
        'title': 'Manual Cloud Pull Task',
        'priority': 'medium',
        'category_id': 'cat_work',
        'synced': false,
      });

      await tester.tap(find.text('Sync Cloud Inbox'));
      await tester.pumpAndSettle();
      expect(find.text('Synced 1 new task'), findsOneWidget);

      // Let the first SnackBar dismiss before triggering the empty pull check.
      await tester.pumpAndSettle(const Duration(seconds: 5));

      // Tap again with nothing left in the queue.
      await tester.tap(find.text('Sync Cloud Inbox'));
      await tester.pumpAndSettle();
      expect(find.text('No new tasks to sync'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
    },
  );
}
