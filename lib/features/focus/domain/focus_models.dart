import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../../app/constants/app_constants.dart';
import '../../../core/database/app_database.dart';

enum FocusPhase {
  focus('focus'),
  breakPhase('break');

  const FocusPhase(this.dbValue);
  final String dbValue;

  static FocusPhase fromDb(String value) {
    return value == 'break' ? FocusPhase.breakPhase : FocusPhase.focus;
  }
}

enum FocusSessionStatus {
  running('running'),
  paused('paused'),
  completed('completed'),
  discarded('discarded');

  const FocusSessionStatus(this.dbValue);
  final String dbValue;

  bool get isActive =>
      this == FocusSessionStatus.running || this == FocusSessionStatus.paused;

  static FocusSessionStatus fromDb(String value) {
    return FocusSessionStatus.values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () => FocusSessionStatus.paused,
    );
  }
}

extension FocusModeTypeDbExtension on FocusModeType {
  String get dbValue => switch (this) {
        FocusModeType.stopwatch => 'stopwatch',
        FocusModeType.pomodoro25 => 'pomodoro_25_5',
        FocusModeType.pomodoro50 => 'pomodoro_50_10',
        FocusModeType.pomodoroCustom => 'pomodoro_custom',
      };

  bool get isPomodoro => this != FocusModeType.stopwatch;

  static FocusModeType fromDb(String? value) {
    return switch (value) {
      'pomodoro_25_5' => FocusModeType.pomodoro25,
      'pomodoro_50_10' => FocusModeType.pomodoro50,
      'pomodoro_custom' => FocusModeType.pomodoroCustom,
      _ => FocusModeType.stopwatch,
    };
  }
}

@immutable
class PomodoroSettings {
  const PomodoroSettings({
    this.defaultMode = FocusModeType.pomodoro25,
    this.customFocusMinutes = 25,
    this.customBreakMinutes = 5,
  });

  final FocusModeType defaultMode;
  final int customFocusMinutes;
  final int customBreakMinutes;

  int? targetDurationSeconds(FocusModeType mode, FocusPhase phase) {
    return switch (mode) {
      FocusModeType.stopwatch => null,
      FocusModeType.pomodoro25 =>
        (phase == FocusPhase.focus ? 25 : 5) * 60,
      FocusModeType.pomodoro50 =>
        (phase == FocusPhase.focus ? 50 : 10) * 60,
      FocusModeType.pomodoroCustom => (phase == FocusPhase.focus
              ? customFocusMinutes.clamp(1, 180)
              : customBreakMinutes.clamp(1, 60)) *
          60,
    };
  }

  PomodoroSettings copyWith({
    FocusModeType? defaultMode,
    int? customFocusMinutes,
    int? customBreakMinutes,
  }) {
    return PomodoroSettings(
      defaultMode: defaultMode ?? this.defaultMode,
      customFocusMinutes: customFocusMinutes ?? this.customFocusMinutes,
      customBreakMinutes: customBreakMinutes ?? this.customBreakMinutes,
    );
  }
}

@immutable
class NativeActiveSessionSnapshot {
  const NativeActiveSessionSnapshot({
    required this.sessionId,
    required this.taskId,
    required this.taskTitle,
    required this.categoryId,
    required this.mode,
    required this.phase,
    required this.targetDurationSeconds,
    required this.status,
    required this.bootCount,
    required this.startedAtWallUtcMs,
    required this.segmentStartElapsedMs,
    required this.accumulatedFocusedBeforeSegmentMs,
    required this.lastKnownElapsedMs,
    required this.lastKnownWallUtcMs,
    required this.localDateStarted,
    required this.interruptedByReboot,
    required this.computedFocusedMs,
  });

  final String sessionId;
  final String? taskId;
  final String? taskTitle;
  final String? categoryId;
  final FocusModeType mode;
  final FocusPhase phase;
  final int? targetDurationSeconds;
  final FocusSessionStatus status;
  final int bootCount;
  final int startedAtWallUtcMs;
  final int segmentStartElapsedMs;
  final int accumulatedFocusedBeforeSegmentMs;
  final int lastKnownElapsedMs;
  final int lastKnownWallUtcMs;
  final String localDateStarted;
  final bool interruptedByReboot;
  final int computedFocusedMs;

  int get computedFocusedSeconds =>
      (computedFocusedMs ~/ 1000).clamp(0, 86400 * 30);

