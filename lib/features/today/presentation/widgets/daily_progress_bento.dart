import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../tasks/domain/task_models.dart';

/// Asymmetric bento summary cards inspired by reference image 1:
/// - Left tall terracotta card displaying top urgent High Priority tasks
/// - Right stacked neutral cards for Completed and In Progress counts
class DailyProgressBento extends StatelessWidget {
  const DailyProgressBento({
    super.key,
    required this.urgentHighPriorityTasks,
    required this.totalHighPriorityOpenCount,
    required this.completedTodayCount,
    required this.todayTaskDenominator,
    required this.inProgressCount,
    this.taskGoalCount,
    required this.onToggleComplete,
    required this.onTapTask,
    required this.onTapCompletedCard,
    required this.onTapInProgressCard,
    required this.onTapAddHighPriority,
  });

  final List<TaskItem> urgentHighPriorityTasks;
  final int totalHighPriorityOpenCount;
  final int completedTodayCount;
  final int todayTaskDenominator;
  final int inProgressCount;
  final int? taskGoalCount;
  final ValueChanged<TaskItem> onToggleComplete;
  final ValueChanged<TaskItem> onTapTask;
  final VoidCallback onTapCompletedCard;
  final VoidCallback onTapInProgressCard;
  final VoidCallback onTapAddHighPriority;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final onPrimary = Theme.of(context).colorScheme.onPrimary;
    final textTheme = Theme.of(context).textTheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isCompact = MediaQuery.sizeOf(context).width < 360;
    final cardGap = isCompact ? AppSpacing.sm : AppSpacing.md;
    final neutralCardColor =
        isDark ? colors.surface : const Color(0xFFECECE9);

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            flex: isCompact ? 12 : 11,
            child: Container(
              padding: EdgeInsets.all(isCompact ? AppSpacing.md : AppSpacing.lg),
              decoration: BoxDecoration(
                color: colors.accent,
                borderRadius: BorderRadius.circular(AppRadii.xl),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'High priority',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleMedium?.copyWith(
                            color: onPrimary,
                            fontSize: isCompact ? 15 : null,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (totalHighPriorityOpenCount > 0)
                        Container(
                          padding: EdgeInsets.symmetric(
                            horizontal: isCompact ? 6 : AppSpacing.sm,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: onPrimary.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(AppRadii.pill),
                          ),
                          child: Text(
                            '$totalHighPriorityOpenCount',
                            style: textTheme.labelSmall?.copyWith(
                              color: onPrimary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),
                  if (urgentHighPriorityTasks.isEmpty)
                    Expanded(
                      child: InkWell(
                        onTap: onTapAddHighPriority,
                        borderRadius: BorderRadius.circular(AppRadii.md),
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: AppSpacing.sm,
                            ),
                            child: Text(
                              'No urgent high-priority tasks.\nTap to add one.',
                              textAlign: TextAlign.center,
                              style: textTheme.bodySmall?.copyWith(
                                color: onPrimary.withValues(alpha: 0.85),
                              ),
                            ),
                          ),
                        ),
                      ),
                    )
                  else
                    Column(
                      children: [
                        for (final task in urgentHighPriorityTasks)
                          _HighPriorityCompactRow(
                            task: task,
                            onToggle: () => onToggleComplete(task),
                            onTap: () => onTapTask(task),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          SizedBox(width: cardGap),
          Expanded(
            flex: 9,
            child: Column(
              children: [
                Expanded(
                  child: _NeutralStatCard(
                    backgroundColor: neutralCardColor,
                    isCompact: isCompact,
                    title: 'Completed',
                    primaryValue: '$completedTodayCount',
                    secondarySuffix: taskGoalCount != null
                        ? '/$taskGoalCount Goal'
                        : '/$todayTaskDenominator ${todayTaskDenominator == 1 ? 'Task' : 'Tasks'}',
                    onTap: onTapCompletedCard,
                  ),
                ),
                SizedBox(height: cardGap),
                Expanded(
                  child: _NeutralStatCard(
                    backgroundColor: neutralCardColor,
                    isCompact: isCompact,
                    title: 'In Progress',
                    primaryValue: '$inProgressCount',
                    secondarySuffix: inProgressCount == 1 ? ' Task' : ' Tasks',
                    onTap: onTapInProgressCard,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HighPriorityCompactRow extends StatelessWidget {
  const _HighPriorityCompactRow({
    required this.task,
    required this.onToggle,
    required this.onTap,
  });

  final TaskItem task;
  final VoidCallback onToggle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final onPrimary = Theme.of(context).colorScheme.onPrimary;
    final textTheme = Theme.of(context).textTheme;

    void handleToggle() {
      unawaited(HapticFeedback.lightImpact());
      onToggle();
    }

    return InkWell(
      onTap: handleToggle,
      onLongPress: onTap,
      borderRadius: BorderRadius.circular(AppRadii.sm),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: handleToggle,
              child: Padding(
                padding: const EdgeInsets.only(right: AppSpacing.sm),
                child: Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    color: task.isCompleted
                        ? onPrimary
                        : onPrimary.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(
                      color: onPrimary.withValues(alpha: 0.72),
                      width: 1.2,
                    ),
                  ),
                  child: task.isCompleted
                      ? Icon(
                          Icons.check_rounded,
                          size: 13,
                          color: colors.accent,
                        )
                      : null,
                ),
              ),
            ),
            Expanded(
              child: Text(
                task.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodySmall?.copyWith(
                  color: onPrimary.withValues(alpha: 0.94),
                  fontWeight: FontWeight.w500,
                  decoration:
                      task.isCompleted ? TextDecoration.lineThrough : null,
                  decorationColor: onPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NeutralStatCard extends StatelessWidget {
  const _NeutralStatCard({
    required this.backgroundColor,
    required this.isCompact,
    required this.title,
    required this.primaryValue,
    required this.secondarySuffix,
    required this.onTap,
  });

  final Color backgroundColor;
  final bool isCompact;
  final String title;
  final String primaryValue;
  final String secondarySuffix;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(AppRadii.xl),
        border: Border.all(color: colors.divider),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.xl),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: isCompact ? AppSpacing.md : AppSpacing.lg,
              vertical: AppSpacing.md,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleMedium?.copyWith(fontSize: 15),
                ),
                const SizedBox(height: AppSpacing.xs),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: primaryValue,
                          style: textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        TextSpan(
                          text: secondarySuffix,
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.textSecondary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
