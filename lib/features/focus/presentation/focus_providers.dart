import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/constants/app_constants.dart';
import '../../../core/database/app_database.dart';
import '../../../core/database/database_providers.dart';
import '../../../core/services/focus_bridge_service.dart';
import '../../../core/services/scoreboard_sync_service.dart';
import '../../../core/utils/clock_provider.dart';
import '../../../core/utils/date_time_utils.dart';
import '../../tasks/domain/task_models.dart';
import '../../tasks/presentation/tasks_providers.dart';
import '../data/focus_engine_repository.dart';
import '../data/focus_stats_repository.dart';
import '../domain/focus_models.dart';

final focusEngineRepositoryProvider = Provider<FocusEngineRepository>((ref) {
  return FocusEngineRepository(
    db: ref.watch(appDatabaseProvider),
    bridge: ref.watch(focusBridgeClientProvider),
    nowProvider: ref.watch(nowProvider),
  );
});

final recentCompletedFocusSessionsProvider =
    StreamProvider<List<FocusSessionRow>>((ref) {
  return ref
      .watch(focusEngineRepositoryProvider)
      .watchRecentCompletedSessions(limit: 12);
});

class FocusController extends AsyncNotifier<FocusUiState> {
  Timer? _tickTimer;
  StreamSubscription<FocusBridgeEvent>? _bridgeSub;
  final Stopwatch _runningStopwatch = Stopwatch();
  int _anchorElapsedSeconds = 0;
  DateTime? _segmentStartClock;
  bool _completingTarget = false;

  @override
  Future<FocusUiState> build() async {
    ref.onDispose(_disposeTimers);
    ref.watch(appDatabaseProvider);
    ref.watch(focusEngineRepositoryProvider);

    final bridge = ref.watch(focusBridgeClientProvider);
    _bridgeSub?.cancel();
    _bridgeSub = bridge.events.listen((event) {
      if (event is FocusJournalBridgeEvent) {
        unawaited(reconcileFromNative());
      }
    });

    // Reactively update recent sessions & today focus total into UI state.
    ref.listen<AsyncValue<List<FocusSessionRow>>>(
      recentCompletedFocusSessionsProvider,
      (_, next) {
        final current = state.value;
        if (current != null && next.hasValue) {
          state = AsyncValue.data(
            current.copyWith(recentSessions: next.value!),
          );
        }
      },
    );

    final initialState = await _loadAndReconcileState();
    _configureTicker(initialState);
    unawaited(_syncWidgetIfIdle(initialState));
    return initialState;
  }

  void _disposeTimers() {
    _tickTimer?.cancel();
    _tickTimer = null;
    _runningStopwatch.stop();
    _bridgeSub?.cancel();
    _bridgeSub = null;
  }

