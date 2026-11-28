import 'package:flutter/material.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/utils/format_utils.dart';
import '../../../../shared/widgets/flow_card.dart';

/// Displays today's accumulated focus time, daily focus goal progress,
/// remaining time, goal edit action, and quick launch into Focus Mode.
class DailyFocusGoalCard extends StatelessWidget {
  const DailyFocusGoalCard({
    super.key,
    required this.focusedSeconds,
    required this.goalMinutes,
    required this.remainingSeconds,
    required this.progress,
    required this.onEditGoal,
    required this.onStartFocus,
  });

  final int focusedSeconds;
  final int goalMinutes;
  final int remainingSeconds;
  final double progress;
  final VoidCallback onEditGoal;
  final VoidCallback onStartFocus;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final goalReached = remainingSeconds == 0 && focusedSeconds > 0;

    return FlowCard(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Daily focus goal',
                      style: textTheme.labelMedium,
                    ),
                    const SizedBox(height: AppSpacing.xxs),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: AppSpacing.xs,
                      children: [
                        Text(
                          FormatUtils.formatDurationSummary(focusedSeconds),
                          style: textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          '/ ${FormatUtils.formatGoalMinutes(goalMinutes)}',
                          style: textTheme.bodyMedium?.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Edit daily goal',
                onPressed: onEditGoal,
                icon: Icon(
                  Icons.tune_rounded,
                  size: 20,
                  color: colors.textSecondary,
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              FilledButton.icon(
                onPressed: onStartFocus,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: AppSpacing.sm,
                  ),
                ),
                icon: const Icon(Icons.play_arrow_rounded, size: 18),
                label: const Text('Focus'),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          RepaintBoundary(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadii.pill),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 7,
                backgroundColor: colors.surfaceSubtle,
                valueColor: AlwaysStoppedAnimation<Color>(
                  goalReached ? colors.success : colors.accent,
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            goalReached
                ? 'Daily focus goal reached'
                : 'Remaining: ${FormatUtils.formatDurationSummary(remainingSeconds)}',
            style: textTheme.bodySmall?.copyWith(
              color: goalReached ? colors.success : colors.textSecondary,
              fontWeight: goalReached ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ],
      ),
    );
  }
}
