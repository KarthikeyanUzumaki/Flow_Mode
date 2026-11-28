import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/database/app_database.dart';
import '../../../core/services/supabase_sync_service.dart';
import '../../../core/utils/format_utils.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../../shared/widgets/flow_card.dart';
import '../../../shared/widgets/flow_empty_state.dart';
import '../../../shared/widgets/section_header.dart';
import '../../../shared/widgets/task_card.dart';
import '../../tasks/domain/task_models.dart';
import '../../tasks/presentation/tasks_providers.dart';
import '../../tasks/presentation/widgets/reschedule_sheet.dart';
import '../../tasks/presentation/widgets/task_detail_sheet.dart';
import '../../tasks/presentation/widgets/task_form_sheet.dart';
import 'today_providers.dart';
import 'widgets/daily_focus_goal_card.dart';
import 'widgets/daily_goal_sheet.dart';
import 'widgets/daily_progress_bento.dart';

/// Primary Today Dashboard screen inspired by reference image 1.
class TodayScreen extends ConsumerStatefulWidget {
  const TodayScreen({super.key, this.nowOverride});

  final DateTime? nowOverride;

  @override
  ConsumerState<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends ConsumerState<TodayScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(
          ref
              .read(supabaseSyncServiceProvider)
              .pullIncomingTasks(respectCooldown: true),
        );
      }
    });
  }

  String _greetingForHour(int hour) {
    if (hour < 12) return 'Good morning!';
    if (hour < 17) return 'Good afternoon!';
    return 'Good evening!';
  }

  @override
  Widget build(BuildContext context) {
    final dashboardAsync = ref.watch(todayDashboardProvider);
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'today_add_task_fab',
        backgroundColor: colors.accent,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
        ),
        onPressed: () => showTaskFormSheet(context),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add Task'),
      ),
      body: SafeArea(
        child: dashboardAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => Center(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.pageHorizontal),
              child: FlowEmptyState(
                icon: Icons.error_outline_rounded,
                title: 'Unable to load Today',
                description: '$error',
                action: FilledButton(
                  onPressed: () => ref.invalidate(allTasksProvider),
                  child: const Text('Retry'),
                ),
              ),
            ),
          ),
          data: (state) {
            final now = widget.nowOverride ?? state.now;
            final formattedDate = DateFormat('EEE, d MMM').format(now);
            final actions = ref.read(taskActionsProvider);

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

    return ListView(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.pageHorizontal,
                AppSpacing.lg,
                AppSpacing.pageHorizontal,
                96,
              ),
              children: [
                _TodayHeaderRow(
                  alertCount: state.alertCount,
                  onTapCalendar: () => context.push('/tasks/calendar'),
                  onTapAlerts: () => _showAlertsSheet(
                    context,
                    pendingTasks: state.pendingTasks,
                    reminders: state.todayReminders,
                    todayKey: state.todayKey,
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                Text(
                  '${_greetingForHour(now.hour)} \u00B7 $formattedDate',
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.textSecondary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: "Let's start a\n",
                        style: textTheme.headlineLarge?.copyWith(
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                      TextSpan(
                        text: 'productive day',
                        style: textTheme.headlineLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.xxl),
                const SectionHeader(title: 'Daily progress'),
                const SizedBox(height: AppSpacing.md),
                DailyProgressBento(
                  urgentHighPriorityTasks: state.urgentHighPriorityTasks,
                  totalHighPriorityOpenCount: state.totalHighPriorityOpenCount,
                  completedTodayCount: state.completedTodayCount,
                  todayTaskDenominator: state.todayTaskDenominator,
                  inProgressCount: state.inProgressCount,
                  taskGoalCount: state.dailyGoal.taskGoalCount,
                  onToggleComplete: actions.toggleComplete,
                  onTapTask: (item) => showTaskDetailSheet(context, item),
                  onTapCompletedCard: () {
                    ref
                        .read(taskFilterProvider.notifier)
                        .setSection(TaskOrgSection.completed);
                    context.go('/tasks');
                  },
                  onTapInProgressCard: () {
                    ref
                        .read(taskFilterProvider.notifier)
                        .setSection(TaskOrgSection.allOpen);
                    context.go('/tasks');
                  },
                  onTapAddHighPriority: () => showTaskFormSheet(context),
                ),
                const SizedBox(height: AppSpacing.lg),
                DailyFocusGoalCard(
                  focusedSeconds: state.todayFocusSeconds,
                  goalMinutes: state.dailyGoal.focusGoalMinutes,
                  remainingSeconds: state.remainingFocusSeconds,
                  progress: state.focusGoalProgress,
                  onEditGoal: () =>
                      showDailyGoalSheet(context, ref, state.dailyGoal),
                  onStartFocus: () => context.push('/focus'),
                ),
                const SizedBox(height: AppSpacing.xxl),
                SectionHeader(
                  title: 'Tasks today',
                  count: state.todayTasks.length,
                  trailing: IconButton(
                    tooltip: 'View all tasks',
                    onPressed: () {
                      ref
                          .read(taskFilterProvider.notifier)
                          .setSection(TaskOrgSection.today);
                      context.go('/tasks');
                    },
                    icon: Icon(
                      Icons.north_east_rounded,
                      size: 20,
                      color: colors.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                _TaskSectionList(
                  items: state.todayTasks,
                  todayKey: state.todayKey,
                  emptyTitle: 'No tasks for today',
                  emptySubtitle: 'Tap + Add Task to plan something focused.',
                  onToggleComplete: actions.toggleComplete,
                  onToggleInProgress: actions.toggleInProgress,
                  onSkipOccurrence: actions.skipOccurrence,
                  onTap: (item) => showTaskDetailSheet(context, item),
                  onReschedule: (item) =>
                      showRescheduleSheet(context, ref, item),
                  onDelete: confirmAndDelete,
                ),
                const SizedBox(height: AppSpacing.xxl),
                SectionHeader(
                  title: 'Pending',
                  count: state.pendingTasks.length,
                  trailing: state.pendingTasks.isNotEmpty
                      ? Text(
                          'Overdue',
                          style: textTheme.labelSmall?.copyWith(
                            color: colors.danger,
                            fontWeight: FontWeight.w600,
                          ),
                        )
                      : null,
                ),
                const SizedBox(height: AppSpacing.sm),
                _TaskSectionList(
                  items: state.pendingTasks,
                  todayKey: state.todayKey,
                  emptyTitle: 'No overdue tasks',
                  emptySubtitle: 'All past due tasks are cleared.',
                  onToggleComplete: actions.toggleComplete,
                  onToggleInProgress: actions.toggleInProgress,
                  onSkipOccurrence: actions.skipOccurrence,
                  onTap: (item) => showTaskDetailSheet(context, item),
                  onReschedule: (item) =>
                      showRescheduleSheet(context, ref, item),
                  onDelete: confirmAndDelete,
                ),
                const SizedBox(height: AppSpacing.xxl),
                SectionHeader(
                  title: "Tomorrow's tasks",
                  count: state.tomorrowTasks.length,
                ),
                const SizedBox(height: AppSpacing.sm),
                _TaskSectionList(
                  items: state.tomorrowTasks,
                  todayKey: state.todayKey,
                  emptyTitle: 'Nothing scheduled for tomorrow',
                  emptySubtitle: 'Tasks due tomorrow will appear here.',
                  onToggleComplete: actions.toggleComplete,
                  onToggleInProgress: actions.toggleInProgress,
                  onSkipOccurrence: actions.skipOccurrence,
                  onTap: (item) => showTaskDetailSheet(context, item),
                  onReschedule: (item) =>
                      showRescheduleSheet(context, ref, item),
                  onDelete: confirmAndDelete,
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  void _showAlertsSheet(
    BuildContext context, {
    required List<TaskItem> pendingTasks,
    required List<ReminderRow> reminders,
    required String todayKey,
  }) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        final colors = ctx.flowColors;
        final textTheme = Theme.of(ctx).textTheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.pageHorizontal),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Reminders & Pending', style: textTheme.titleLarge),
                const SizedBox(height: AppSpacing.md),
                if (pendingTasks.isEmpty && reminders.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
                    child: Text(
                      'No overdue items or upcoming reminders for today.',
                      style: textTheme.bodyMedium?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  )
                else ...[
                  if (pendingTasks.isNotEmpty)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.schedule_rounded, color: colors.danger),
                      title: Text(
                        '${pendingTasks.length} overdue ${pendingTasks.length == 1 ? 'task' : 'tasks'}',
                      ),
                      subtitle: Text(
                        pendingTasks.map((e) => e.title).take(3).join(', '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  for (final rem in reminders.take(5))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        Icons.notifications_active_outlined,
                        color: colors.accent,
                      ),
                      title: Text(rem.title),
                      subtitle: Text(
                        FormatUtils.formatTaskDueLabel(
                          dueDate: rem.localDate,
                          dueTimeMinutes: rem.remindTimeMinutes,
                          todayKey: todayKey,
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class _TodayHeaderRow extends StatelessWidget {
  const _TodayHeaderRow({
    required this.alertCount,
    required this.onTapCalendar,
    required this.onTapAlerts,
  });

  final int alertCount;
  final VoidCallback onTapCalendar;
  final VoidCallback onTapAlerts;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Semantics(
          label: 'Flow Mode logo',
          image: true,
          child: Image.asset(
            'assets/images/logo.png',
            width: 44,
            height: 44,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Material(
              color: colors.surface,
              shape: CircleBorder(side: BorderSide(color: colors.divider)),
              child: InkWell(
                onTap: onTapCalendar,
                customBorder: const CircleBorder(),
                child: Tooltip(
                  message: 'Open calendar',
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: Icon(
                      Icons.calendar_month_outlined,
                      color: colors.textPrimary,
                      size: 20,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.xs),
            Material(
              color: colors.surface,
              shape: CircleBorder(side: BorderSide(color: colors.divider)),
              child: InkWell(
                onTap: onTapAlerts,
                customBorder: const CircleBorder(),
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Icon(
                        Icons.notifications_none_rounded,
                        color: colors.textPrimary,
                        size: 22,
                      ),
                      if (alertCount > 0)
                        Positioned(
                          top: 11,
                          right: 11,
                          child: Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: colors.accent,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _TaskSectionList extends StatelessWidget {
  const _TaskSectionList({
    required this.items,
    required this.todayKey,
    required this.emptyTitle,
    required this.emptySubtitle,
    required this.onToggleComplete,
    required this.onToggleInProgress,
    required this.onSkipOccurrence,
    required this.onTap,
    required this.onReschedule,
    required this.onDelete,
  });

  final List<TaskItem> items;
  final String todayKey;
  final String emptyTitle;
  final String emptySubtitle;
  final ValueChanged<TaskItem> onToggleComplete;
  final ValueChanged<TaskItem> onToggleInProgress;
  final ValueChanged<TaskItem> onSkipOccurrence;
  final ValueChanged<TaskItem> onTap;
  final ValueChanged<TaskItem> onReschedule;
  final Future<bool> Function(TaskItem) onDelete;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colors = context.flowColors;

    if (items.isEmpty) {
      return FlowCard(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(emptyTitle, style: textTheme.titleMedium),
            const SizedBox(height: AppSpacing.xxs),
            Text(
              emptySubtitle,
              style: textTheme.bodySmall?.copyWith(color: colors.textSecondary),
            ),
          ],
        ),
      );
    }

    return Column(
      children: [
        for (int i = 0; i < items.length; i++) ...[
          TaskCard(
            item: items[i],
            todayKey: todayKey,
            onToggleComplete: () => onToggleComplete(items[i]),
            onToggleInProgress: () => onToggleInProgress(items[i]),
            onSkipOccurrence: () => onSkipOccurrence(items[i]),
            onTap: () => onTap(items[i]),
            onReschedule: () => onReschedule(items[i]),
            onDelete: () => onDelete(items[i]),
          ),
          if (i < items.length - 1) const SizedBox(height: AppSpacing.sm),
        ],
      ],
    );
  }
}
