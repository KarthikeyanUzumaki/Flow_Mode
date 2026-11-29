import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flow_mode/app/constants/app_constants.dart';
import 'package:flow_mode/core/database/app_database.dart';
import 'package:flow_mode/core/database/database_providers.dart';
import 'package:flow_mode/core/services/app_preferences_service.dart';
import 'package:flow_mode/core/services/focus_bridge_service.dart';
import 'package:flow_mode/core/services/google_auth_service.dart';
import 'package:flow_mode/core/services/notification_service.dart';
import 'package:flow_mode/core/services/scoreboard_sync_service.dart';
import 'package:flow_mode/core/utils/clock_provider.dart';
import 'package:flow_mode/core/utils/date_time_utils.dart';
import 'package:flow_mode/features/focus/domain/focus_models.dart';
import 'package:flow_mode/features/focus/presentation/focus_providers.dart';
import 'package:flow_mode/features/scoreboard/domain/scoreboard_models.dart';
import 'package:flow_mode/features/tasks/data/task_repository.dart';
import 'package:flow_mode/features/tasks/presentation/tasks_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

class _SwitchableGoogleAuthClient implements GoogleAuthClient {
  GoogleUserSummary? current;
  final StreamController<GoogleUserSummary?> _controller =
      StreamController<GoogleUserSummary?>.broadcast();

  @override
  bool get isConfigured => true;

  @override
  Stream<GoogleUserSummary?> get authStateChanges => _controller.stream;

  @override
  Future<void> initialize() async {}

  @override
  Future<GoogleUserSummary?> attemptLightweightAuthentication() async => current;

  @override
  Future<GoogleUserSummary> signIn({
    List<String> scopeHint = const <String>['email', 'profile'],
  }) async {
    return current!;
  }

  @override
  Future<void> signOut() async {
    current = null;
    _controller.add(null);
  }

  Future<void> switchUser(GoogleUserSummary? nextUser) async {
    current = nextUser;
    _controller.add(nextUser);
  }

  @override
  Future<Map<String, String>?> getAuthHeaders(
    List<String> scopes, {
    bool interactive = false,
  }) async =>
      current == null ? null : const {'Authorization': 'Bearer fake'};

  Future<void> dispose() async {
    await _controller.close();
  }
}

class _SpyWidgetBridgeClient implements FocusBridgeClient {
  final StreamController<FocusBridgeEvent> _controller =
      StreamController<FocusBridgeEvent>.broadcast();
  final List<int> syncedTodaySeconds = <int>[];

  @override
  bool get isSupported => true;

  @override
  Stream<FocusBridgeEvent> get events => _controller.stream;

  @override
  Future<void> acknowledgeJournalEvents(int maxSeq) async {}

  @override
  Future<String?> consumeInitialRoute() async => null;

  @override
  Future<void> discardSession() async {}

  @override
  Future<void> finishSession({int? focusedDurationSeconds}) async {}

  @override
  Future<NativeFocusSnapshot> getState() async =>
      const NativeFocusSnapshot.empty();

  @override
  Future<NativeActiveSessionSnapshot?> pauseSession() async => null;

  @override
  Future<NativeActiveSessionSnapshot?> resumeSession() async => null;

  @override
  Future<NativeActiveSessionSnapshot?> startSession({
    required String sessionId,
    String? taskId,
    String? taskTitle,
    String? categoryId,
    required FocusModeType mode,
    required FocusPhase phase,
    int? targetDurationSeconds,
  }) async =>
      null;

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
    syncedTodaySeconds.add(todayCompletedFocusSeconds);
  }

  Future<void> dispose() async {
    await _controller.close();
  }
}

class _NoopRemoteScoreboardStore implements ScoreboardRemoteStore {
  final Map<String, SquadInfo> _squads = <String, SquadInfo>{};

  @override
  Future<bool> createOrVerifySquad(SquadInfo squad) async {
    _squads[squad.code] = squad;
    return true;
  }

