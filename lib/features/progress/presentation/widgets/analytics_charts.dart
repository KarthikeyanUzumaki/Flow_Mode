import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/utils/format_utils.dart';
import '../../../../shared/widgets/flow_card.dart';
import '../../domain/progress_models.dart';

/// Compact unified Overview card covering Today, Week, and Month task + focus totals.
class ProgressOverviewCard extends StatelessWidget {
  const ProgressOverviewCard({super.key, required this.overview});

  final ProgressOverviewSummary overview;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final goalStr = FormatUtils.formatGoalMinutes(overview.todayGoalFocusMinutes);
    final goalLabel = overview.todayFocusGoalMet
        ? 'Goal met (${FormatUtils.formatDurationSummary(overview.todayFocusSeconds)} / $goalStr)'
        : 'Today goal: ${FormatUtils.formatDurationSummary(overview.todayFocusSeconds)} / $goalStr';

    return FlowCard(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Completed tasks',
                  style: textTheme.labelMedium,
                ),
              ),
              Text(
                'Focus time',
                style: textTheme.labelMedium,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          _PeriodRow(
            period: 'Today',
            tasksCount: overview.todayCompletedTasks,
            focusSeconds: overview.todayFocusSeconds,
            highlight: true,
          ),
          Divider(height: AppSpacing.lg, color: colors.divider),
          _PeriodRow(
            period: 'This week',
            tasksCount: overview.weekCompletedTasks,
            focusSeconds: overview.weekFocusSeconds,
          ),
          Divider(height: AppSpacing.lg, color: colors.divider),
          _PeriodRow(
            period: 'This month',
            tasksCount: overview.monthCompletedTasks,
            focusSeconds: overview.monthFocusSeconds,
          ),
          const SizedBox(height: AppSpacing.lg),
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadii.pill),
            child: LinearProgressIndicator(
              value: overview.todayFocusGoalProgress,
              minHeight: 7,
              backgroundColor: colors.surfaceSubtle,
              valueColor: AlwaysStoppedAnimation<Color>(
                overview.todayFocusGoalMet ? colors.success : colors.accent,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            goalLabel,
            style: textTheme.bodySmall?.copyWith(
              color: overview.todayFocusGoalMet
                  ? colors.success
                  : colors.textSecondary,
              fontWeight: overview.todayFocusGoalMet
                  ? FontWeight.w600
                  : FontWeight.w400,
            ),
          ),
        ],
      ),
    );
  }
}

class _PeriodRow extends StatelessWidget {
  const _PeriodRow({
    required this.period,
    required this.tasksCount,
    required this.focusSeconds,
    this.highlight = false,
  });