  factory NativeActiveSessionSnapshot.fromJson(Map<String, dynamic> map) {
    return NativeActiveSessionSnapshot(
      sessionId: map['sessionId'] as String,
      taskId: map['taskId'] as String?,
      taskTitle: map['taskTitle'] as String?,
      categoryId: map['categoryId'] as String?,
      mode: FocusModeTypeDbExtension.fromDb(map['sessionMode'] as String?),
      phase: FocusPhase.fromDb(map['phase'] as String? ?? 'focus'),
      targetDurationSeconds: (map['targetDurationSeconds'] as num?)?.toInt(),
      status: FocusSessionStatus.fromDb(map['status'] as String? ?? 'paused'),
      bootCount: (map['bootCount'] as num?)?.toInt() ?? -1,
      startedAtWallUtcMs: (map['startedAtWallUtcMs'] as num).toInt(),
      segmentStartElapsedMs: (map['segmentStartElapsedMs'] as num).toInt(),
      accumulatedFocusedBeforeSegmentMs:
          (map['accumulatedFocusedBeforeSegmentMs'] as num?)?.toInt() ?? 0,
      lastKnownElapsedMs: (map['lastKnownElapsedMs'] as num?)?.toInt() ?? 0,
      lastKnownWallUtcMs: (map['lastKnownWallUtcMs'] as num?)?.toInt() ?? 0,
      localDateStarted: map['localDateStarted'] as String? ?? '',
      interruptedByReboot: map['interruptedByReboot'] as bool? ?? false,
      computedFocusedMs: (map['computedFocusedMs'] as num?)?.toInt() ?? 0,
    );
  }
}

@immutable
class NativeJournalEvent {
  const NativeJournalEvent({
    required this.seq,
    required this.eventId,
    required this.sessionId,
    required this.type,
    required this.wallUtcMs,
    required this.elapsedMs,
    required this.bootCount,
    required this.taskId,
    required this.taskTitleSnapshot,
    required this.categoryIdSnapshot,
    required this.mode,
    required this.phase,
    required this.targetDurationSeconds,
    required this.focusedDurationSeconds,
    required this.reason,
    required this.localDateStarted,
  });

  final int seq;
  final String eventId;
  final String sessionId;
  final String type;
  final int wallUtcMs;
  final int elapsedMs;
  final int bootCount;
  final String? taskId;
  final String? taskTitleSnapshot;
  final String? categoryIdSnapshot;
  final FocusModeType mode;
  final FocusPhase phase;
  final int? targetDurationSeconds;
  final int focusedDurationSeconds;
  final String reason;
  final String localDateStarted;

  factory NativeJournalEvent.fromJson(Map<String, dynamic> map) {
    return NativeJournalEvent(
      seq: (map['seq'] as num).toInt(),
      eventId: map['eventId'] as String,
      sessionId: map['sessionId'] as String,
      type: map['type'] as String,
      wallUtcMs: (map['wallUtcMs'] as num).toInt(),
      elapsedMs: (map['elapsedMs'] as num?)?.toInt() ?? 0,
      bootCount: (map['bootCount'] as num?)?.toInt() ?? -1,
      taskId: map['taskId'] as String?,
      taskTitleSnapshot: map['taskTitleSnapshot'] as String?,
      categoryIdSnapshot: map['categoryIdSnapshot'] as String?,
      mode: FocusModeTypeDbExtension.fromDb(map['mode'] as String?),
      phase: FocusPhase.fromDb(map['phase'] as String? ?? 'focus'),
      targetDurationSeconds: (map['targetDurationSeconds'] as num?)?.toInt(),
      focusedDurationSeconds:
          (map['focusedDurationSeconds'] as num?)?.toInt() ?? 0,
      reason: map['reason'] as String? ?? 'user',
      localDateStarted: map['localDateStarted'] as String? ?? '',
    );
  }
}

@immutable
class NativeFocusSnapshot {
  const NativeFocusSnapshot({
    required this.activeSession,
    required this.pendingJournalEvents,
    required this.bootCount,
    required this.elapsedRealtimeMs,
    required this.nowWallUtcMs,
  });

  const NativeFocusSnapshot.empty()
      : activeSession = null,
        pendingJournalEvents = const <NativeJournalEvent>[],
        bootCount = -1,
        elapsedRealtimeMs = 0,
        nowWallUtcMs = 0;

  final NativeActiveSessionSnapshot? activeSession;
  final List<NativeJournalEvent> pendingJournalEvents;
  final int bootCount;
  final int elapsedRealtimeMs;
  final int nowWallUtcMs;

  static NativeFocusSnapshot tryDecode(String? rawJson) {
    if (rawJson == null || rawJson.isEmpty) {
      return const NativeFocusSnapshot.empty();
    }
    final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
    final activeMap = decoded['activeSession'] as Map<String, dynamic>?;
    final rawEvents =
        decoded['pendingJournalEvents'] as List<dynamic>? ?? const <dynamic>[];
    final events = rawEvents
        .whereType<Map<String, dynamic>>()
        .map(NativeJournalEvent.fromJson)
        .toList()
      ..sort((a, b) => a.seq.compareTo(b.seq));

    return NativeFocusSnapshot(
      activeSession: activeMap == null
          ? null
          : NativeActiveSessionSnapshot.fromJson(activeMap),
      pendingJournalEvents: events,
      bootCount: (decoded['bootCount'] as num?)?.toInt() ?? -1,
      elapsedRealtimeMs: (decoded['elapsedRealtimeMs'] as num?)?.toInt() ?? 0,
      nowWallUtcMs: (decoded['nowWallUtcMs'] as num?)?.toInt() ?? 0,
    );
  }
}

