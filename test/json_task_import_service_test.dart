import 'package:drift/native.dart';
import 'package:flow_mode/app/constants/app_constants.dart';
import 'package:flow_mode/app/theme/app_theme.dart';
import 'package:flow_mode/core/database/app_database.dart';
import 'package:flow_mode/core/database/database_providers.dart';
import 'package:flow_mode/core/database/seed.dart';
import 'package:flow_mode/core/models/recurrence_models.dart';
import 'package:flow_mode/core/services/google_auth_service.dart';
import 'package:flow_mode/core/services/json_task_import_service.dart';
import 'package:flow_mode/core/services/notification_service.dart';
import 'package:flow_mode/core/services/reminder_sync_coordinator.dart';
import 'package:flow_mode/core/services/scoreboard_sync_service.dart';
import 'package:flow_mode/core/utils/clock_provider.dart';
import 'package:flow_mode/features/scoreboard/domain/scoreboard_models.dart';
import 'package:flow_mode/features/tasks/data/task_repository.dart';
import 'package:flow_mode/features/tasks/presentation/widgets/json_task_import_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

class _NoopNotifClient implements NotificationPlatformClient {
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

class _FakeAuthClient implements GoogleAuthClient {
  _FakeAuthClient(this.user);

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
      user == null ? null : const <String, String>{'Authorization': 'Bearer t'};
}

class _NoopSquadStore implements ScoreboardRemoteStore {
  @override
  Future<bool> createOrVerifySquad(SquadInfo squad) async => true;

  @override
  Future<SquadInfo?> fetchSquadByCode(String code) async => null;

  @override
  Future<int> getSquadMemberCount(String squadCode) async => 0;

  @override
  Future<void> removeSquadMember(
    String squadCode,
    String uid, {
    bool recordKick = false,
    String? targetEmail,
  }) async {}

  @override
  Future<void> clearMemberKicked(
    String squadCode,
    List<String> identifiers,
  ) async {}

  @override
  Future<void> upsertSquadMember(
    String squadCode,
    ScoreboardEntry entry, {
    int? updatedMemberCount,
  }) async {}