  final String period;
  final int tasksCount;
  final int focusSeconds;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    return Row(
      children: [
        Expanded(
          child: Row(
            children: [
              SizedBox(
                width: 84,
                child: Text(
                  period,
                  style: textTheme.bodyMedium?.copyWith(
                    color: highlight ? colors.textPrimary : colors.textSecondary,
                    fontWeight: highlight ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  '$tasksCount ${tasksCount == 1 ? 'task' : 'tasks'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.xs),
        Text(
          FormatUtils.formatDurationSummary(focusSeconds),
          style: textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
            color: highlight ? colors.accent : colors.textPrimary,
          ),
        ),
      ],
    );
  }
}

/// Task completion trend, recurring consistency, and category distribution card.
class TaskAnalyticsCard extends StatelessWidget {
  const TaskAnalyticsCard({
    super.key,
    required this.year,
    required this.data,
  });

  final int year;
  final TaskAnalyticsData data;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final recurring = data.recurringConsistency;
    final hasAnyTasks = data.totalCompletedInYear > 0;
    final hasAnyWeekly = data.weeklyTrend.any((p) => p.value > 0);

    return FlowCard(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('Weekly completions (last 8 weeks)', style: textTheme.titleSmall),
              ),
              const SizedBox(width: AppSpacing.sm),
              Flexible(
                child: Text(
                  '${data.totalCompletedInYear} in $year',
                  textAlign: TextAlign.end,
                  style: textTheme.labelMedium?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          if (!hasAnyWeekly)
            _EmptyAnalyticsHint(
              message: 'Complete tasks to see your weekly completion trend.',
            )
          else
            _CompactBarChart(
              points: data.weeklyTrend,
              barColor: colors.textSecondary.withValues(alpha: 0.45),
              highlightColor: colors.accent,
              unitSuffix: '',
            ),
          Divider(height: AppSpacing.xxl, color: colors.divider),
          Row(
            children: [
              Expanded(
                child: Text('Recurring consistency', style: textTheme.titleSmall),
              ),
              const SizedBox(width: AppSpacing.sm),
              Flexible(
                child: Text(
                  recurring.totalEvaluated == 0
                      ? 'No past occurrences'
                      : '${(recurring.consistencyRate * 100).round()}%',
                  textAlign: TextAlign.end,
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: recurring.consistencyRate >= 0.7
                        ? colors.success
                        : colors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          if (recurring.totalEvaluated == 0)
            const _EmptyAnalyticsHint(
              message: 'Recurring task consistency appears once occurrences are due.',
            )
          else ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadii.pill),
              child: LinearProgressIndicator(
                value: recurring.consistencyRate,
                minHeight: 7,
                backgroundColor: colors.surfaceSubtle,
                valueColor: AlwaysStoppedAnimation<Color>(colors.success),
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              '${recurring.completedCount} completed · ${recurring.skippedCount} skipped · ${recurring.missedCount} missed',
              style: textTheme.bodySmall,
            ),
            if (recurring.habits.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.md),
              for (final habit in recurring.habits.take(3))
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          habit.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Text(
                        '${habit.completedCount}/${habit.evaluatedCount}',
                        style: textTheme.labelMedium,
                      ),
                    ],
                  ),
                ),
            ],
          ],
          Divider(height: AppSpacing.xxl, color: colors.divider),
          Text('By category ($year)', style: textTheme.titleSmall),
          const SizedBox(height: AppSpacing.sm),
          if (!hasAnyTasks)
            const _EmptyAnalyticsHint(
              message: 'No completed tasks recorded in this year yet.',
            )
          else
            for (final cat in data.categoryDistribution.take(5))
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                            color: Color(cat.colorArgb),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: Text(
                            cat.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodyMedium,
                          ),
                        ),
                        Text(
                          '${cat.completedCount} (${(cat.share * 100).round()}%)',
                          style: textTheme.labelMedium,
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                      child: LinearProgressIndicator(
                        value: cat.share.clamp(0.0, 1.0),
                        minHeight: 5,
                        backgroundColor: colors.surfaceSubtle,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          Color(cat.colorArgb),
                        ),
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

/// Focus duration breakdown (day/week/month/year), sessions, avg & 14d trend card.
class FocusAnalyticsCard extends StatelessWidget {
  const FocusAnalyticsCard({
    super.key,
    required this.year,
    required this.data,
  });

  final int year;
  final FocusAnalyticsData data;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final hasTrend = data.dailyTrendLast14Days.any((p) => p.value > 0);

    return FlowCard(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.md,
            children: [
              _MiniMetric(
                label: 'Year ($year)',
                value: FormatUtils.formatDurationSummary(data.yearSeconds),
              ),
              _MiniMetric(
                label: 'Sessions ($year)',
                value: '${data.sessionsInYear}',
              ),
              _MiniMetric(
                label: 'Avg session',
                value: FormatUtils.formatDurationSummary(data.averageSessionSeconds),
              ),
              _MiniMetric(
                label: '30d goal days',
                value: '${data.goalMetDaysLast30}/30',
              ),
            ],
          ),
          Divider(height: AppSpacing.xxl, color: colors.divider),
          Text('Daily focus minutes (last 14 days)', style: textTheme.titleSmall),
          const SizedBox(height: AppSpacing.md),
          if (!hasTrend)
            const _EmptyAnalyticsHint(
              message: 'Start a Focus session to chart your daily focus minutes.',
            )
          else
            _CompactBarChart(
              points: data.dailyTrendLast14Days,
              barColor: colors.accent.withValues(alpha: 0.72),
              highlightColor: colors.success,
              unitSuffix: 'm',
            ),
        ],
      ),
    );
  }
}

class _MiniMetric extends StatelessWidget {
  const _MiniMetric({
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      constraints: const BoxConstraints(minWidth: 110),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: colors.surfaceSubtle,
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: textTheme.labelSmall),
          const SizedBox(height: 2),
          Text(
            value,
            style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

class _CompactBarChart extends StatelessWidget {
  const _CompactBarChart({
    required this.points,
    required this.barColor,
    required this.highlightColor,
    required this.unitSuffix,
  });

  final List<TrendBarPoint> points;
  final Color barColor;
  final Color highlightColor;
  final String unitSuffix;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final maxVal = math.max(
      1,
      points.fold<int>(0, (prev, p) => math.max(prev, p.value)),
    );

    return SizedBox(
      height: 112,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (int i = 0; i < points.length; i++)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Tooltip(
                  message: '${points[i].label}: ${points[i].value}$unitSuffix',
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (points[i].value > 0 && points.length <= 10)
                        Text(
                          '${points[i].value}',
                          style: textTheme.labelSmall?.copyWith(fontSize: 9),
                        ),
                      const SizedBox(height: 2),
                      Expanded(
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: FractionallySizedBox(
                            heightFactor: points[i].value == 0
                                ? 0.04
                                : (points[i].value / maxVal).clamp(0.08, 1.0),
                            widthFactor: 0.72,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: points[i].value == 0
                                    ? barColor.withValues(alpha: 0.25)
                                    : (points[i].isHighlighted
                                        ? highlightColor
                                        : barColor),
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        points[i].label,
                        maxLines: 1,
                        overflow: TextOverflow.clip,
                        style: textTheme.labelSmall?.copyWith(fontSize: 9),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _EmptyAnalyticsHint extends StatelessWidget {
  const _EmptyAnalyticsHint({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Text(
        message,
        style: textTheme.bodySmall?.copyWith(color: colors.textSecondary),
      ),
    );
  }
}