@immutable
class FocusCompletedPrompt {
  const FocusCompletedPrompt({
    required this.completedPhase,
    required this.mode,
    required this.focusedSeconds,
    required this.taskId,
    required this.taskTitle,
    required this.categoryId,
    required this.suggestedBreakSeconds,
  });

  final FocusPhase completedPhase;
  final FocusModeType mode;
  final int focusedSeconds;
  final String? taskId;
  final String? taskTitle;
  final String? categoryId;
  final int? suggestedBreakSeconds;
}

@immutable
class FocusUiState {
  const FocusUiState({
    required this.activeSessionId,
    required this.mode,
    required this.phase,
    required this.status,
    required this.elapsedSeconds,
    required this.targetDurationSeconds,
    required this.selectedTaskId,
    required this.selectedTaskTitle,
    required this.selectedCategoryId,
    required this.interruptedByReboot,
    required this.pomodoroSettings,
    required this.todayFocusedSeconds,
    required this.recentSessions,
    this.completedPrompt,
  });

  const FocusUiState.initial()
      : activeSessionId = null,
        mode = FocusModeType.pomodoro25,
        phase = FocusPhase.focus,
        status = FocusSessionStatus.completed,
        elapsedSeconds = 0,
        targetDurationSeconds = 25 * 60,
        selectedTaskId = null,
        selectedTaskTitle = null,
        selectedCategoryId = null,
        interruptedByReboot = false,
        pomodoroSettings = const PomodoroSettings(),
        todayFocusedSeconds = 0,
        recentSessions = const <FocusSessionRow>[],
        completedPrompt = null;

  final String? activeSessionId;
  final FocusModeType mode;
  final FocusPhase phase;
  final FocusSessionStatus status;
  final int elapsedSeconds;
  final int? targetDurationSeconds;
  final String? selectedTaskId;
  final String? selectedTaskTitle;
  final String? selectedCategoryId;
  final bool interruptedByReboot;
  final PomodoroSettings pomodoroSettings;
  final int todayFocusedSeconds;
  final List<FocusSessionRow> recentSessions;
  final FocusCompletedPrompt? completedPrompt;

  bool get hasActiveSession => activeSessionId != null && status.isActive;
  bool get isRunning => hasActiveSession && status == FocusSessionStatus.running;
  bool get isPaused => hasActiveSession && status == FocusSessionStatus.paused;

  int get displaySeconds {
    if (targetDurationSeconds == null) return elapsedSeconds;
    if (!hasActiveSession) return targetDurationSeconds!;
    return (targetDurationSeconds! - elapsedSeconds).clamp(0, targetDurationSeconds!);
  }

  double get ringProgress {
    if (targetDurationSeconds != null && targetDurationSeconds! > 0) {
      if (!hasActiveSession) return 0;
      return (elapsedSeconds / targetDurationSeconds!).clamp(0.0, 1.0);
    }
    if (!hasActiveSession) return 0;
    // Smooth 60-minute visual sweep in Stopwatch mode.
    return ((elapsedSeconds % 3600) / 3600).clamp(0.0, 1.0);
  }

  FocusUiState copyWith({
    String? activeSessionId,
    bool clearActiveSession = false,
    FocusModeType? mode,
    FocusPhase? phase,
    FocusSessionStatus? status,
    int? elapsedSeconds,
    int? targetDurationSeconds,
    bool clearTargetDuration = false,
    String? selectedTaskId,
    bool clearSelectedTask = false,
    String? selectedTaskTitle,
    String? selectedCategoryId,
    bool? interruptedByReboot,
    PomodoroSettings? pomodoroSettings,
    int? todayFocusedSeconds,
    List<FocusSessionRow>? recentSessions,
    FocusCompletedPrompt? completedPrompt,
    bool clearCompletedPrompt = false,
  }) {
    return FocusUiState(
      activeSessionId:
          clearActiveSession ? null : (activeSessionId ?? this.activeSessionId),
      mode: mode ?? this.mode,
      phase: phase ?? this.phase,
      status: status ?? this.status,
      elapsedSeconds: elapsedSeconds ?? this.elapsedSeconds,
      targetDurationSeconds: clearTargetDuration
          ? null
          : (targetDurationSeconds ?? this.targetDurationSeconds),
      selectedTaskId:
          clearSelectedTask ? null : (selectedTaskId ?? this.selectedTaskId),
      selectedTaskTitle:
          clearSelectedTask ? null : (selectedTaskTitle ?? this.selectedTaskTitle),
      selectedCategoryId: clearSelectedTask
          ? null
          : (selectedCategoryId ?? this.selectedCategoryId),
      interruptedByReboot: interruptedByReboot ?? this.interruptedByReboot,
      pomodoroSettings: pomodoroSettings ?? this.pomodoroSettings,
      todayFocusedSeconds: todayFocusedSeconds ?? this.todayFocusedSeconds,
      recentSessions: recentSessions ?? this.recentSessions,
      completedPrompt: clearCompletedPrompt
          ? null
          : (completedPrompt ?? this.completedPrompt),
    );
  }
}