  @override
  Stream<List<ScoreboardEntry>> watchSquadMembers(String squadCode) =>
      const Stream<List<ScoreboardEntry>>.empty();
}

void main() {
  group('JsonTaskImportService', () {
    test('batch imports tasks with all fields offline to Drift SQLite', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final fixedNow = DateTime(2026, 11, 29, 10, 0);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await seedDefaultCategories(db);

      final taskRepo = TaskRepository(db: db, nowProvider: () => fixedNow);
      final notifService = NotificationService(client: _NoopNotifClient());
      final reminderCoordinator = ReminderSyncCoordinator(
        taskRepository: taskRepo,
        notificationService: notifService,
      );

      final scoreboardService = ScoreboardSyncService(
        db: db,
        remoteStore: _NoopSquadStore(),
        currentUserReader: () => const GoogleUserSummary(
          id: 'u_json',
          email: 'json@flow.app',
          displayName: 'Karthik',
        ),
        nowProvider: () => fixedNow,
      );
      addTearDown(scoreboardService.dispose);

      final importer = JsonTaskImportService(
        db: db,
        taskRepository: taskRepo,
        reminderSyncCoordinator: reminderCoordinator,
        scoreboardSyncService: scoreboardService,
        nowProvider: () => fixedNow,
      );

      const batchJson = '''[
        {
          "title": "  Write STM32 GPIO register bitmask driver  ",
          "priority": "#HIGH",
          "category": "#Study",
          "dueDate": "2026-11-30",
          "time": "19:30",
          "recurrence": "@daily",
          "notes": "Direct BSRR and MODER register config"
        },
        {
          "title": "Team sprint review",
          "priority": "low",
          "category": "work",
          "dueDate": "tomorrow",
          "time": "09:15",
          "recurrence": "days:mon,wed,fri",
          "notes": "Share demo recording"
        },
        {
          "title": "Weekly groceries",
          "dueDate": "today",
          "recurrence": "weekly"
        }
      ]''';

      final result = await importer.importJson(batchJson);
      expect(result.importedCount, 3);
      expect(result.skippedCount, 0);
      expect(result.errors, isEmpty);

      final allTasks = await taskRepo.getAllTaskItems();
      final byTitle = <String, dynamic>{for (final t in allTasks) t.title: t};

      final stm = allTasks.firstWhere(
        (t) => t.title == 'Write STM32 GPIO register bitmask driver',
      );
      expect(stm.priority, TaskPriority.high);
      expect(stm.category?.id, 'cat_study');
      expect(stm.dueDate, '2026-11-30');
      expect(stm.dueTimeMinutes, 19 * 60 + 30);
      expect(stm.isRecurring, isTrue);
      expect(stm.recurrenceRule?.type, RecurrenceType.daily);
      expect(stm.description, 'Direct BSRR and MODER register config');

      final sprint = allTasks.firstWhere((t) => t.title == 'Team sprint review');
      expect(sprint.priority, TaskPriority.low);
      expect(sprint.category?.id, 'cat_work');
      expect(sprint.dueTimeMinutes, 9 * 60 + 15);
      expect(sprint.recurrenceRule?.type, RecurrenceType.weekly);
      expect(
        sprint.recurrenceRule?.weekdays,
        {DateTime.monday, DateTime.wednesday, DateTime.friday},
      );

      final groceries = allTasks.firstWhere((t) => t.title == 'Weekly groceries');
      expect(groceries.priority, TaskPriority.medium);
      expect(groceries.category?.id, 'cat_personal');
      expect(groceries.recurrenceRule?.type, RecurrenceType.weekly);
      expect(byTitle.keys, contains('Weekly groceries'));
    });

    test('imports minimal single JSON object {"title": "Read"} with defaults offline', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final fixedNow = DateTime(2026, 11, 29, 10, 0);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await seedDefaultCategories(db);

      final taskRepo = TaskRepository(db: db, nowProvider: () => fixedNow);
      final notifService = NotificationService(client: _NoopNotifClient());
      final reminderCoordinator = ReminderSyncCoordinator(
        taskRepository: taskRepo,
        notificationService: notifService,
      );
      final scoreboardService = ScoreboardSyncService(
        db: db,
        remoteStore: _NoopSquadStore(),
        currentUserReader: () => null,
        nowProvider: () => fixedNow,
      );
      addTearDown(scoreboardService.dispose);

      final importer = JsonTaskImportService(
        db: db,
        taskRepository: taskRepo,
        reminderSyncCoordinator: reminderCoordinator,
        scoreboardSyncService: scoreboardService,
        nowProvider: () => fixedNow,
      );

      final result = await importer.importJson('{"title": "Read"}');
      expect(result.importedCount, 1);
      expect(result.skippedCount, 0);
      expect(result.errors, isEmpty);

      final tasks = await taskRepo.getAllTaskItems();
      expect(tasks.length, 1);
      expect(tasks.first.title, 'Read');
      expect(tasks.first.priority, TaskPriority.medium);
      expect(tasks.first.category?.id, 'cat_personal');
      expect(tasks.first.dueDate, '2026-11-29');
      expect(tasks.first.isRecurring, isFalse);
    });

    test('handles malformed JSON and partial item validation errors clearly', () async {
      final fixedNow = DateTime(2026, 11, 29, 10, 0);

      final malformed = JsonTaskImportService.parseJson('{bad json', now: fixedNow);
      expect(malformed.validCount, 0);
      expect(malformed.errors.first, contains('Invalid JSON syntax'));

      final mixed = JsonTaskImportService.parseJson(
        '''[
          {"title": "   "},
          {"title": "Bad time", "time": "25:99"},
          {"title": "Bad date", "dueDate": "2026-02-31"},
          {"title": "Valid task", "priority": "high"}
        ]''',
        now: fixedNow,
      );
      expect(mixed.validCount, 1);
      expect(mixed.skippedCount, 3);
      expect(mixed.validTasks.first.title, 'Valid task');
      expect(mixed.errors[0], contains("Missing or empty required 'title'"));
      expect(mixed.errors[1], contains('Invalid time'));
      expect(mixed.errors[2], contains('Invalid dueDate'));
    });

    testWidgets('JsonTaskImportSheet previews valid count and imports into Drift', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final fixedNow = DateTime(2026, 11, 29, 10, 0);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await seedDefaultCategories(db);
      final authClient = _FakeAuthClient(null);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWith((ref) {
              ref.onDispose(db.close);
              return db;
            }),
            nowProvider.overrideWithValue(() => fixedNow),
            googleAuthClientProvider.overrideWithValue(authClient),
            scoreboardRemoteStoreProvider.overrideWithValue(_NoopSquadStore()),
            notificationPlatformClientProvider
                .overrideWithValue(_NoopNotifClient()),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => showJsonTaskImportSheet(context),
                    child: const Text('Open Import'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Import'));
      await tester.pumpAndSettle();

      expect(find.text('Import Tasks (JSON)'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('json_import_text_field')),
        '[{"title":"Test JSON UI Task","priority":"high","category":"study"}]',
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Ready: 1 valid task'), findsOneWidget);
      expect(find.text('Import 1 Task'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('json_import_submit_button')));
      await tester.pumpAndSettle();

      final saved = await db.taskDao.getActiveOneOffTasks();
      expect(saved.map((r) => r.task.title), contains('Test JSON UI Task'));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
    });
  });
}
