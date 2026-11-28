import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/utils/clock_provider.dart';
import '../../../core/utils/date_time_utils.dart';
import '../../../shared/widgets/flow_empty_state.dart';
import '../../tasks/domain/task_models.dart';
import '../../tasks/presentation/tasks_providers.dart';
import '../../tasks/presentation/widgets/task_detail_sheet.dart';
import '../../tasks/presentation/widgets/task_form_sheet.dart';
import '../domain/calendar_models.dart';
import 'calendar_providers.dart';
import 'widgets/month_year_picker_dialog.dart';
import 'widgets/vertical_timeline_grid.dart';

/// Unified Daily (vertical 24-hour) and Weekly (7-day scrollable columns)
/// timeline workspace synchronized with `TaskRepository` and `TaskOccurrences`.
class TimelineScreen extends ConsumerStatefulWidget {
  const TimelineScreen({super.key});

  @override
  ConsumerState<TimelineScreen> createState() => _TimelineScreenState();
}

class _TimelineScreenState extends ConsumerState<TimelineScreen> {
  static const double _hourHeight = 64.0;

  late final ScrollController _verticalController;
  Timer? _minuteTicker;
  late int _currentMinuteOffset;

  @override
  void initState() {
    super.initState();
    final now = ref.read(nowProvider)();
    _currentMinuteOffset = now.hour * 60 + now.minute;
    final initialHour = (now.hour - 1).clamp(6, 17);
    _verticalController = ScrollController(
      initialScrollOffset: initialHour * _hourHeight,
    );

    _minuteTicker = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!mounted) return;
      final current = ref.read(nowProvider)();
      final mins = current.hour * 60 + current.minute;
      if (mins != _currentMinuteOffset) {
        setState(() => _currentMinuteOffset = mins);
      }
    });
  }

  @override
  void dispose() {
    _minuteTicker?.cancel();
    _verticalController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final viewMode = ref.watch(timelineViewModeProvider);
    final selectedDate = ref.watch(selectedCalendarDateProvider);
    final weekStart =
        ref.watch(weekStartDayProvider).value ?? WeekStartDay.monday;
    final weekDates = ref.watch(selectedWeekDateKeysProvider);
    final todayKey = DateTimeUtils.toLocalDateKey(ref.watch(nowProvider)());
    final selectedDt = DateTimeUtils.parseLocalDateKey(selectedDate);
    final headerMonthLabel = DateFormat('MMM yyyy').format(selectedDt);
    final actions = ref.read(taskActionsProvider);

    final dayTimelineAsync = ref.watch(selectedDayTimelineProvider);
    final weekTimelineAsync = ref.watch(selectedWeekTimelineProvider);

    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'timeline_add_task_fab',
        backgroundColor: colors.accent,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
        ),
        onPressed: () => showTaskFormSheet(
          context,
          initialDueDate: selectedDate,
        ),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add Task'),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.sm,
                AppSpacing.sm,
                AppSpacing.pageHorizontal,
                AppSpacing.xs,
              ),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Back',
                    onPressed: () {
                      if (context.canPop()) {
                        context.pop();
                      } else {
                        context.go('/tasks');
                      }
                    },
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                  Expanded(
                    child: InkWell(
                      onTap: () async {
                        final picked = await showMonthYearPickerDialog(
                          context,
                          initial: CalendarMonthYear(
                            selectedDt.year,
                            selectedDt.month,
                          ),
                        );
                        if (picked != null) {
                          final nextDate = DateTimeUtils.formatDateParts(
                            picked.year,
                            picked.month,
                            1,
                          );
                          ref
                              .read(selectedCalendarDateProvider.notifier)
                              .selectDate(nextDate);
                        }
                      },
                      borderRadius: BorderRadius.circular(AppRadii.sm),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.xs,
                          vertical: AppSpacing.xs,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                headerMonthLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.titleLarge,
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 20,
                              color: colors.textSecondary,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (selectedDate != todayKey)
                    Padding(
                      padding: const EdgeInsets.only(right: AppSpacing.xs),
                      child: ActionChip(
                        visualDensity: VisualDensity.compact,
                        label: const Text('Today'),
                        onPressed: () => ref
                            .read(selectedCalendarDateProvider.notifier)
                            .goToToday(),
                      ),
                    ),
                  IconButton(
                    tooltip: 'Monthly calendar',
                    onPressed: () => context.push('/tasks/calendar'),
                    icon: const Icon(Icons.calendar_month_outlined),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.pageHorizontal,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      DateFormat('EEEE, d MMM').format(selectedDt),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyMedium?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  ),
                  SegmentedButton<TimelineViewMode>(
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    segments: const <ButtonSegment<TimelineViewMode>>[
                      ButtonSegment<TimelineViewMode>(
                        value: TimelineViewMode.daily,
                        label: Text('Daily'),
                      ),
                      ButtonSegment<TimelineViewMode>(
                        value: TimelineViewMode.weekly,
                        label: Text('Weekly'),
                      ),
                    ],
                    selected: <TimelineViewMode>{viewMode},
                    onSelectionChanged: (selection) {
                      ref
                          .read(timelineViewModeProvider.notifier)
                          .setMode(selection.first);
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            _WeekSelectorStrip(
              weekDates: weekDates,
              selectedDateKey: selectedDate,
              todayKey: todayKey,
              weekStart: weekStart,
              schedulesByDate: weekTimelineAsync.value ?? const {},
              onPreviousWeek: () => ref
                  .read(selectedCalendarDateProvider.notifier)
                  .shiftDays(-7),
              onNextWeek: () =>
                  ref.read(selectedCalendarDateProvider.notifier).shiftDays(7),
              onSelectDate: (dateKey) => ref
                  .read(selectedCalendarDateProvider.notifier)
                  .selectDate(dateKey),
            ),
            if (viewMode == TimelineViewMode.daily)
              dayTimelineAsync.maybeWhen(
                data: (schedule) => schedule.allDayTasks.isEmpty
                    ? const SizedBox.shrink()
                    : _AllDayTasksStrip(
                        tasks: schedule.allDayTasks,
                        onTapTask: (item) => showTaskDetailSheet(context, item),
                      ),
                orElse: () => const SizedBox.shrink(),
              ),
            Expanded(
              child: viewMode == TimelineViewMode.daily
                  ? dayTimelineAsync.when(
                      loading: () =>
                          const Center(child: CircularProgressIndicator()),
                      error: (err, _) => FlowEmptyState(
                        icon: Icons.error_outline_rounded,
                        title: 'Could not load timeline',
                        description: '$err',
                      ),
                      data: (schedule) => VerticalTimelineGrid(
                        verticalController: _verticalController,
                        dateKeys: <String>[selectedDate],
                        schedulesByDate: <String, DayTimelineSchedule>{
                          selectedDate: schedule,
                        },
                        selectedDateKey: selectedDate,
                        todayKey: todayKey,
                        nowMinutesOfDay: _currentMinuteOffset,
                        isWeekly: false,
                        hourHeight: _hourHeight,
                        onTapTask: (item) => showTaskDetailSheet(context, item),
                        onToggleComplete: (item) =>
                            actions.toggleComplete(item),
                        onTapEmptySlot: (dateKey, timeMinutes) =>
                            showTaskFormSheet(
                          context,
                          initialDueDate: dateKey,
                          initialDueTimeMinutes: timeMinutes,
                        ),
                      ),
                    )
                  : weekTimelineAsync.when(
                      loading: () =>
                          const Center(child: CircularProgressIndicator()),
                      error: (err, _) => FlowEmptyState(
                        icon: Icons.error_outline_rounded,
                        title: 'Could not load weekly timeline',
                        description: '$err',
                      ),
                      data: (map) => VerticalTimelineGrid(
                        verticalController: _verticalController,
                        dateKeys: weekDates,
                        schedulesByDate: map,
                        selectedDateKey: selectedDate,
                        todayKey: todayKey,
                        nowMinutesOfDay: _currentMinuteOffset,
                        isWeekly: true,
                        hourHeight: _hourHeight,
                        onSelectDayColumn: (dateKey) => ref
                            .read(selectedCalendarDateProvider.notifier)
                            .selectDate(dateKey),
                        onTapTask: (item) => showTaskDetailSheet(context, item),
                        onToggleComplete: (item) =>
                            actions.toggleComplete(item),
                        onTapEmptySlot: (dateKey, timeMinutes) =>
                            showTaskFormSheet(
                          context,
                          initialDueDate: dateKey,
                          initialDueTimeMinutes: timeMinutes,
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WeekSelectorStrip extends StatelessWidget {
  const _WeekSelectorStrip({
    required this.weekDates,
    required this.selectedDateKey,
    required this.todayKey,
    required this.weekStart,
    required this.schedulesByDate,
    required this.onPreviousWeek,
    required this.onNextWeek,
    required this.onSelectDate,
  });

  final List<String> weekDates;
  final String selectedDateKey;
  final String todayKey;
  final WeekStartDay weekStart;
  final Map<String, DayTimelineSchedule> schedulesByDate;
  final VoidCallback onPreviousWeek;
  final VoidCallback onNextWeek;
  final ValueChanged<String> onSelectDate;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final isCompact = MediaQuery.sizeOf(context).width < 360;

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: isCompact ? AppSpacing.xs : AppSpacing.sm,
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Previous week',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 40),
            onPressed: onPreviousWeek,
            icon: const Icon(Icons.chevron_left_rounded, size: 20),
          ),
          Expanded(
            child: Row(
              children: [
                for (final dateKey in weekDates)
                  Expanded(
                    child: _WeekDayStripTile(
                      dateKey: dateKey,
                      isSelected: dateKey == selectedDateKey,
                      isToday: dateKey == todayKey,
                      hasTasks: (() {
                        final sched = schedulesByDate[dateKey];
                        if (sched == null) return false;
                        return sched.allDayTasks.isNotEmpty ||
                            sched.timedBlocks.isNotEmpty;
                      })(),
                      isCompact: isCompact,
                      textTheme: textTheme,
                      colors: colors,
                      onTap: () => onSelectDate(dateKey),
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Next week',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 40),
            onPressed: onNextWeek,
            icon: const Icon(Icons.chevron_right_rounded, size: 20),
          ),
        ],
      ),
    );
  }
}

class _WeekDayStripTile extends StatelessWidget {
  const _WeekDayStripTile({
    required this.dateKey,
    required this.isSelected,
    required this.isToday,
    required this.hasTasks,
    required this.isCompact,
    required this.textTheme,
    required this.colors,
    required this.onTap,
  });

  final String dateKey;
  final bool isSelected;
  final bool isToday;
  final bool hasTasks;
  final bool isCompact;
  final TextTheme textTheme;
  final AppColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dt = DateTimeUtils.parseLocalDateKey(dateKey);
    final weekdayShort = DateFormat('E').format(dt).substring(0, isCompact ? 1 : 3);

    return Semantics(
      button: true,
      selected: isSelected,
      label: dateKey,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.md),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 6),
          margin: const EdgeInsets.symmetric(horizontal: 1.5),
          decoration: BoxDecoration(
            color: isSelected
                ? colors.accent
                : (isToday ? colors.accentSoft : Colors.transparent),
            borderRadius: BorderRadius.circular(AppRadii.md),
            border: isToday && !isSelected
                ? Border.all(color: colors.accent, width: 1.2)
                : null,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                weekdayShort,
                style: textTheme.labelSmall?.copyWith(
                  fontSize: 10,
                  color: isSelected ? Colors.white70 : colors.textSecondary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${dt.day}',
                style: textTheme.labelLarge?.copyWith(
                  fontSize: isCompact ? 12 : 13,
                  color: isSelected
                      ? Colors.white
                      : (isToday ? colors.accent : colors.textPrimary),
                ),
              ),
              const SizedBox(height: 2),
              Container(
                width: 4,
                height: 4,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: hasTasks
                      ? (isSelected ? Colors.white : colors.accent)
                      : Colors.transparent,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AllDayTasksStrip extends StatelessWidget {
  const _AllDayTasksStrip({
    required this.tasks,
    required this.onTapTask,
  });

  final List<TaskItem> tasks;
  final ValueChanged<TaskItem> onTapTask;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.pageHorizontal,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(
          top: BorderSide(color: colors.divider),
          bottom: BorderSide(color: colors.divider),
        ),
      ),
      child: Row(
        children: [
          Text(
            'All day',
            style: textTheme.labelSmall?.copyWith(
              color: colors.textSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final task in tasks) ...[
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        task.title,
                        style: textTheme.labelMedium?.copyWith(
                          decoration: task.isCompleted
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                      ),
                      onPressed: () => onTapTask(task),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