  @override
  Future<SquadInfo?> fetchSquadByCode(String code) async => _squads[code];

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

class _NoopNotifPlatform implements NotificationPlatformClient {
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

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('Multi-account database, preference, focus, and squad isolation', () {
    test(
      'isolates tasks, focus sessions, squads, and sync prefs per signed-in Google account and preserves global UI prefs',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final tempDir =
            await Directory.systemTemp.createTemp('flow_mode_acct_scope_');
        addTearDown(() async {
          for (var i = 0; i < 6; i++) {
            try {
              if (await tempDir.exists()) {
                await tempDir.delete(recursive: true);
              }
              break;
            } catch (_) {
              await Future<void>.delayed(const Duration(milliseconds: 100));
            }
          }
        });

        final fixedNow = DateTime(2026, 11, 28, 14, 0);
        final todayKey = DateTimeUtils.toLocalDateKey(fixedNow);
        const userA = GoogleUserSummary(
          id: 'user_alpha_1',
          email: 'alpha@flow.app',
          displayName: 'Alpha User',
        );
        const userB = GoogleUserSummary(
          id: 'user_beta_2',
          email: 'beta@flow.app',
          displayName: 'Beta User',
        );

        final fakeAuth = _SwitchableGoogleAuthClient()..current = userA;
        final spyBridge = _SpyWidgetBridgeClient();

        final container = ProviderContainer(
          overrides: [
            databaseStorageDirectoryProvider.overrideWithValue(tempDir),
            googleAuthClientProvider.overrideWithValue(fakeAuth),
            focusBridgeClientProvider.overrideWithValue(spyBridge),
            scoreboardRemoteStoreProvider
                .overrideWithValue(_NoopRemoteScoreboardStore()),
            notificationPlatformClientProvider
                .overrideWithValue(_NoopNotifPlatform()),
            nowProvider.overrideWithValue(() => fixedNow),
          ],
        );

        addTearDown(() async {
          container.dispose();
          await Future<void>.delayed(const Duration(milliseconds: 250));
          await fakeAuth.dispose();
          await spyBridge.dispose();
        });

        container.read(googleAuthProvider);
        await Future<void>.delayed(const Duration(milliseconds: 50));

        final tasksSub = container.listen(allTasksProvider, (_, _) {});
        addTearDown(tasksSub.close);

        expect(container.read(activeAccountKeyProvider), 'acct_user_alpha_1');

        // Configure global UI preferences under Account A.
        await container
            .read(appPreferencesProvider.notifier)
            .setThemeMode(ThemeMode.dark);
        await container
            .read(appPreferencesProvider.notifier)
            .setAccentPreset(AppAccentPreset.cobalt);

        // 1. Account A creates a task, logs 45 focus mins, syncs Google Tasks, and creates a squad.
        final repoA = container.read(taskRepositoryProvider);
        await repoA.createOneOffTask(
          title: 'Account A Deep Work',
          dueDate: todayKey,
        );

        final dbA = container.read(appDatabaseProvider);
        final endMs = fixedNow.toUtc().millisecondsSinceEpoch;
        final startMs = endMs - const Duration(minutes: 45).inMilliseconds;
        await dbA.focusDao.insertSession(
          FocusSessionsCompanion.insert(
            id: 'fs_a1',
            sessionMode: 'pomodoro_25_5',
            phase: const Value('focus'),
            status: 'completed',
            startedAt: startMs,
            endedAt: Value(endMs),
            focusedDurationSeconds: const Value(45 * 60),
            localDateStarted: todayKey,
            updatedAt: endMs,
          ),
        );

        final focusStateA = await container.read(focusControllerProvider.future);
        expect(focusStateA.todayFocusedSeconds, 45 * 60);
        expect(spyBridge.syncedTodaySeconds, contains(45 * 60));

        await container.read(scoreboardSyncServiceProvider).createSquad('Alpha Squad');
        await Future<void>.delayed(const Duration(milliseconds: 50));

        final allTasksA = await container.read(taskRepositoryProvider).getAllTaskItems();
        expect(
          allTasksA.map((t) => t.title),
          contains('Account A Deep Work'),
        );
        expect(
          (await container.read(allTasksProvider.future)).map((t) => t.title),
          contains('Account A Deep Work'),
        );
        expect(
          File(p.join(tempDir.path, 'flow_mode_acct_user_alpha_1.sqlite'))
              .existsSync(),
          isTrue,
        );

        // 2. Sign out and switch to Account B -> starts empty with 0 focus mins and 0 squads.
        await container.read(googleAuthProvider.notifier).signOut();
        await Future<void>.delayed(const Duration(milliseconds: 150));

        fakeAuth.current = userB;
        await container.read(googleAuthProvider.notifier).signIn();
        await Future<void>.delayed(const Duration(milliseconds: 150));

        expect(container.read(activeAccountKeyProvider), 'acct_user_beta_2');
        final dbB = container.read(appDatabaseProvider);
        expect(identical(dbA, dbB), isFalse);

        final tasksB = await container.read(allTasksProvider.future);
        expect(tasksB, isEmpty);

        final focusStateB = await container.read(focusControllerProvider.future);
        expect(focusStateB.todayFocusedSeconds, 0);
        expect(spyBridge.syncedTodaySeconds.last, 0);

        final squadsB =
            await container.read(scoreboardSyncServiceProvider).getJoinedSquads();
        expect(squadsB, isEmpty);

        // Global UI preferences remain consistent across account switches.
        final globalPrefsOnB = container.read(appPreferencesProvider);
        expect(globalPrefsOnB.themeMode, ThemeMode.dark);
        expect(globalPrefsOnB.accentPreset, AppAccentPreset.cobalt);

        // Create Account B-only task and squad.
        await container.read(taskRepositoryProvider).createOneOffTask(
              title: 'Account B Exclusive',
              dueDate: todayKey,
            );
        await container.read(scoreboardSyncServiceProvider).createSquad('Beta Squad');
        await Future<void>.delayed(const Duration(milliseconds: 100));

        // 3. Switch back to Account A -> restores Account A's original tasks, 45 mins focus, and Alpha Squad.
        await container.read(googleAuthProvider.notifier).signOut();
        await Future<void>.delayed(const Duration(milliseconds: 150));

        fakeAuth.current = userA;
        await container.read(googleAuthProvider.notifier).signIn();
        await Future<void>.delayed(const Duration(milliseconds: 150));

        expect(container.read(activeAccountKeyProvider), 'acct_user_alpha_1');

        final restoredTasksA = await container.read(allTasksProvider.future);
        expect(
          restoredTasksA.map((t) => t.title),
          contains('Account A Deep Work'),
        );
        expect(restoredTasksA.map((t) => t.title), isNot(contains('Account B Exclusive')));

        final restoredFocusA = await container.read(focusControllerProvider.future);
        expect(restoredFocusA.todayFocusedSeconds, 45 * 60);

        final restoredSquadsA =
            await container.read(scoreboardSyncServiceProvider).getJoinedSquads();
        expect(restoredSquadsA.map((s) => s.name), ['Alpha Squad']);
      },
    );

    test(
      'migrates legacy flow_mode.sqlite cleanly into the first signed-in account file',
      () async {
        final tempDir =
            await Directory.systemTemp.createTemp('flow_mode_legacy_mig_');
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        final legacyFile = File(p.join(tempDir.path, 'flow_mode.sqlite'));
        final legacyDb = AppDatabase.forTesting(NativeDatabase(legacyFile));
        final legacyRepo = TaskRepository(
          db: legacyDb,
          nowProvider: () => DateTime(2026, 11, 28, 10, 0),
        );
        await legacyRepo.createOneOffTask(
          title: 'Legacy Pre-Update Task',
          dueDate: '2026-11-28',
        );
        await legacyDb.close();

        final migratedDb = AppDatabase.forAccount(
          accountKey: 'acct_first_user',
          storageDirectoryOverride: tempDir,
        );
        final rows = await migratedDb.taskDao.getActiveOneOffTasks();
        expect(
          rows.map((r) => r.task.title),
          contains('Legacy Pre-Update Task'),
        );
        await migratedDb.close();
        await Future<void>.delayed(const Duration(milliseconds: 80));

        expect(legacyFile.existsSync(), isFalse);
        expect(
          File(p.join(tempDir.path, 'flow_mode_acct_first_user.sqlite'))
              .existsSync(),
          isTrue,
        );
      },
    );
  });
}
