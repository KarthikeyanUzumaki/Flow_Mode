import 'dart:convert';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flow_mode/app/app.dart';
import 'package:flow_mode/app/constants/app_constants.dart';
import 'package:flow_mode/core/database/app_database.dart';
import 'package:flow_mode/core/database/database_providers.dart';
import 'package:flow_mode/core/models/recurrence_models.dart';
import 'package:flow_mode/core/services/backup_file_service.dart';

import 'helpers/test_app_helpers.dart';
import 'package:flow_mode/core/services/focus_bridge_service.dart';
import 'package:flow_mode/core/services/notification_service.dart';
import 'package:flow_mode/core/utils/clock_provider.dart';
import 'package:flow_mode/features/calendar/data/calendar_preferences_repository.dart';
import 'package:flow_mode/features/calendar/domain/calendar_models.dart';
import 'package:flow_mode/features/focus/data/focus_engine_repository.dart';
import 'package:flow_mode/features/focus/domain/focus_models.dart';
import 'package:flow_mode/features/settings/data/backup_repository.dart';
import 'package:flow_mode/features/settings/domain/backup_models.dart';
import 'package:flow_mode/features/settings/domain/csv_exporter.dart';
import 'package:flow_mode/features/tasks/data/category_repository.dart';
import 'package:flow_mode/features/tasks/data/task_repository.dart';
import 'package:flow_mode/features/today/data/goal_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/timezone.dart' as tz;

class _FakeBackupFileClient implements BackupFileClient {
  @override
  bool isSupported = true;

  final List<({String fileName, String mimeType, String content})> savedDocs =
      <({String fileName, String mimeType, String content})>[];
  final List<({String fileName, String mimeType, String content})> sharedDocs =
      <({String fileName, String mimeType, String content})>[];

  BackupPickOutcome nextPick = const BackupPickOutcome(picked: false);

  @override
  Future<BackupSaveOutcome> saveDocument({
    required String fileName,
    required String mimeType,
    required String content,
  }) async {
    savedDocs.add((fileName: fileName, mimeType: mimeType, content: content));
    return BackupSaveOutcome(saved: true, fileName: fileName);
  }

  @override
  Future<BackupPickOutcome> pickDocument() async => nextPick;

  @override
  Future<bool> shareFile({
    required String fileName,
    required String mimeType,
    required String content,
    String? subject,
  }) async {
    sharedDocs.add((fileName: fileName, mimeType: mimeType, content: content));
    return true;
  }
}

class _FakeScheduledEntry {
  _FakeScheduledEntry({required this.id, required this.title});
  final int id;
  final String title;
}

class _FakeNotificationPlatformClient implements NotificationPlatformClient {
  @override
  bool isSupported = true;

  final Map<int, _FakeScheduledEntry> scheduled = <int, _FakeScheduledEntry>{};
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
    scheduled[id] = _FakeScheduledEntry(id: id, title: title);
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

class _SpyFocusBridgeClient extends NoopFocusBridgeClient {
  int discardCalls = 0;
  int syncConfigCalls = 0;

  @override
  Future<void> discardSession() async {
    discardCalls++;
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
    syncConfigCalls++;
  }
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