  Future<FocusUiState> _loadAndReconcileState({
    FocusUiState? previous,
    FocusCompletedPrompt? completedPrompt,
    bool preserveIdleSelection = false,
  }) async {
    final repo = ref.read(focusEngineRepositoryProvider);
    final bridge = ref.read(focusBridgeClientProvider);
    final nowFn = ref.read(nowProvider);
    final db = ref.read(appDatabaseProvider);

    final nativeSnapshot = await repo.syncAndRecoverOnStartup();
    final settings = await repo.getPomodoroSettings();
    final dbActive = await repo.getActiveSession();
    final todayKey = DateTimeUtils.toLocalDateKey(nowFn());

    final todaySeconds = await _readTodayFocusedSeconds(todayKey);
    final recent = await db.focusDao.getRecentCompletedSessions(limit: 12);

    if (dbActive != null &&
        (dbActive.status == 'running' || dbActive.status == 'paused')) {
      final mode = FocusModeTypeDbExtension.fromDb(dbActive.sessionMode);
      final phase = FocusPhase.fromDb(dbActive.phase);
      final status = FocusSessionStatus.fromDb(dbActive.status);

      final nativeActive = nativeSnapshot.activeSession;
      final matchesNative =
          nativeActive != null && nativeActive.sessionId == dbActive.id;

      var elapsedSec = dbActive.focusedDurationSeconds;
      var interrupted = false;

      if (matchesNative) {
        elapsedSec = nativeActive.computedFocusedSeconds;
        interrupted = nativeActive.interruptedByReboot;
      } else if (status == FocusSessionStatus.running) {
        final pauses = await repo.getPausesForSession(dbActive.id);
        final nowUtcMs = nowFn().toUtc().millisecondsSinceEpoch;
        var pausedMs = 0;
        for (final p in pauses) {
          if (p.resumedAt != null) {
            pausedMs += (p.resumedAt! - p.pausedAt).clamp(0, 86400000);
          }
        }
        final activeMs = nowUtcMs - dbActive.startedAt - pausedMs;
        elapsedSec = activeMs > 0 ? activeMs ~/ 1000 : dbActive.focusedDurationSeconds;
      } else if (status == FocusSessionStatus.paused &&
          !bridge.isSupported) {
        final pauses = await repo.getPausesForSession(dbActive.id);
        if (pauses.any((p) => p.reason == 'device_reboot' && p.resumedAt == null)) {
          interrupted = true;
        }
      }

      _anchorElapsedSeconds = elapsedSec;
      _segmentStartClock = nowFn();
      _runningStopwatch
        ..reset()
        ..start();

      return FocusUiState(
        activeSessionId: dbActive.id,
        mode: mode,
        phase: phase,
        status: status,
        elapsedSeconds: elapsedSec,
        targetDurationSeconds: dbActive.targetDurationSeconds,
        selectedTaskId: dbActive.taskId,
        selectedTaskTitle: dbActive.taskTitleSnapshot,
        selectedCategoryId: dbActive.categoryIdSnapshot,
        interruptedByReboot: interrupted,
        pomodoroSettings: settings,
        todayFocusedSeconds: todaySeconds,
        recentSessions: recent,
        completedPrompt: completedPrompt,
      );
    }

    final mode = preserveIdleSelection && previous != null
        ? previous.mode
        : settings.defaultMode;
    final selectedTaskId = preserveIdleSelection ? previous?.selectedTaskId : null;
    final selectedTaskTitle =
        preserveIdleSelection ? previous?.selectedTaskTitle : null;
    final selectedCategoryId =
        preserveIdleSelection ? previous?.selectedCategoryId : null;

    _anchorElapsedSeconds = 0;
    _segmentStartClock = null;
    _runningStopwatch
      ..stop()
      ..reset();

    return FocusUiState(
      activeSessionId: null,
      mode: mode,
      phase: FocusPhase.focus,
      status: FocusSessionStatus.completed,
      elapsedSeconds: 0,
      targetDurationSeconds:
          settings.targetDurationSeconds(mode, FocusPhase.focus),
      selectedTaskId: selectedTaskId,
      selectedTaskTitle: selectedTaskTitle,
      selectedCategoryId: selectedCategoryId,
      interruptedByReboot: false,
      pomodoroSettings: settings,
      todayFocusedSeconds: todaySeconds,
      recentSessions: recent,
      completedPrompt: completedPrompt,
    );
  }

  Future<int> _readTodayFocusedSeconds(String todayKey) {
    return ref
        .read(focusStatsRepositoryProvider)
        .getFocusedSecondsForDate(todayKey);
  }

