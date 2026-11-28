import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/database/app_database.dart';
import '../../../../core/utils/clock_provider.dart';
import '../../../../core/utils/date_time_utils.dart';
import '../../../../core/utils/format_utils.dart';
import '../../../../shared/widgets/category_badge.dart';
import '../../../../shared/widgets/confirm_dialog.dart';
import '../../../../shared/widgets/priority_indicator.dart';
import '../../data/task_repository.dart';
import '../../domain/task_models.dart';
import '../tasks_providers.dart';
import 'reschedule_sheet.dart';
import 'task_form_sheet.dart';

/// Opens a detailed task & occurrence inspection modal sheet.
Future<void> showTaskDetailSheet(BuildContext context, TaskItem item) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _TaskDetailSheet(initialItem: item),
  );
}

class _TaskDetailSheet extends ConsumerWidget {
  const _TaskDetailSheet({required this.initialItem});

  final TaskItem initialItem;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final allTasks = ref.watch(allTasksProvider).value;
    final item = allTasks?.cast<TaskItem?>().firstWhere(
              (t) => t!.itemKey == initialItem.itemKey,
              orElse: () => null,
            ) ??
        initialItem;

    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final todayKey = DateTimeUtils.toLocalDateKey(ref.watch(nowProvider)());
    final actions = ref.read(taskActionsProvider);

    return SafeArea(
      child: SingleChildScrollView(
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
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: AppSpacing.sm,
                        runSpacing: AppSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          PriorityIndicator(
                            priority: item.priority,
                            showLabel: true,
                          ),
                          if (item.category != null)
                            CategoryBadge(
                              name: item.category!.name,
                              color: Color(item.category!.colour),
                            ),
                          if (item.isRecurring)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.sm,
                                vertical: AppSpacing.xs,
                              ),
                              decoration: BoxDecoration(
                                color: colors.surfaceSubtle,
                                borderRadius:
                                    BorderRadius.circular(AppRadii.pill),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.repeat_rounded,
                                    size: 13,
                                    color: colors.textSecondary,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    FormatUtils.formatRecurrenceSummary(
                                      item.recurrenceRule,
                                    ),
                                    style: textTheme.labelSmall,
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.md),
                      Text(
                        item.title,
                        style: textTheme.headlineMedium?.copyWith(
                          decoration: item.isCompleted
                              ? TextDecoration.lineThrough
                              : null,
                        ),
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
            if (item.description.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.md),
              Text(
                item.description,
                style: textTheme.bodyLarge?.copyWith(
                  color: colors.textSecondary,
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            Row(
              children: [
                Icon(
                  Icons.calendar_today_outlined,
                  size: 16,
                  color: item.isOverdueOn(todayKey)
                      ? colors.danger
                      : colors.textSecondary,
                ),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  FormatUtils.formatTaskDueLabel(
                    dueDate: item.dueDate,
                    dueTimeMinutes: item.dueTimeMinutes,
                    todayKey: todayKey,
                  ),
                  style: textTheme.bodyMedium?.copyWith(
                    color: item.isOverdueOn(todayKey)
                        ? colors.danger
                        : colors.textPrimary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xl),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                FilledButton.icon(
                  onPressed: () async {
                    await actions.toggleComplete(item);
                  },
                  icon: Icon(
                    item.isCompleted
                        ? Icons.undo_rounded
                        : Icons.check_rounded,
                    size: 18,
                  ),
                  label: Text(item.isCompleted ? 'Reopen' : 'Complete'),
                ),
                if (!item.isCompleted && !item.isSkipped)
                  OutlinedButton.icon(
                    onPressed: () {
                      final router = GoRouter.of(context);
                      Navigator.of(context).pop();
                      router.push(
                        '/focus?taskId=${Uri.encodeComponent(item.taskId)}',
                      );
                    },
                    icon: const Icon(Icons.timelapse_rounded, size: 18),
                    label: const Text('Focus'),
                  ),
                if (!item.isCompleted && !item.isSkipped)
                  OutlinedButton.icon(
                    onPressed: () async {
                      await actions.toggleInProgress(item);
                    },
                    icon: const Icon(Icons.play_circle_outline_rounded, size: 18),
                    label: Text(
                      item.isInProgress ? 'Mark To Do' : 'In Progress',
                    ),
                  ),
                OutlinedButton.icon(
                  onPressed: () {
                    showRescheduleSheet(context, ref, item);
                  },
                  icon: const Icon(Icons.event_repeat_rounded, size: 18),
                  label: const Text('Reschedule'),
                ),
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.of(context).pop();
                    showTaskFormSheet(context, existing: item);
                  },
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: const Text('Edit'),
                ),
                if (item.isRecurring && item.isOpen)
                  OutlinedButton.icon(
                    onPressed: () async {
                      await actions.skipOccurrence(item);
                      if (context.mounted) Navigator.of(context).pop();
                    },
                    icon: const Icon(Icons.skip_next_rounded, size: 18),
                    label: const Text('Skip occurrence'),
                  ),
                if (item.isRecurring && item.isRecurrenceActive)
                  OutlinedButton.icon(
                    onPressed: () async {
                      final confirmed = await showFlowConfirmDialog(
                        context,
                        title: 'Stop future recurrence?',
                        message:
                            'Future pending occurrences will be removed. Past completed and skipped history will be preserved.',
                        confirmLabel: 'Stop recurrence',
                      );
                      if (confirmed) {
                        await actions.stopFutureRecurrence(item.taskId);
                        if (context.mounted) Navigator.of(context).pop();
                      }
                    },
                    icon: const Icon(Icons.stop_circle_outlined, size: 18),
                    label: const Text('Stop repeating'),
                  ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: colors.danger,
                  ),
                  onPressed: () async {
                    final confirmed = await showFlowConfirmDialog(
                      context,
                      title: 'Delete task?',
                      message: item.isRecurring
                          ? 'This removes the recurring task and pending future occurrences. Any completed history and focus records are preserved.'
                          : 'Delete "${item.title}"? Completed activity records and logged focus history will still be preserved.',
                      confirmLabel: 'Delete',
                      isDestructive: true,
                    );
                    if (confirmed) {
                      await actions.deleteTask(item.taskId);
                      if (context.mounted) Navigator.of(context).pop();
                    }
                  },
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  label: const Text('Delete'),
                ),
              ],
            ),
            if (item.isRecurring) ...[
              const SizedBox(height: AppSpacing.xxl),
              _OccurrenceHistoryList(taskId: item.taskId),
            ],
          ],
        ),
      ),
    );
  }
}