  group('Phase 7 JSON Backup & Full-Replacement Restore', () {
    test('exports all tables and restores accurately across databases', () async {
      final fixedNow = DateTime(2026, 11, 27, 15, 30);
      final sourceDb = openMemoryDb();
      final targetDb = openMemoryDb();
      addTearDown(() async {
        await sourceDb.close();
        await targetDb.close();
      });

      final categoryRepo =
          CategoryRepository(db: sourceDb, nowProvider: () => fixedNow);
      final taskRepo = TaskRepository(db: sourceDb, nowProvider: () => fixedNow);
      final focusRepo = FocusEngineRepository(
        db: sourceDb,
        bridge: NoopFocusBridgeClient(),
        nowProvider: () => fixedNow,
      );
      final goalRepo = GoalRepository(db: sourceDb, nowProvider: () => fixedNow);
      final calPrefs = CalendarPreferencesRepository(
        db: sourceDb,
        nowProvider: () => fixedNow,
      );

      final customCat = await categoryRepo.createCategory(
        name: 'Research 🎯',
        colour: 0xFF4466CC,
      );
      await goalRepo.setDailyGoal(
        dateKey: '2026-11-27',
        focusGoalMinutes: 150,
        taskGoalCount: 4,
      );
      await calPrefs.setWeekStartDay(WeekStartDay.sunday);
      await focusRepo.savePomodoroSettings(
        const PomodoroSettings(
          defaultMode: FocusModeType.pomodoroCustom,
          customFocusMinutes: 40,
          customBreakMinutes: 8,
        ),
      );

      final oneOffId = await taskRepo.createOneOffTask(
        title: 'Write "Phase 7" spec, please',
        description: 'Offline export & restore',
        dueDate: '2026-11-28',
        dueTimeMinutes: 10 * 60 + 15,
        estimatedMinutes: 45,
        priority: TaskPriority.high,
        categoryId: customCat.id,
        reminderOffsetMinutes: 15,
      );
      await taskRepo.completeOneOffTask(oneOffId);

      final habitId = await taskRepo.createRecurringTask(
        title: 'Daily Review',
        priority: TaskPriority.medium,
        categoryId: customCat.id,
        recurrenceRule: RecurrenceRuleSpec(
          type: RecurrenceType.daily,
          startDate: '2026-11-26',
        ),
      );
      final habitItem = (await taskRepo.getAllTaskItems())
          .firstWhere((t) => t.taskId == habitId);
      await taskRepo.completeOccurrence(habitItem.occurrenceId!);

      final s1 = await focusRepo.startSession(
        taskId: oneOffId,
        taskTitle: 'Write "Phase 7" spec, please',
        categoryId: customCat.id,
        mode: FocusModeType.pomodoro25,
        phase: FocusPhase.focus,
        targetDurationSeconds: 1500,
      );
      await focusRepo.pauseSession(sessionId: s1.id, focusedSecondsOverride: 600);
      await focusRepo.resumeSession(sessionId: s1.id);
      await focusRepo.finishSession(sessionId: s1.id, focusedSecondsOverride: 1500);

      final sourceBackupRepo = BackupRepository(
        db: sourceDb,
        nowProvider: () => fixedNow,
      );
      final exportedJson = await sourceBackupRepo.exportBackupJson(
        reminderStatus: const NotificationStatusSnapshot(
          isSupportedPlatform: true,
          notificationsEnabled: true,
          exactAlarmsAllowed: false,
          usedInexactFallback: true,
          scheduledCount: 1,
          timezoneName: 'Asia/Calcutta',
        ),
      );

      final decoded = jsonDecode(exportedJson) as Map<String, dynamic>;
      expect(decoded['format'], 'flow_mode_backup');
      expect(decoded['backupVersion'], 1);
      expect(decoded['dbSchemaVersion'], 1);
      expect(decoded['exportedAtUtcMs'], isA<int>());
      expect(decoded['timezone'], 'Asia/Calcutta');
      expect(decoded['reminderConfig'], isA<Map<String, dynamic>>());

      // Populate conflicting stale data in targetDb before full-replacement restore.
      final targetTaskRepo =
          TaskRepository(db: targetDb, nowProvider: () => fixedNow);
      await targetTaskRepo.createOneOffTask(
        title: 'Stale Pre-Restore Task',
        dueDate: '2026-11-27',
      );

      final targetBackupRepo = BackupRepository(
        db: targetDb,
        nowProvider: () => fixedNow,
      );
      final validated = targetBackupRepo.validateBackupJson(exportedJson);
      await targetBackupRepo.restoreFromValidatedBackup(validated);

      // Verify stale data replaced and every table matches sourceDb.
      final restoredTasks = await targetDb.select(targetDb.tasks).get();
      expect(
        restoredTasks.map((t) => t.title),
        isNot(contains('Stale Pre-Restore Task')),
      );
      expect(
        restoredTasks.length,
        (await sourceDb.select(sourceDb.tasks).get()).length,
      );

      expect(
        (await targetDb.select(targetDb.categories).get()).length,
        (await sourceDb.select(sourceDb.categories).get()).length,
      );
      expect(
        (await targetDb.select(targetDb.recurrenceRules).get()).length,
        (await sourceDb.select(sourceDb.recurrenceRules).get()).length,
      );
      expect(
        (await targetDb.select(targetDb.taskOccurrences).get()).length,
        (await sourceDb.select(sourceDb.taskOccurrences).get()).length,
      );
      expect(
        (await targetDb.select(targetDb.reminders).get()).length,
        (await sourceDb.select(sourceDb.reminders).get()).length,
      );
      expect(
        (await targetDb.select(targetDb.focusSessions).get()).length,
        (await sourceDb.select(sourceDb.focusSessions).get()).length,
      );
      expect(
        (await targetDb.select(targetDb.focusPauses).get()).length,
        (await sourceDb.select(sourceDb.focusPauses).get()).length,
      );
      expect(
        (await targetDb.select(targetDb.dailyGoals).get()).length,
        (await sourceDb.select(sourceDb.dailyGoals).get()).length,
      );
      expect(
        (await targetDb.select(targetDb.activityRecords).get()).length,
        (await sourceDb.select(sourceDb.activityRecords).get()).length,
      );
      expect(
        await targetDb.activityDao
            .getPreference(CalendarPreferencesRepository.weekStartDayKey),
        'sunday',
      );
    });

    test('rejects corrupted JSON, incompatible schema, duplicate IDs, and rolls back cleanly on TX failure', () async {
      final db = openMemoryDb();
      addTearDown(db.close);
      final now = DateTime(2026, 11, 27, 10, 0);
      final taskRepo = TaskRepository(db: db, nowProvider: () => now);
      final backupRepo = BackupRepository(db: db, nowProvider: () => now);

      await taskRepo.createOneOffTask(
        title: 'Safe Existing Task',
        dueDate: '2026-11-27',
      );
      final validJson = await backupRepo.exportBackupJson();
      final validMap = jsonDecode(validJson) as Map<String, dynamic>;

      expect(
        () => backupRepo.validateBackupJson('{corrupt json'),
        throwsA(isA<BackupValidationException>()),
      );

      // Incompatible future schemaVersion
      final badSchema = Map<String, dynamic>.from(validMap)
        ..['dbSchemaVersion'] = 99;
      expect(
        () => backupRepo.validateBackupJson(jsonEncode(badSchema)),
        throwsA(isA<BackupValidationException>()),
      );

      // Duplicate task ID
      final dupTaskMap = jsonDecode(validJson) as Map<String, dynamic>;
      final dupTasks = (dupTaskMap['data']['tasks'] as List).cast<dynamic>();
      dupTasks.add(Map<String, dynamic>.from(dupTasks.first as Map));
      expect(
        () => backupRepo.validateBackupJson(jsonEncode(dupTaskMap)),
        throwsA(isA<BackupValidationException>()),
      );

      // Duplicate case-insensitive category name
      final dupCatMap = jsonDecode(validJson) as Map<String, dynamic>;
      final dupCats = (dupCatMap['data']['categories'] as List).cast<dynamic>();
      final clonedCat = Map<String, dynamic>.from(dupCats.first as Map);
      clonedCat['id'] = 'other-cat-id';
      clonedCat['name'] = (clonedCat['name'] as String).toUpperCase();
      dupCats.add(clonedCat);
      expect(
        () => backupRepo.validateBackupJson(jsonEncode(dupCatMap)),
        throwsA(isA<BackupValidationException>()),
      );

      // Simulate mid-transaction DB failure -> SQLite rolls back completely!
      final replacementTasks =
          (validMap['data']['tasks'] as List).cast<dynamic>();
      replacementTasks.clear();
      final emptyTasksBundle =
          backupRepo.validateBackupJson(jsonEncode(validMap));
      await expectLater(
        () => backupRepo.restoreFromValidatedBackup(
          emptyTasksBundle,
          beforeCommitHookForTest: () async {
            throw StateError('Simulated disk write failure mid-transaction');
          },
        ),
        throwsStateError,
      );

      // Verify existing task survived untouched!
      final remaining = await db.select(db.tasks).get();
      expect(remaining.length, 1);
      expect(remaining.first.title, 'Safe Existing Task');
    });

    test('normalizes exported running focus session to paused upon restore', () async {
      final now = DateTime(2026, 11, 27, 14, 0);
      final db = openMemoryDb();
      addTearDown(db.close);
      final focusRepo = FocusEngineRepository(
        db: db,
        bridge: NoopFocusBridgeClient(),
        nowProvider: () => now,
      );
      final backupRepo = BackupRepository(db: db, nowProvider: () => now);

      await focusRepo.startSession(
        mode: FocusModeType.stopwatch,
        phase: FocusPhase.focus,
      );
      final exported = await backupRepo.exportBackupJson();
      final bundle = backupRepo.validateBackupJson(exported);
      await backupRepo.restoreFromValidatedBackup(bundle);

      final restoredSessions = await db.select(db.focusSessions).get();
      expect(restoredSessions.length, 1);
      expect(restoredSessions.first.status, 'paused');
    });
  });