  void _configureTicker(FocusUiState uiState) {
    _tickTimer?.cancel();
    _tickTimer = null;

    if (!uiState.isRunning) {
      _runningStopwatch.stop();
      return;
    }

    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _onTick();
    });
  }

  void _onTick() {
    final current = state.value;
    if (current == null || !current.isRunning || _completingTarget) return;

    final bridge = ref.read(focusBridgeClientProvider);
    final nowFn = ref.read(nowProvider);

    final int deltaSec;
    if (bridge.isSupported) {
      deltaSec = _runningStopwatch.elapsed.inSeconds;
    } else {
      final start = _segmentStartClock ?? nowFn();
      deltaSec = nowFn().difference(start).inSeconds;
    }

    final nextElapsed =
        (_anchorElapsedSeconds + deltaSec).clamp(0, 86400 * 30);

    final target = current.targetDurationSeconds;
    if (target != null && nextElapsed >= target) {
      state = AsyncValue.data(current.copyWith(elapsedSeconds: target));
      unawaited(_completeReachedTarget(current, target));
      return;
    }

    if (nextElapsed != current.elapsedSeconds) {
      state = AsyncValue.data(current.copyWith(elapsedSeconds: nextElapsed));
    }
  }

  Future<void> _completeReachedTarget(
    FocusUiState current,
    int targetSeconds,
  ) async {
    if (_completingTarget || current.activeSessionId == null) return;
    _completingTarget = true;
    try {
      final repo = ref.read(focusEngineRepositoryProvider);
      await repo.finishSession(
        sessionId: current.activeSessionId!,
        focusedSecondsOverride: targetSeconds,
      );
      unawaited(
        ref.read(scoreboardSyncServiceProvider).syncStatsToAllJoinedSquads(),
      );

      final nextPrompt = current.phase == FocusPhase.focus &&
              current.mode.isPomodoro
          ? FocusCompletedPrompt(
              completedPhase: FocusPhase.focus,
              mode: current.mode,
              focusedSeconds: targetSeconds,
              taskId: current.selectedTaskId,
              taskTitle: current.selectedTaskTitle,
              categoryId: current.selectedCategoryId,
              suggestedBreakSeconds: current.pomodoroSettings
                  .targetDurationSeconds(current.mode, FocusPhase.breakPhase),
            )
          : FocusCompletedPrompt(
              completedPhase: current.phase,
              mode: current.mode,
              focusedSeconds: targetSeconds,
              taskId: current.selectedTaskId,
              taskTitle: current.selectedTaskTitle,
              categoryId: current.selectedCategoryId,
              suggestedBreakSeconds: null,
            );

      final refreshed = await _loadAndReconcileState(
        previous: current,
        completedPrompt: nextPrompt,
        preserveIdleSelection: true,
      );
      _configureTicker(refreshed);
      state = AsyncValue.data(refreshed);
      await _syncWidgetIfIdle(refreshed);
    } finally {
      _completingTarget = false;
    }
  }

  Future<void> reconcileFromNative() async {
    final prev = state.value;
    final refreshed = await _loadAndReconcileState(
      previous: prev,
      preserveIdleSelection: prev != null && !prev.hasActiveSession,
    );
    _configureTicker(refreshed);
    state = AsyncValue.data(refreshed);
    await _syncWidgetIfIdle(refreshed);
  }

  Future<void> selectMode(FocusModeType mode) async {
    final current = state.value;
    if (current == null || current.hasActiveSession) return;

    final updatedSettings = current.pomodoroSettings.copyWith(defaultMode: mode);
    await ref.read(focusEngineRepositoryProvider).savePomodoroSettings(
          updatedSettings,
        );

    final updated = current.copyWith(
      mode: mode,
      pomodoroSettings: updatedSettings,
      targetDurationSeconds:
          updatedSettings.targetDurationSeconds(mode, FocusPhase.focus),
      clearTargetDuration: mode == FocusModeType.stopwatch,
      clearCompletedPrompt: true,
    );
    state = AsyncValue.data(updated);
    await _syncWidgetIfIdle(updated);
  }

  Future<void> updateCustomPomodoro({
    required int focusMinutes,
    required int breakMinutes,
  }) async {
    final current = state.value;
    if (current == null) return;

    final updatedSettings = current.pomodoroSettings.copyWith(
      defaultMode: FocusModeType.pomodoroCustom,
      customFocusMinutes: focusMinutes.clamp(1, 180),
      customBreakMinutes: breakMinutes.clamp(1, 60),
    );
    await ref.read(focusEngineRepositoryProvider).savePomodoroSettings(
          updatedSettings,
        );

    if (current.hasActiveSession) {
      state = AsyncValue.data(
        current.copyWith(pomodoroSettings: updatedSettings),
      );
      return;
    }

    final updated = current.copyWith(
      mode: FocusModeType.pomodoroCustom,
      pomodoroSettings: updatedSettings,
      targetDurationSeconds: updatedSettings.targetDurationSeconds(
        FocusModeType.pomodoroCustom,
        FocusPhase.focus,
      ),
      clearCompletedPrompt: true,
    );
    state = AsyncValue.data(updated);
    await _syncWidgetIfIdle(updated);
  }

  Future<void> selectTask(TaskItem? task) async {
    final current = state.value;
    if (current == null || current.hasActiveSession) return;

    final updated = task == null
        ? current.copyWith(clearSelectedTask: true)
        : current.copyWith(
            selectedTaskId: task.taskId,
            selectedTaskTitle: task.title,
            selectedCategoryId: task.category?.id,
          );
    state = AsyncValue.data(updated);
    await _syncWidgetIfIdle(updated);
  }

  Future<void> preselectTaskById(String taskId) async {
    final current = state.value ?? await future;
    if (current.hasActiveSession) return;

    final tasks = await ref.read(allTasksProvider.future);
    final match = tasks.cast<TaskItem?>().firstWhere(
          (t) => t!.taskId == taskId,
          orElse: () => null,
        );
    if (match != null) {
      await selectTask(match);
    }
  }

  Future<void> startFocus({FocusPhase phase = FocusPhase.focus}) async {
    final current = state.value ?? await future;
    if (current.hasActiveSession) return;

    final repo = ref.read(focusEngineRepositoryProvider);
    final nowFn = ref.read(nowProvider);
    final targetSeconds = current.pomodoroSettings.targetDurationSeconds(
      current.mode,
      phase,
    );

    final row = await repo.startSession(
      taskId: phase == FocusPhase.focus ? current.selectedTaskId : null,
      taskTitle: phase == FocusPhase.focus
          ? current.selectedTaskTitle
          : '${current.mode.label} Break',
      categoryId: phase == FocusPhase.focus ? current.selectedCategoryId : null,
      mode: current.mode,
      phase: phase,
      targetDurationSeconds: targetSeconds,
    );

    _anchorElapsedSeconds = 0;
    _segmentStartClock = nowFn();
    _runningStopwatch
      ..reset()
      ..start();

    final next = current.copyWith(
      activeSessionId: row.id,
      phase: phase,
      status: FocusSessionStatus.running,
      elapsedSeconds: 0,
      targetDurationSeconds: targetSeconds,
      clearTargetDuration: targetSeconds == null,
      interruptedByReboot: false,
      clearCompletedPrompt: true,
    );
    _configureTicker(next);
    state = AsyncValue.data(next);
  }

  Future<void> startBreakFromPrompt() async {
    final current = state.value;
    if (current == null || current.hasActiveSession) return;
    await startFocus(phase: FocusPhase.breakPhase);
  }

  void dismissCompletedPrompt() {
    final current = state.value;
    if (current == null || current.completedPrompt == null) return;
    state = AsyncValue.data(current.copyWith(clearCompletedPrompt: true));
  }

  Future<void> pause() async {
    final current = state.value;
    if (current == null || !current.isRunning || current.activeSessionId == null) {
      return;
    }

    final repo = ref.read(focusEngineRepositoryProvider);
    await repo.pauseSession(
      sessionId: current.activeSessionId!,
      focusedSecondsOverride: current.elapsedSeconds,
    );
    unawaited(
      ref.read(scoreboardSyncServiceProvider).syncStatsToAllJoinedSquads(),
    );

    _runningStopwatch.stop();
    _anchorElapsedSeconds = current.elapsedSeconds;

    final next = current.copyWith(
      status: FocusSessionStatus.paused,
      interruptedByReboot: false,
    );
    _configureTicker(next);
    state = AsyncValue.data(next);
  }

  Future<void> resume() async {
    final current = state.value;
    if (current == null || !current.isPaused || current.activeSessionId == null) {
      return;
    }

    final repo = ref.read(focusEngineRepositoryProvider);
    final nowFn = ref.read(nowProvider);
    await repo.resumeSession(sessionId: current.activeSessionId!);

    _anchorElapsedSeconds = current.elapsedSeconds;
    _segmentStartClock = nowFn();
    _runningStopwatch
      ..reset()
      ..start();

    final next = current.copyWith(
      status: FocusSessionStatus.running,
      interruptedByReboot: false,
    );
    _configureTicker(next);
    state = AsyncValue.data(next);
  }

  Future<void> finish() async {
    final current = state.value;
    if (current == null || !current.hasActiveSession || current.activeSessionId == null) {
      return;
    }

    final repo = ref.read(focusEngineRepositoryProvider);
    await repo.finishSession(
      sessionId: current.activeSessionId!,
      focusedSecondsOverride: current.elapsedSeconds,
    );
    unawaited(
      ref.read(scoreboardSyncServiceProvider).syncCurrentUserStats(),
    );

    final refreshed = await _loadAndReconcileState(
      previous: current,
      preserveIdleSelection: true,
    );
    _configureTicker(refreshed);
    state = AsyncValue.data(refreshed);
    await _syncWidgetIfIdle(refreshed);
  }

  Future<void> discard() async {
    final current = state.value;
    if (current == null || !current.hasActiveSession || current.activeSessionId == null) {
      return;
    }

    final repo = ref.read(focusEngineRepositoryProvider);
    await repo.discardSession(sessionId: current.activeSessionId!);

    final refreshed = await _loadAndReconcileState(
      previous: current,
      preserveIdleSelection: true,
    );
    _configureTicker(refreshed);
    state = AsyncValue.data(refreshed);
    await _syncWidgetIfIdle(refreshed);
  }

  Future<void> _syncWidgetIfIdle(FocusUiState uiState) async {
    if (uiState.hasActiveSession) return;
    await ref.read(focusEngineRepositoryProvider).syncIdleWidgetConfig(
          selectedTaskId: uiState.selectedTaskId,
          selectedTaskTitle: uiState.selectedTaskTitle,
          selectedCategoryId: uiState.selectedCategoryId,
          todayCompletedFocusSeconds: uiState.todayFocusedSeconds,
          settings: uiState.pomodoroSettings,
        );
  }
}

final focusControllerProvider =
    AsyncNotifierProvider<FocusController, FocusUiState>(FocusController.new);
