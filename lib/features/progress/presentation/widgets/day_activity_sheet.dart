import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/utils/date_time_utils.dart';
import '../../../../core/utils/format_utils.dart';
import '../../../../shared/widgets/flow_card.dart';
import '../progress_providers.dart';

/// Modal bottom sheet inspecting completed tasks & focus sessions on a tapped date.
Future<void> showProgressDayDetailSheet(BuildContext context, String dateKey) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _DayActivityDetailSheet(dateKey: dateKey),
  );
}

class _DayActivityDetailSheet extends ConsumerWidget {
  const _DayActivityDetailSheet({required this.dateKey});

  final String dateKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detailAsync = ref.watch(dayActivityDetailProvider(dateKey));
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final dt = DateTimeUtils.parseLocalDateKey(dateKey);
    final headerDate = DateFormat('EEE, d MMM yyyy').format(dt);

    return SafeArea(
      child: detailAsync.when(
        loading: () => const Padding(
          padding: EdgeInsets.all(AppSpacing.xxl),
          child: Center(child: CircularProgressIndicator()),
        ),
        error: (err, _) => Padding(
          padding: const EdgeInsets.all(AppSpacing.pageHorizontal),
          child: Text('Unable to load activity: $err'),
        ),
        data: (detail) {
          final goalHours =
              FormatUtils.formatGoalMinutes(detail.goalFocusMinutes);

          return SingleChildScrollView(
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
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(headerDate, style: textTheme.headlineMedium),
                          const SizedBox(height: 2),
                          Text(
                            '${detail.completedTasks.length} completed ${detail.completedTasks.length == 1 ? 'task' : 'tasks'} · ${FormatUtils.formatDurationSummary(detail.totalFocusSeconds)} focused',
                            style: textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.md),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: AppSpacing.xs,
                  ),
                  decoration: BoxDecoration(
                    color: detail.goalMet
                        ? colors.success.withValues(alpha: 0.12)
                        : colors.surfaceSubtle,
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        detail.goalMet
                            ? Icons.check_circle_rounded
                            : Icons.flag_outlined,
                        size: 15,
                        color:
                            detail.goalMet ? colors.success : colors.textSecondary,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          detail.goalMet
                              ? 'Daily focus goal met ($goalHours)'
                              : 'Daily focus goal: ${FormatUtils.formatDurationSummary(detail.totalFocusSeconds)} / $goalHours',
                          style: textTheme.labelMedium?.copyWith(
                            color: detail.goalMet
                                ? colors.success
                                : colors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.xl),
                if (detail.completedTasks.isEmpty &&
                    detail.focusSessions.isEmpty)
                  FlowCard(
                    backgroundColor: colors.surfaceSubtle,
                    child: Row(
                      children: [
                        Icon(
                          Icons.calendar_today_outlined,
                          size: 18,
                          color: colors.textSecondary,
                        ),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: Text(
                            'No completed tasks or focus sessions logged on this day.',
                            style: textTheme.bodyMedium?.copyWith(
                              color: colors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                else ...[
                  if (detail.completedTasks.isNotEmpty) ...[
                    Text(
                      'Completed tasks (${detail.completedTasks.length})',
                      style: textTheme.titleMedium,
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    FlowCard(
                      padding:
                          const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                      child: Column(
                        children: [
                          for (int i = 0;
                              i < detail.completedTasks.length;
                              i++) ...[
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.lg,
                                vertical: AppSpacing.md,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.check_circle_rounded,
                                    size: 18,
                                    color: colors.success,
                                  ),
                                  const SizedBox(width: AppSpacing.md),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          detail.completedTasks[i].title,
                                          style: textTheme.bodyMedium?.copyWith(
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                        if (detail.completedTasks[i].categoryName !=
                                                null ||
                                            detail.completedTasks[i].isRecurring)
                                          Text(
                                            [
                                              if (detail.completedTasks[i]
                                                      .categoryName !=
                                                  null)
                                                detail.completedTasks[i]
                                                    .categoryName!,
                                              if (detail
                                                  .completedTasks[i].isRecurring)
                                                'Recurring',
                                            ].join(' · '),
                                            style: textTheme.bodySmall,
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (i < detail.completedTasks.length - 1)
                              Divider(height: 1, color: colors.divider),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xl),
                  ],
                  if (detail.focusSessions.isNotEmpty) ...[
                    Text(
                      'Focus sessions (${detail.focusSessions.length})',
                      style: textTheme.titleMedium,
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    FlowCard(
                      padding:
                          const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                      child: Column(
                        children: [
                          for (int i = 0;
                              i < detail.focusSessions.length;
                              i++) ...[
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.lg,
                                vertical: AppSpacing.md,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.timelapse_rounded,
                                    size: 18,
                                    color: colors.accent,
                                  ),
                                  const SizedBox(width: AppSpacing.md),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          detail.focusSessions[i].title,
                                          style: textTheme.bodyMedium?.copyWith(
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                        Text(
                                          detail.focusSessions[i].mode.label,
                                          style: textTheme.bodySmall,
                                        ),
                                      ],
                                    ),
                                  ),
                                  Text(
                                    FormatUtils.formatDurationSummary(
                                      detail.focusSessions[i].secondsOnDay,
                                    ),
                                    style: textTheme.labelLarge,
                                  ),
                                ],
                              ),
                            ),
                            if (i < detail.focusSessions.length - 1)
                              Divider(height: 1, color: colors.divider),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