  group('Phase 7 UTF-8 CSV Exports', () {
    test('escapes RFC 4180 commas/quotes/newlines & produces accurate CSV datasets', () async {
      expect(CsvExporter.escapeField('plain'), 'plain');
      expect(
        CsvExporter.escapeField('Task, "Alpha"\nLine 2'),
        '"Task, ""Alpha""\nLine 2"',
      );

      final now = DateTime(2026, 11, 27, 20, 0);
      final db = openMemoryDb();
      addTearDown(db.close);
      final catRepo = CategoryRepository(db: db, nowProvider: () => now);
      final taskRepo = TaskRepository(db: db, nowProvider: () => now);
      final goalRepo = GoalRepository(db: db, nowProvider: () => now);
      final backupRepo = BackupRepository(db: db, nowProvider: () => now);

      final cat = await catRepo.createCategory(name: 'Ops, QA', colour: 0xFF3377AA);
      await goalRepo.setDailyGoal(dateKey: '2026-11-27', focusGoalMinutes: 30);

      final createdId = await taskRepo.createOneOffTask(
        title: 'Fix "Quote, Bug"\nUrgent',
        description: 'Verify UTF-8 ✅',
        dueDate: '2026-11-27',
        dueTimeMinutes: 9 * 60 + 5,
        estimatedMinutes: 30,
        priority: TaskPriority.high,
        categoryId: cat.id,
      );
      await taskRepo.completeOneOffTask(createdId);

      // Insert a completed 35m focus session with a 5m pause (net 35m >= 30m goal).
      final startMs = DateTime(2026, 11, 27, 10, 0).toUtc().millisecondsSinceEpoch;
      final pauseMs = DateTime(2026, 11, 27, 10, 15).toUtc().millisecondsSinceEpoch;
      final resumeMs = DateTime(2026, 11, 27, 10, 20).toUtc().millisecondsSinceEpoch;
      final endMs = DateTime(2026, 11, 27, 10, 40).toUtc().millisecondsSinceEpoch;
      await db.into(db.focusSessions).insert(
        FocusSessionsCompanion.insert(
          id: 'csv-s1',
          taskId: Value(createdId),
          taskTitleSnapshot: const Value('Fix "Quote, Bug"\nUrgent'),
          categoryIdSnapshot: Value(cat.id),
          sessionMode: 'stopwatch',
          startedAt: startMs,
          endedAt: Value(endMs),
          focusedDurationSeconds: const Value(35 * 60),
          status: 'completed',
          localDateStarted: '2026-11-27',
          updatedAt: endMs,
        ),
      );
      await db.into(db.focusPauses).insert(
        FocusPausesCompanion.insert(
          id: 'csv-p1',
          sessionId: 'csv-s1',
          pausedAt: pauseMs,
          resumedAt: Value(resumeMs),
        ),
      );

      final tasksCsv = await backupRepo.exportCsv(CsvExportKind.tasksHistory);
      expect(tasksCsv, startsWith('record_type,task_id,occurrence_id,'));
      expect(tasksCsv, contains('"Fix ""Quote, Bug""\nUrgent"'));
      expect(tasksCsv, contains('"Ops, QA"'));
      expect(tasksCsv, contains('Verify UTF-8 ✅'));
      expect(utf8.decode(CsvExporter.encodeUtf8(tasksCsv)), tasksCsv);

      final focusCsv = await backupRepo.exportCsv(CsvExportKind.focusSessions);
      expect(focusCsv, startsWith('session_id,local_date_started,'));
      expect(focusCsv, contains(',2100,1,300'));

      final summaryCsv = await backupRepo.exportCsv(CsvExportKind.dailySummary);
      expect(summaryCsv, startsWith('date,completed_tasks_count,'));
      expect(summaryCsv, contains('2026-11-27,1,1,0,1,2100,35.0,30,true'));
    });
  });