class _OccurrenceHistoryList extends ConsumerWidget {
  const _OccurrenceHistoryList({required this.taskId});

  final String taskId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    return FutureBuilder<List<TaskOccurrenceRow>>(
      future: ref.read(taskRepositoryProvider).getOccurrenceHistory(taskId),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const SizedBox.shrink();
        }
        final rows = snapshot.data!;
        final historical = rows
            .where((r) => r.status == 'completed' || r.status == 'skipped')
            .toList()
          ..sort((a, b) => b.scheduledDate.compareTo(a.scheduledDate));

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Completion history (${historical.length})',
              style: textTheme.titleMedium,
            ),
            const SizedBox(height: AppSpacing.sm),
            if (historical.isEmpty)
              Text(
                'No completed or skipped occurrences yet.',
                style: textTheme.bodySmall,
              )
            else
              for (final row in historical.take(10))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                  child: Row(
                    children: [
                      Icon(
                        row.status == 'completed'
                            ? Icons.check_circle_rounded
                            : Icons.skip_next_rounded,
                        size: 16,
                        color: row.status == 'completed'
                            ? colors.success
                            : colors.textSecondary,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          DateFormat('EEE, d MMM yyyy').format(
                            DateTimeUtils.parseLocalDateKey(row.scheduledDate),
                          ),
                          style: textTheme.bodyMedium,
                        ),
                      ),
                      Text(
                        row.status == 'completed' ? 'Completed' : 'Skipped',
                        style: textTheme.labelSmall,
                      ),
                    ],
                  ),
                ),
          ],
        );
      },
    );
  }
}
