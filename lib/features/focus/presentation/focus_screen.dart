import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/constants/app_constants.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/database/app_database.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/utils/format_utils.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../../shared/widgets/flow_card.dart';
import '../../tasks/presentation/tasks_providers.dart';
import '../domain/focus_models.dart';
import 'focus_providers.dart';

/// Distraction-free Focus Mode workspace supporting Stopwatch, Pomodoro presets,
/// Custom Pomodoro, task linking, interrupted-session recovery, and live history.
class FocusScreen extends ConsumerStatefulWidget {
  const FocusScreen({super.key, this.initialTaskId});

  final String? initialTaskId;

  @override
  ConsumerState<FocusScreen> createState() => _FocusScreenState();
}

class _FocusScreenState extends ConsumerState<FocusScreen> {
  String? _appliedInitialTaskId;

  @override
  void initState() {
    super.initState();
    _maybeApplyInitialTask();
  }

  @override
  void didUpdateWidget(covariant FocusScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTaskId != widget.initialTaskId) {
      _maybeApplyInitialTask();
    }
  }

  void _maybeApplyInitialTask() {
    final taskId = widget.initialTaskId;
    if (taskId != null &&
        taskId.isNotEmpty &&
        taskId != _appliedInitialTaskId) {
      _appliedInitialTaskId = taskId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(
            ref.read(focusControllerProvider.notifier).preselectTaskById(taskId),
          );
        }
      });
    }
  }

  Future<void> _handleStartTap(FocusUiState uiState) async {
    await ref.read(notificationServiceProvider).ensureNotificationPermission();
    await ref.read(focusControllerProvider.notifier).startFocus();
  }

  @override
  Widget build(BuildContext context) {
    // Exclude 1-second elapsedSeconds ticks from outer build so only the
    // dedicated _FocusRingPainter Consumer repaints each second.
    final focusAsync = ref.watch(
      focusControllerProvider.select((async) {
        return async.whenData(
          (s) => (
            activeSessionId: s.activeSessionId,
            status: s.status,
            mode: s.mode,
            phase: s.phase,
            selectedTaskId: s.selectedTaskId,
            selectedTaskTitle: s.selectedTaskTitle,
            interruptedByReboot: s.interruptedByReboot,
            completedPrompt: s.completedPrompt,
            pomodoroSettings: s.pomodoroSettings,
            todayFocusedSeconds: s.todayFocusedSeconds,
            targetDurationSeconds: s.targetDurationSeconds,
            hasActiveSession: s.hasActiveSession,
          ),
        );
      }),
    );
    final liveFullState = ref.read(focusControllerProvider).value;
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Close Focus Mode',
          icon: const Icon(Icons.close_rounded),
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/today');
            }
          },
        ),
        title: const Text('Focus Mode'),
        actions: [
          if (focusAsync.value != null)
            IconButton(
              tooltip: 'Custom Pomodoro durations',
              icon: const Icon(Icons.tune_rounded),
              onPressed: () => _showCustomPomodoroDialog(
                context,
                focusAsync.value!.pomodoroSettings,
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: focusAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => Center(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.pageHorizontal),
              child: Text(
                'Unable to load Focus Mode: $error',
                style: textTheme.bodyMedium?.copyWith(color: colors.danger),
                textAlign: TextAlign.center,
              ),
            ),
          ),
          data: (slice) {
            final uiState = liveFullState!;
            final isSmallWidth = MediaQuery.sizeOf(context).width < 360;
            final dialSize = isSmallWidth ? 204.0 : 244.0;
            final isBreak = uiState.phase == FocusPhase.breakPhase;
            final ringColor = isBreak ? colors.success : colors.accent;

            return ListView(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.pageHorizontal,
                AppSpacing.md,
                AppSpacing.pageHorizontal,
                AppSpacing.xxl,
              ),
              children: [
                if (uiState.interruptedByReboot) ...[
                  _RecoveryBanner(
                    onResume: () =>
                        ref.read(focusControllerProvider.notifier).resume(),
                  ),
                  const SizedBox(height: AppSpacing.md),
                ],
                if (uiState.completedPrompt != null && !uiState.hasActiveSession) ...[
                  _CompletedPromptCard(
                    prompt: uiState.completedPrompt!,
                    onStartBreak: () => ref
                        .read(focusControllerProvider.notifier)
                        .startBreakFromPrompt(),
                    onDismiss: () => ref
                        .read(focusControllerProvider.notifier)
                        .dismissCompletedPrompt(),
                  ),
                  const SizedBox(height: AppSpacing.md),
                ],
                _ModeSelectorStrip(
                  selectedMode: uiState.mode,
                  customSettings: uiState.pomodoroSettings,
                  locked: uiState.hasActiveSession,
                  onSelect: (mode) {
                    if (mode == FocusModeType.pomodoroCustom &&
                        uiState.mode == FocusModeType.pomodoroCustom) {
                      _showCustomPomodoroDialog(
                        context,
                        uiState.pomodoroSettings,
                      );
                    } else {
                      unawaited(
                        ref
                            .read(focusControllerProvider.notifier)
                            .selectMode(mode),
                      );
                    }
                  },
                ),
                const SizedBox(height: AppSpacing.lg),
                _TaskSelectorCard(
                  selectedTitle: uiState.selectedTaskTitle,
                  isBreak: isBreak,
                  locked: uiState.hasActiveSession,
                  onTap: () => _showTaskPickerSheet(context, uiState.selectedTaskId),
                ),
                const SizedBox(height: AppSpacing.xxl),
                RepaintBoundary(
                  child: Center(
                    child: SizedBox(
                      width: dialSize,
                      height: dialSize,
                      child: Consumer(
                        builder: (context, ref, _) {
                          // Only rebuild the dial & digits when elapsedSeconds
                          // or active state actually changes.
                          ref.watch(
                            focusControllerProvider.select(
                              (async) => async.value?.elapsedSeconds,
                            ),
                          );
                          final liveState =
                              ref.read(focusControllerProvider).value ?? uiState;
                          return CustomPaint(
                            painter: _FocusRingPainter(
                              progress: liveState.ringProgress,
                              trackColor: colors.surfaceSubtle,
                              progressColor: ringColor,
                              strokeWidth: isSmallWidth ? 9 : 11,
                            ),
                            child: Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    _phaseSubtitle(liveState),
                                    style: textTheme.labelSmall?.copyWith(
                                      letterSpacing: 1.1,
                                      fontWeight: FontWeight.w600,
                                      color: isBreak
                                          ? colors.success
                                          : (liveState.isRunning
                                              ? colors.accent
                                              : colors.textSecondary),
                                    ),
                                  ),
                                  const SizedBox(height: AppSpacing.xs),
                                  Text(
                                    _formatTimerDigits(
                                      liveState.displaySeconds,
                                      showHours:
                                          liveState.displaySeconds >= 3600,
                                    ),
                                    style: (isSmallWidth
                                            ? textTheme.headlineLarge
                                            : textTheme.displayLarge)
                                        ?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      fontFeatures: const <FontFeature>[
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                  if (liveState.targetDurationSeconds != null &&
                                      liveState.hasActiveSession) ...[
                                    const SizedBox(height: AppSpacing.xs),
                                    Text(
                                      'Elapsed ${FormatUtils.formatDurationSummary(liveState.elapsedSeconds)}',
                                      style: textTheme.bodySmall,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.xxl),
                _TransportControls(
                  uiState: uiState,
                  onStart: () => _handleStartTap(uiState),
                  onPause: () =>
                      ref.read(focusControllerProvider.notifier).pause(),
                  onResume: () =>
                      ref.read(focusControllerProvider.notifier).resume(),
                  onFinish: () =>
                      ref.read(focusControllerProvider.notifier).finish(),
                  onDiscard: () => _confirmDiscard(context, uiState),
                ),
                const SizedBox(height: AppSpacing.xxl),
                FlowCard(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  child: Row(
                    children: [
                      Icon(
                        Icons.bolt_rounded,
                        size: 20,
                        color: colors.accent,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          'Focused today',
                          style: textTheme.titleMedium,
                        ),
                      ),
                      Text(
                        FormatUtils.formatDurationSummary(
                          uiState.todayFocusedSeconds +
                              (uiState.hasActiveSession &&
                                      uiState.phase == FocusPhase.focus
                                  ? uiState.elapsedSeconds
                                  : 0),
                        ),
                        style: textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: colors.accent,
                        ),
                      ),
                    ],
                  ),
                ),
                if (uiState.recentSessions.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.xl),
                  Text('Recent sessions', style: textTheme.titleMedium),
                  const SizedBox(height: AppSpacing.sm),
                  FlowCard(
                    padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                    child: Column(
                      children: [
                        for (int i = 0;
                            i < math.min(uiState.recentSessions.length, 5);
                            i++) ...[
                          _RecentSessionRow(
                            session: uiState.recentSessions[i],
                          ),
                          if (i < math.min(uiState.recentSessions.length, 5) - 1)
                            Divider(height: 1, color: colors.divider),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  String _phaseSubtitle(FocusUiState uiState) {
    if (uiState.phase == FocusPhase.breakPhase) {
      return uiState.isPaused ? 'BREAK · PAUSED' : 'BREAK';
    }
    if (uiState.isPaused) return 'PAUSED';
    if (uiState.isRunning) {
      return uiState.mode == FocusModeType.stopwatch ? 'STOPWATCH' : 'FOCUSING';
    }
    return switch (uiState.mode) {
      FocusModeType.stopwatch => 'STOPWATCH',
      FocusModeType.pomodoro25 => 'POMODORO 25/5',
      FocusModeType.pomodoro50 => 'POMODORO 50/10',
      FocusModeType.pomodoroCustom =>
        'CUSTOM ${uiState.pomodoroSettings.customFocusMinutes}/${uiState.pomodoroSettings.customBreakMinutes}',
    };
  }

  String _formatTimerDigits(int totalSeconds, {bool showHours = false}) {
    final safe = math.max(0, totalSeconds);
    final hours = safe ~/ 3600;
    final mins = (safe % 3600) ~/ 60;
    final secs = safe % 60;
    String pad(int v) => v.toString().padLeft(2, '0');
    if (showHours || hours > 0) {
      return '${pad(hours)}:${pad(mins)}:${pad(secs)}';
    }
    return '${pad(mins)}:${pad(secs)}';
  }

  Future<void> _confirmDiscard(
    BuildContext context,
    FocusUiState uiState,
  ) async {
    if (uiState.elapsedSeconds >= 10) {
      final confirmed = await showFlowConfirmDialog(
        context,
        title: 'Discard focus session?',
        message:
            'The ${FormatUtils.formatDurationSummary(uiState.elapsedSeconds)} elapsed in this session will not be saved.',
        confirmLabel: 'Discard',
        isDestructive: true,
      );
      if (!confirmed || !mounted) return;
    }
    await ref.read(focusControllerProvider.notifier).discard();
  }

  Future<void> _showTaskPickerSheet(
    BuildContext context,
    String? selectedTaskId,
  ) async {
    final tasks = await ref.read(allTasksProvider.future);
    final openTasks = tasks.where((t) => t.isOpen).toList();
    if (!context.mounted) return;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        final colors = ctx.flowColors;
        final textTheme = Theme.of(ctx).textTheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.pageHorizontal,
              AppSpacing.lg,
              AppSpacing.pageHorizontal,
              AppSpacing.xxl,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Link a task', style: textTheme.titleLarge),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  'Focus minutes will still persist even if the task is later edited or deleted.',
                  style: textTheme.bodySmall,
                ),
                const SizedBox(height: AppSpacing.md),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.self_improvement_rounded,
                    color: selectedTaskId == null
                        ? colors.accent
                        : colors.textSecondary,
                  ),
                  title: const Text('No task (Deep Focus)'),
                  trailing: selectedTaskId == null
                      ? Icon(Icons.check_rounded, color: colors.accent)
                      : null,
                  onTap: () {
                    Navigator.of(ctx).pop();
                    unawaited(
                      ref.read(focusControllerProvider.notifier).selectTask(null),
                    );
                  },
                ),
                if (openTasks.isNotEmpty) const Divider(height: 1),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 320),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: openTasks.length,
                    itemBuilder: (_, index) {
                      final task = openTasks[index];
                      final isSelected = task.taskId == selectedTaskId;
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          Icons.radio_button_unchecked_rounded,
                          size: 18,
                          color: isSelected
                              ? colors.accent
                              : colors.textSecondary,
                        ),
                        title: Text(
                          task.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: task.category != null
                            ? Text(task.category!.name)
                            : null,
                        trailing: isSelected
                            ? Icon(Icons.check_rounded, color: colors.accent)
                            : null,
                        onTap: () {
                          Navigator.of(ctx).pop();
                          unawaited(
                            ref
                                .read(focusControllerProvider.notifier)
                                .selectTask(task),
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _showCustomPomodoroDialog(
    BuildContext context,
    PomodoroSettings current,
  ) async {
    var focusMin = current.customFocusMinutes;
    var breakMin = current.customBreakMinutes;

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              title: const Text('Custom Pomodoro'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Focus length'),
                      Text(
                        '${focusMin}m',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                  Slider(
                    min: 5,
                    max: 120,
                    divisions: 23,
                    value: focusMin.clamp(5, 120).toDouble(),
                    onChanged: (v) =>
                        setDialogState(() => focusMin = v.round()),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Break length'),
                      Text(
                        '${breakMin}m',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                  Slider(
                    min: 1,
                    max: 30,
                    divisions: 29,
                    value: breakMin.clamp(1, 30).toDouble(),
                    onChanged: (v) =>
                        setDialogState(() => breakMin = v.round()),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    unawaited(
                      ref
                          .read(focusControllerProvider.notifier)
                          .updateCustomPomodoro(
                            focusMinutes: focusMin,
                            breakMinutes: breakMin,
                          ),
                    );
                  },
                  child: const Text('Apply'),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _ModeSelectorStrip extends StatelessWidget {
  const _ModeSelectorStrip({
    required this.selectedMode,
    required this.customSettings,
    required this.locked,
    required this.onSelect,
  });

  final FocusModeType selectedMode;
  final PomodoroSettings customSettings;
  final bool locked;
  final ValueChanged<FocusModeType> onSelect;

  @override
  Widget build(BuildContext context) {
    String labelFor(FocusModeType mode) => switch (mode) {
          FocusModeType.stopwatch => 'Stopwatch',
          FocusModeType.pomodoro25 => '25/5',
          FocusModeType.pomodoro50 => '50/10',
          FocusModeType.pomodoroCustom =>
            'Custom ${customSettings.customFocusMinutes}m',
        };

    return Wrap(
      alignment: WrapAlignment.center,
      spacing: AppSpacing.xs,
      runSpacing: AppSpacing.xs,
      children: [
        for (final mode in FocusModeType.values)
          ChoiceChip(
            label: Text(labelFor(mode)),
            selected: selectedMode == mode,
            onSelected: locked ? null : (_) => onSelect(mode),
          ),
      ],
    );
  }
}

class _TaskSelectorCard extends StatelessWidget {
  const _TaskSelectorCard({
    required this.selectedTitle,
    required this.isBreak,
    required this.locked,
    required this.onTap,
  });

  final String? selectedTitle;
  final bool isBreak;
  final bool locked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    return FlowCard(
      onTap: locked ? null : onTap,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      child: Row(
        children: [
          Icon(
            isBreak ? Icons.coffee_outlined : Icons.check_circle_outline_rounded,
            size: 20,
            color: selectedTitle != null ? colors.accent : colors.textSecondary,
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isBreak ? 'Current phase' : 'Focusing on',
                  style: textTheme.labelSmall,
                ),
                const SizedBox(height: 2),
                Text(
                  selectedTitle ?? 'Deep Focus (no task linked)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleMedium,
                ),
              ],
            ),
          ),
          if (!locked)
            Icon(
              Icons.chevron_right_rounded,
              color: colors.textSecondary,
            ),
        ],
      ),
    );
  }
}

class _TransportControls extends StatelessWidget {
  const _TransportControls({
    required this.uiState,
    required this.onStart,
    required this.onPause,
    required this.onResume,
    required this.onFinish,
    required this.onDiscard,
  });

  final FocusUiState uiState;
  final VoidCallback onStart;
  final VoidCallback onPause;
  final VoidCallback onResume;
  final VoidCallback onFinish;
  final VoidCallback onDiscard;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;

    if (!uiState.hasActiveSession) {
      return Center(
        child: FilledButton.icon(
          onPressed: onStart,
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.xxl,
              vertical: AppSpacing.lg,
            ),
          ),
          icon: const Icon(Icons.play_arrow_rounded),
          label: const Text('Start Focus'),
        ),
      );
    }

    return Column(
      children: [
        Wrap(
          alignment: WrapAlignment.center,
          spacing: AppSpacing.md,
          runSpacing: AppSpacing.sm,
          children: [
            FilledButton.icon(
              onPressed: uiState.isRunning ? onPause : onResume,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xl,
                  vertical: AppSpacing.md,
                ),
              ),
              icon: Icon(
                uiState.isRunning
                    ? Icons.pause_rounded
                    : Icons.play_arrow_rounded,
              ),
              label: Text(uiState.isRunning ? 'Pause' : 'Resume'),
            ),
            OutlinedButton.icon(
              onPressed: onFinish,
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xl,
                  vertical: AppSpacing.md,
                ),
              ),
              icon: const Icon(Icons.stop_rounded),
              label: const Text('Finish'),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        TextButton(
          onPressed: onDiscard,
          style: TextButton.styleFrom(foregroundColor: colors.textSecondary),
          child: const Text('Discard session'),
        ),
      ],
    );
  }
}

class _RecoveryBanner extends StatelessWidget {
  const _RecoveryBanner({required this.onResume});

  final VoidCallback onResume;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    return FlowCard(
      backgroundColor: colors.accentSoft,
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Row(
        children: [
          Icon(Icons.restart_alt_rounded, color: colors.accent, size: 20),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              'Session paused after device restart — Resume or Finish.',
              style: textTheme.bodySmall?.copyWith(
                color: colors.textPrimary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          TextButton(
            onPressed: onResume,
            child: const Text('Resume'),
          ),
        ],
      ),
    );
  }
}

class _CompletedPromptCard extends StatelessWidget {
  const _CompletedPromptCard({
    required this.prompt,
    required this.onStartBreak,
    required this.onDismiss,
  });

  final FocusCompletedPrompt prompt;
  final VoidCallback onStartBreak;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final durationLabel = FormatUtils.formatDurationSummary(prompt.focusedSeconds);

    return FlowCard(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.check_circle_rounded, color: colors.success, size: 20),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  prompt.completedPhase == FocusPhase.breakPhase
                      ? 'Break complete · $durationLabel'
                      : 'Focus session complete · $durationLabel logged',
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Dismiss',
                onPressed: onDismiss,
                icon: const Icon(Icons.close_rounded, size: 18),
              ),
            ],
          ),
          if (prompt.suggestedBreakSeconds != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              children: [
                FilledButton.icon(
                  onPressed: onStartBreak,
                  icon: const Icon(Icons.coffee_outlined, size: 18),
                  label: Text(
                    'Start ${prompt.suggestedBreakSeconds! ~/ 60}m Break',
                  ),
                ),
                TextButton(
                  onPressed: onDismiss,
                  child: const Text('Later'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _RecentSessionRow extends StatelessWidget {
  const _RecentSessionRow({required this.session});

  final FocusSessionRow session;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final mode = FocusModeTypeDbExtension.fromDb(session.sessionMode);
    final isBreak = session.phase == 'break';

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      child: Row(
        children: [
          Icon(
            isBreak ? Icons.coffee_outlined : Icons.timer_outlined,
            size: 18,
            color: isBreak ? colors.success : colors.accent,
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  session.taskTitleSnapshot ??
                      (isBreak ? 'Break' : 'Deep Focus'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  '${mode.label} · ${session.localDateStarted}',
                  style: textTheme.bodySmall,
                ),
              ],
            ),
          ),
          Text(
            FormatUtils.formatDurationSummary(session.focusedDurationSeconds),
            style: textTheme.labelLarge,
          ),
        ],
      ),
    );
  }
}

class _FocusRingPainter extends CustomPainter {
  const _FocusRingPainter({
    required this.progress,
    required this.trackColor,
    required this.progressColor,
    required this.strokeWidth,
  });

  final double progress;
  final Color trackColor;
  final Color progressColor;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;

    canvas.drawCircle(center, radius, trackPaint);

    if (progress > 0) {
      final sweepPaint = Paint()
        ..color = progressColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round;

      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        2 * math.pi * progress.clamp(0.0, 1.0),
        false,
        sweepPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _FocusRingPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.progressColor != progressColor;
  }
}