  group('Phase 7 Settings UI, Reminder & Widget Reconciliation Tests', () {
    testWidgets('Settings Backup & Data exports JSON/CSV, rejects invalid JSON, restores & reconciles reminders', (tester) async {
      final now = DateTime(2026, 11, 27, 12, 0);
      final sourceDb = openMemoryDb();
      final appDb = openMemoryDb();
      addTearDown(sourceDb.close);

      // Prepare external valid backup JSON containing a future reminder task.
      final sourceTaskRepo =
          TaskRepository(db: sourceDb, nowProvider: () => now);
      await sourceTaskRepo.createOneOffTask(
        title: 'Restored Reminder Task',
        dueDate: '2026-11-28',
        dueTimeMinutes: 14 * 60,
        priority: TaskPriority.high,
        reminderOffsetMinutes: 15,
      );
      final validBackupJson = await BackupRepository(
        db: sourceDb,
        nowProvider: () => now,
      ).exportBackupJson();

      final fakeFiles = _FakeBackupFileClient();
      final fakeNotif = _FakeNotificationPlatformClient();
      fakeNotif.scheduled[99999] =
          _FakeScheduledEntry(id: 99999, title: 'Stale Pre-Restore Alarm');
      final spyBridge = _SpyFocusBridgeClient();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            nowProvider.overrideWithValue(() => now),
            appDatabaseProvider.overrideWith((ref) {
              ref.onDispose(appDb.close);
              return appDb;
            }),
            backupFileClientProvider.overrideWithValue(fakeFiles),
            notificationPlatformClientProvider.overrideWithValue(fakeNotif),
            focusBridgeClientProvider.overrideWithValue(spyBridge),
          ],
          child: const FlowModeApp(),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Settings tab and open Backup & Data section.
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('settings_tab_backup')));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Last backup: Not yet exported'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Last backup: Not yet exported'), findsOneWidget);

