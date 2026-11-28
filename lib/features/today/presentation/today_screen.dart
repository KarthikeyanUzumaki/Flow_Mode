import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/database/app_database.dart';
import '../../../core/services/google_auth_service.dart';
import '../../../core/services/google_tasks_sync_service.dart';
import '../../../core/utils/clock_provider.dart';
import '../../../core/utils/format_utils.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../../shared/widgets/floating_surface_style.dart';
import '../../../shared/widgets/flow_card.dart';
import '../../../shared/widgets/flow_empty_state.dart';
import '../../../shared/widgets/section_header.dart';
import '../../../shared/widgets/task_card.dart';
import '../../../shared/widgets/user_avatar.dart';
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

class _TodayScreenState extends ConsumerState<TodayScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _entranceController;
  late final Animation<double> _heroFade;
  late final Animation<Offset> _heroSlide;
  late final Animation<double> _cardsFade;
  late final Animation<Offset> _cardsSlide;
  late final Animation<double> _tasksFade;
  late final Animation<Offset> _tasksSlide;
  bool _entranceStarted = false;

  @override
  void initState() {
    super.initState();
    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    _heroFade = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(0.0, 0.72, curve: Curves.easeOutCubic),
    );
    _heroSlide = Tween<Offset>(
      begin: const Offset(0, 0.04),
      end: Offset.zero,
    ).animate(_heroFade);
    _cardsFade = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(0.12, 0.86, curve: Curves.easeOutCubic),
    );
    _cardsSlide = Tween<Offset>(
      begin: const Offset(0, 0.04),
      end: Offset.zero,
    ).animate(_cardsFade);
    _tasksFade = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(0.24, 1.0, curve: Curves.easeOutCubic),
    );
    _tasksSlide = Tween<Offset>(
      begin: const Offset(0, 0.04),
      end: Offset.zero,
    ).animate(_tasksFade);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(ref.read(googleTasksSyncProvider).pullFromGoogleTasks());
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_entranceStarted) {
      _entranceStarted = true;
      if (MediaQuery.of(context).disableAnimations) {
        _entranceController.value = 1.0;
      } else {
        _entranceController.forward();
      }
    }
  }

  @override
  void dispose() {
    _entranceController.dispose();
    super.dispose();
  }

  String _greetingForHour(int hour) {
    if (hour < 12) return 'Good morning!';
    if (hour < 17) return 'Good afternoon!';
    return 'Good evening!';
  }

  @override
  Widget build(BuildContext context) {
    final loadStatus = ref.watch(
      todayDashboardProvider.select(
        (v) => (
          isInitialLoading: v.isLoading && !v.hasValue,
          error: v.hasError && !v.hasValue ? v.error : null,
        ),
      ),
    );
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final now = widget.nowOverride ?? ref.watch(nowProvider)();
    final formattedDate = DateFormat('EEE, d MMM').format(now);

    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'today_add_task_fab',
        backgroundColor: Theme.of(context).colorScheme.primary,
        foregroundColor: Theme.of(context).colorScheme.onPrimary,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
        ),
        onPressed: () => showTaskFormSheet(context),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add Task'),
      ),
      body: SafeArea(
        child: loadStatus.error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.pageHorizontal),
                  child: FlowEmptyState(
                    icon: Icons.error_outline_rounded,
                    title: 'Unable to load Today',
                    description: '${loadStatus.error}',
                    action: FilledButton(
                      onPressed: () => ref.invalidate(allTasksProvider),
                      child: const Text('Retry'),
                    ),
                  ),
                ),
              )
            : loadStatus.isInitialLoading
                ? const Center(child: CircularProgressIndicator())
                : ListView(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.pageHorizontal,
                      AppSpacing.lg,
                      AppSpacing.pageHorizontal,
                      96,
                    ),
                    children: [
                      const _TodayHeaderRow(),
                      const SizedBox(height: AppSpacing.lg),
                      RepaintBoundary(
                        child: FadeTransition(
                          opacity: _heroFade,
                          child: SlideTransition(
                            position: _heroSlide,
                            child: Text(
                              '${_greetingForHour(now.hour)} \u00B7 $formattedDate',
                              style: textTheme.bodySmall?.copyWith(
                                color: colors.textSecondary,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      RepaintBoundary(
                        child: FadeTransition(
                          opacity: _heroFade,
                          child: SlideTransition(
                            position: _heroSlide,
                            child: Text.rich(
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
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xxl),
                      FadeTransition(
                        opacity: _cardsFade,
                        child: SlideTransition(
                          position: _cardsSlide,
                          child: const SectionHeader(title: 'Daily progress'),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      RepaintBoundary(
                        child: FadeTransition(
                          opacity: _cardsFade,
                          child: SlideTransition(
                            position: _cardsSlide,
                            child: const _TodayBentoSection(),
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      RepaintBoundary(
                        child: FadeTransition(
                          opacity: _cardsFade,
                          child: SlideTransition(
                            position: _cardsSlide,
                            child: const _TodayFocusSection(),
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xxl),
                      FadeTransition(
                        opacity: _tasksFade,
                        child: SlideTransition(
                          position: _tasksSlide,
                          child: const _TodayTasksHeader(),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      FadeTransition(
                        opacity: _tasksFade,
                        child: SlideTransition(
                          position: _tasksSlide,
                          child: const _TodayTasksListSection(),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xxl),
                      FadeTransition(
                        opacity: _tasksFade,
                        child: SlideTransition(
                          position: _tasksSlide,
                          child: const _PendingTasksHeader(),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      const _PendingTasksListSection(),
                      const SizedBox(height: AppSpacing.xxl),
                      const _TomorrowTasksHeader(),
                      const SizedBox(height: AppSpacing.sm),
                      const _TomorrowTasksListSection(),
                    ],
                  ),
      ),
    );
  }
}

Future<bool> _confirmAndDeleteTask(
  BuildContext context,
  WidgetRef ref,
  TaskItem item,
) async {
  final confirmed = await showFlowConfirmDialog(
    context,
    title: 'Delete task?',
    message:
        'Delete "${item.title}"? Completed activity history and focus records remain preserved.',
    confirmLabel: 'Delete',
    isDestructive: true,
  );
  if (confirmed) {
    await ref.read(taskActionsProvider).deleteTask(item.taskId);
  }
  return confirmed;
}

class _TodayBentoSection extends ConsumerWidget {
  const _TodayBentoSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bento = ref.watch(
      todayDashboardProvider.select(
        (v) {
          final d = v.value;
          if (d == null) return null;
          return (
            urgentHighPriorityTasks: d.urgentHighPriorityTasks,
            totalHighPriorityOpenCount: d.totalHighPriorityOpenCount,
            completedTodayCount: d.completedTodayCount,
            todayTaskDenominator: d.todayTaskDenominator,
            inProgressCount: d.inProgressCount,
            taskGoalCount: d.dailyGoal.taskGoalCount,
          );
        },
      ),
    );
    if (bento == null) return const SizedBox.shrink();
    final actions = ref.read(taskActionsProvider);

    return DailyProgressBento(
      urgentHighPriorityTasks: bento.urgentHighPriorityTasks,
      totalHighPriorityOpenCount: bento.totalHighPriorityOpenCount,
      completedTodayCount: bento.completedTodayCount,
      todayTaskDenominator: bento.todayTaskDenominator,
      inProgressCount: bento.inProgressCount,
      taskGoalCount: bento.taskGoalCount,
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
    );
  }
}

class _TodayFocusSection extends ConsumerWidget {
  const _TodayFocusSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final focus = ref.watch(
      todayDashboardProvider.select(
        (v) {
          final d = v.value;
          if (d == null) return null;
          return (
            focusedSeconds: d.todayFocusSeconds,
            goalMinutes: d.dailyGoal.focusGoalMinutes,
            remainingSeconds: d.remainingFocusSeconds,
            progress: d.focusGoalProgress,
            dailyGoal: d.dailyGoal,
          );
        },
      ),
    );
    if (focus == null) return const SizedBox.shrink();

    return DailyFocusGoalCard(
      focusedSeconds: focus.focusedSeconds,
      goalMinutes: focus.goalMinutes,
      remainingSeconds: focus.remainingSeconds,
      progress: focus.progress,
      onEditGoal: () => showDailyGoalSheet(context, ref, focus.dailyGoal),
      onStartFocus: () => context.push('/focus'),
    );
  }
}

class _TodayTasksHeader extends ConsumerWidget {
  const _TodayTasksHeader();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(
      todayDashboardProvider.select((v) => v.value?.todayTasks.length ?? 0),
    );
    return SectionHeader(
      title: 'Tasks today',
      count: count,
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
          color: context.flowColors.textPrimary,
        ),
      ),
    );
  }
}

class _TodayTasksListSection extends ConsumerWidget {
  const _TodayTasksListSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final slice = ref.watch(
      todayDashboardProvider.select(
        (v) {
          final d = v.value;
          if (d == null) return null;
          return (items: d.todayTasks, todayKey: d.todayKey);
        },
      ),
    );
    if (slice == null) return const SizedBox.shrink();
    final actions = ref.read(taskActionsProvider);

    return _TaskSectionList(
      items: slice.items,
      todayKey: slice.todayKey,
      emptyTitle: 'No tasks for today',
      emptySubtitle: 'Tap + Add Task to plan something focused.',
      onToggleComplete: actions.toggleComplete,
      onToggleInProgress: actions.toggleInProgress,
      onSkipOccurrence: actions.skipOccurrence,
      onTap: (item) => showTaskDetailSheet(context, item),
      onReschedule: (item) => showRescheduleSheet(context, ref, item),
      onDelete: (item) => _confirmAndDeleteTask(context, ref, item),
    );
  }
}

class _PendingTasksHeader extends ConsumerWidget {
  const _PendingTasksHeader();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(
      todayDashboardProvider.select((v) => v.value?.pendingTasks.length ?? 0),
    );
    final colors = context.flowColors;
    return SectionHeader(
      title: 'Pending',
      count: count,
      trailing: count > 0
          ? Text(
              'Overdue',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: colors.danger,
                    fontWeight: FontWeight.w600,
                  ),
            )
          : null,
    );
  }
}

class _PendingTasksListSection extends ConsumerWidget {
  const _PendingTasksListSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final slice = ref.watch(
      todayDashboardProvider.select(
        (v) {
          final d = v.value;
          if (d == null) return null;
          return (items: d.pendingTasks, todayKey: d.todayKey);
        },
      ),
    );
    if (slice == null) return const SizedBox.shrink();
    final actions = ref.read(taskActionsProvider);

    return _TaskSectionList(
      items: slice.items,
      todayKey: slice.todayKey,
      emptyTitle: 'No overdue tasks',
      emptySubtitle: 'All past due tasks are cleared.',
      onToggleComplete: actions.toggleComplete,
      onToggleInProgress: actions.toggleInProgress,
      onSkipOccurrence: actions.skipOccurrence,
      onTap: (item) => showTaskDetailSheet(context, item),
      onReschedule: (item) => showRescheduleSheet(context, ref, item),
      onDelete: (item) => _confirmAndDeleteTask(context, ref, item),
    );
  }
}

class _TomorrowTasksHeader extends ConsumerWidget {
  const _TomorrowTasksHeader();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(
      todayDashboardProvider.select((v) => v.value?.tomorrowTasks.length ?? 0),
    );
    return SectionHeader(
      title: "Tomorrow's tasks",
      count: count,
    );
  }
}

class _TomorrowTasksListSection extends ConsumerWidget {
  const _TomorrowTasksListSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final slice = ref.watch(
      todayDashboardProvider.select(
        (v) {
          final d = v.value;
          if (d == null) return null;
          return (items: d.tomorrowTasks, todayKey: d.todayKey);
        },
      ),
    );
    if (slice == null) return const SizedBox.shrink();
    final actions = ref.read(taskActionsProvider);

    return _TaskSectionList(
      items: slice.items,
      todayKey: slice.todayKey,
      emptyTitle: 'Nothing scheduled for tomorrow',
      emptySubtitle: 'Tasks due tomorrow will appear here.',
      onToggleComplete: actions.toggleComplete,
      onToggleInProgress: actions.toggleInProgress,
      onSkipOccurrence: actions.skipOccurrence,
      onTap: (item) => showTaskDetailSheet(context, item),
      onReschedule: (item) => showRescheduleSheet(context, ref, item),
      onDelete: (item) => _confirmAndDeleteTask(context, ref, item),
    );
  }
}

void _showAlertsSheet(
  BuildContext context, {
  required List<TaskItem> pendingTasks,
  required List<ReminderRow> reminders,
  required String todayKey,
}) {
    final mediaQuery = MediaQuery.of(context);
    final safeBottom = mediaQuery.padding.bottom;
    final tabBarBottomInset =
        math.max(safeBottom, FloatingSurfaceStyle.bottomMargin) +
            FloatingSurfaceStyle.bottomMargin;
    final panelBottomOffset = FloatingSurfaceStyle.tabBarHeight +
        tabBarBottomInset +
        FloatingSurfaceStyle.panelGapAboveTabBar;
    final maxPanelHeight = mediaQuery.size.height * 0.56;

    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss notifications',
      barrierColor: Colors.black26,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (ctx, animation, secondaryAnimation) {
        final colors = ctx.flowColors;
        final textTheme = Theme.of(ctx).textTheme;

        return SafeArea(
          bottom: false,
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                FloatingSurfaceStyle.horizontalMargin,
                AppSpacing.lg,
                FloatingSurfaceStyle.horizontalMargin,
                panelBottomOffset,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxPanelHeight),
                child: Material(
                  color: Colors.transparent,
                  child: Container(
                    key: const ValueKey('floating_notifications_panel'),
                    decoration: FloatingSurfaceStyle.pillDecoration(
                      ctx,
                      elevatedDialog: true,
                    ),
                    child: ClipRRect(
                      borderRadius: FloatingSurfaceStyle.borderRadius,
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(AppSpacing.pageHorizontal),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  'Reminders & Pending',
                                  style: textTheme.titleLarge,
                                ),
                                IconButton(
                                  tooltip: 'Close',
                                  onPressed: () => Navigator.of(ctx).pop(),
                                  icon: Icon(
                                    Icons.close_rounded,
                                    size: 20,
                                    color: colors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: AppSpacing.sm),
                            if (pendingTasks.isEmpty && reminders.isEmpty)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: AppSpacing.lg,
                                ),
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
                                  leading: Icon(
                                    Icons.schedule_rounded,
                                    color: colors.danger,
                                  ),
                                  title: Text(
                                    '${pendingTasks.length} overdue ${pendingTasks.length == 1 ? 'task' : 'tasks'}',
                                  ),
                                  subtitle: Text(
                                    pendingTasks
                                        .map((e) => e.title)
                                        .take(3)
                                        .join(', '),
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
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
      transitionBuilder: (ctx, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
            alignment: Alignment.bottomCenter,
            child: child,
          ),
        );
      },
    );
  }

class _TodayHeaderRow extends ConsumerWidget {
  const _TodayHeaderRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.flowColors;
    final currentUser = ref.watch(googleAuthProvider.select((s) => s.currentUser));
    final alertCount = ref.watch(
      todayDashboardProvider.select((v) => v.value?.alertCount ?? 0),
    );

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Tooltip(
          message: 'Account & Settings',
          child: UserAvatar(
            photoUrl: currentUser?.photoUrl,
            displayName: currentUser?.displayName ?? currentUser?.email ?? '',
            size: 36,
            semanticsLabel: 'Account avatar',
            onTap: () => context.go('/settings'),
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Material(
              color: colors.surface,
              shape: CircleBorder(side: BorderSide(color: colors.divider)),
              child: InkWell(
                onTap: () => context.push('/scoreboard'),
                customBorder: const CircleBorder(),
                child: Tooltip(
                  message: 'Scoreboard',
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: Icon(
                      Icons.emoji_events_outlined,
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
                onTap: () => context.push('/tasks/calendar'),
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
                onTap: () {
                  final state = ref.read(todayDashboardProvider).value;
                  if (state == null) return;
                  _showAlertsSheet(
                    context,
                    pendingTasks: state.pendingTasks,
                    reminders: state.todayReminders,
                    todayKey: state.todayKey,
                  );
                },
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
          RepaintBoundary(
            child: TaskCard(
              item: items[i],
              todayKey: todayKey,
              onToggleComplete: () => onToggleComplete(items[i]),
              onToggleInProgress: () => onToggleInProgress(items[i]),
              onSkipOccurrence: () => onSkipOccurrence(items[i]),
              onTap: () => onTap(items[i]),
              onReschedule: () => onReschedule(items[i]),
              onDelete: () => onDelete(items[i]),
            ),
          ),
          if (i < items.length - 1) const SizedBox(height: AppSpacing.sm),
        ],
      ],
    );
  }
}
