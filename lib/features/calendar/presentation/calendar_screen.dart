import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/utils/clock_provider.dart';
import '../../../core/utils/date_time_utils.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../../shared/widgets/flow_empty_state.dart';
import '../../../shared/widgets/task_card.dart';
import '../../tasks/domain/task_models.dart';
import '../../tasks/presentation/tasks_providers.dart';
import '../../tasks/presentation/widgets/reschedule_sheet.dart';
import '../../tasks/presentation/widgets/task_detail_sheet.dart';
import '../../tasks/presentation/widgets/task_form_sheet.dart';
import '../domain/calendar_models.dart';
import 'calendar_providers.dart';
import 'widgets/month_year_picker_dialog.dart';
import 'widgets/monthly_calendar_grid.dart';

/// Monthly Calendar screen displaying status dots and selected-day task list
/// backed directly by `TaskRepository` and `TaskOccurrences`.
class CalendarScreen extends ConsumerWidget {
  const CalendarScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final displayedMonth = ref.watch(displayedMonthProvider);
    final selectedDate = ref.watch(selectedCalendarDateProvider);
    final weekStart =
        ref.watch(weekStartDayProvider).value ?? WeekStartDay.monday;
    final todayKey = DateTimeUtils.toLocalDateKey(ref.watch(nowProvider)());

    final monthGridAsync = ref.watch(monthGridProvider);
    final dayTasksAsync = ref.watch(selectedCalendarDayTasksProvider);
    final actions = ref.read(taskActionsProvider);

    final selectedDateTime = DateTimeUtils.parseLocalDateKey(selectedDate);
    final selectedDayHeader = selectedDate == todayKey
        ? 'Today \u00B7 ${DateFormat('EEE, d MMM').format(selectedDateTime)}'
        : DateFormat('EEE, d MMM yyyy').format(selectedDateTime);

    Future<bool> confirmAndDelete(TaskItem item) async {
      final confirmed = await showFlowConfirmDialog(
        context,
        title: 'Delete task?',
        message:
            'Delete "${item.title}"? Completed activity history and focus records remain preserved.',
        confirmLabel: 'Delete',
        isDestructive: true,
      );
      if (confirmed) {
        await actions.deleteTask(item.taskId);
      }
      return confirmed;
    }

    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'calendar_add_task_fab',
        backgroundColor: colors.accent,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
        ),
        onPressed: () =>
            showTaskFormSheet(context, initialDueDate: selectedDate),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add Task'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.pageHorizontal,
            AppSpacing.md,
            AppSpacing.pageHorizontal,
            96,
          ),
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: 'Back to Tasks',
                  onPressed: () {
                    if (context.canPop()) {
                      context.pop();
                    } else {
                      context.go('/tasks');
                    }
                  },
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    'Calendar',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.headlineMedium,
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () => context.push('/tasks/timeline'),
                  icon: const Icon(Icons.view_day_outlined, size: 17),
                  label: const Text('Timeline'),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            monthGridAsync.when(
              loading: () => const Padding(
                padding: EdgeInsets.all(AppSpacing.xl),
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (err, _) => FlowEmptyState(
                icon: Icons.error_outline_rounded,
                title: 'Could not load calendar',
                description: '$err',
              ),
              data: (cells) => MonthlyCalendarGrid(
                displayedMonth: displayedMonth,
                selectedDateKey: selectedDate,
                todayKey: todayKey,
                weekStart: weekStart,
                cells: cells,
                onSelectDate: (dateKey) => ref
                    .read(selectedCalendarDateProvider.notifier)
                    .selectDate(dateKey),
                onPreviousMonth: () =>
                    ref.read(displayedMonthProvider.notifier).previousMonth(),
                onNextMonth: () =>
                    ref.read(displayedMonthProvider.notifier).nextMonth(),
                onPickMonthYear: () async {
                  final picked = await showMonthYearPickerDialog(
                    context,
                    initial: displayedMonth,
                  );
                  if (picked != null) {
                    ref
                        .read(displayedMonthProvider.notifier)
                        .setMonthYear(picked);
                  }
                },
                onGoToToday: () =>
                    ref.read(selectedCalendarDateProvider.notifier).goToToday(),
              ),
            ),
            const SizedBox(height: AppSpacing.xl),
            Row(
              children: [
                Expanded(
                  child: Text(
                    selectedDayHeader,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleMedium,
                  ),
                ),
                dayTasksAsync.maybeWhen(
                  data: (items) {
                    final openCount = items.where((t) => t.isOpen).length;
                    final doneCount = items.where((t) => t.isCompleted).length;
                    return Text(
                      '$openCount open \u00B7 $doneCount done',
                      style: textTheme.labelMedium?.copyWith(
                        color: colors.textSecondary,
                      ),
                    );
                  },
                  orElse: () => const SizedBox.shrink(),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            dayTasksAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => FlowEmptyState(
                icon: Icons.error_outline_rounded,
                title: 'Unable to load tasks',
                description: '$err',
              ),
              data: (items) {
                if (items.isEmpty) {
                  return FlowEmptyState(
                    icon: Icons.event_available_outlined,
                    title: 'Nothing scheduled',
                    description:
                        'Tap + Add Task to schedule a task or habit on this date.',
                    action: OutlinedButton.icon(
                      onPressed: () => showTaskFormSheet(
                        context,
                        initialDueDate: selectedDate,
                      ),
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Schedule task'),
                    ),
                  );
                }

                return Column(
                  children: [
                    for (final item in items) ...[
                      TaskCard(
                        item: item,
                        todayKey: todayKey,
                        onToggleComplete: () => actions.toggleComplete(item),
                        onToggleInProgress: item.isCompleted
                            ? null
                            : () => actions.toggleInProgress(item),
                        onTap: () => showTaskDetailSheet(context, item),
                        onReschedule: () =>
                            showRescheduleSheet(context, ref, item),
                        onSkipOccurrence: item.isRecurring && item.isOpen
                            ? () => actions.skipOccurrence(item)
                            : null,
                        onDelete: () => confirmAndDelete(item),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                    ],
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