      // 1. Export full backup -> Save to device
      await tester.tap(find.text('Export full backup'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save to device'));
      await tester.pumpAndSettle();

      expect(fakeFiles.savedDocs.length, 1);
      expect(fakeFiles.savedDocs.first.fileName, endsWith('.json'));
      expect(find.textContaining('Last backup: Fri, 27 Nov 2026'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      // 2. Export CSV report -> Share file
      await tester.scrollUntilVisible(
        find.text('Export productivity summary CSV'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Export productivity summary CSV'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Share file'));
      await tester.pumpAndSettle();
      expect(fakeFiles.sharedDocs.length, 1);
      expect(fakeFiles.sharedDocs.first.fileName, endsWith('.csv'));

      // 3. Invalid JSON restore rejection
      fakeFiles.nextPick = const BackupPickOutcome(
        picked: true,
        fileName: 'bad.json',
        content: '{"format":"wrong"}',
      );
      await tester.scrollUntilVisible(
        find.text('Restore backup'),
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Restore backup'));
      await tester.pumpAndSettle();
      expect(find.text('Invalid backup file'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      // 4. Valid backup restore with explicit confirmation + reminder & widget sync
      fakeFiles.nextPick = BackupPickOutcome(
        picked: true,
        fileName: 'good_backup.json',
        content: validBackupJson,
      );
      await tester.tap(find.text('Restore backup'));
      await tester.pumpAndSettle();
      expect(find.text('Replace data with backup?'), findsOneWidget);
      expect(find.textContaining('Full replacement restore'), findsOneWidget);

      await tester.tap(find.text('Restore & replace'));
      await tester.pumpAndSettle();

      expect(spyBridge.discardCalls, greaterThanOrEqualTo(1));
      expect(fakeNotif.cancelledIds, contains(99999));
      expect(fakeNotif.scheduled.length, 1);
      expect(
        fakeNotif.scheduled.values.single.title,
        'Restored Reminder Task',
      );

      // Verify compact 320dp layout fits Settings Backup & Data cleanly
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await disposeTree(tester);
    });
  });
}
