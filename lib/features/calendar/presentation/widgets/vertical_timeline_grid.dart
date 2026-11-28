import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../../app/constants/app_constants.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../core/utils/date_time_utils.dart';
import '../../../../core/utils/format_utils.dart';
import '../../../tasks/domain/task_models.dart';
import '../../domain/calendar_models.dart';
import '../../domain/timeline_layout_engine.dart';

typedef EmptySlotTapCallback = void Function(String dateKey, int timeMinutes);

/// Renders the shared 24-hour left time axis alongside either a single Daily
/// day canvas or a horizontally scrollable 7-column Weekly canvas.
class VerticalTimelineGrid extends StatefulWidget {
  const VerticalTimelineGrid({
    super.key,
    required this.verticalController,
    required this.dateKeys,
    required this.schedulesByDate,
    required this.selectedDateKey,
    required this.todayKey,
    required this.nowMinutesOfDay,
    required this.isWeekly,
    required this.onTapTask,
    required this.onToggleComplete,
    required this.onTapEmptySlot,
    this.onSelectDayColumn,
    this.hourHeight = 64.0,
  });

  final ScrollController verticalController;
  final List<String> dateKeys;
  final Map<String, DayTimelineSchedule> schedulesByDate;
  final String selectedDateKey;
  final String todayKey;
  final int nowMinutesOfDay;
  final bool isWeekly;
  final ValueChanged<TaskItem> onTapTask;
  final ValueChanged<TaskItem> onToggleComplete;
  final EmptySlotTapCallback onTapEmptySlot;
  final ValueChanged<String>? onSelectDayColumn;
  final double hourHeight;

  @override
  State<VerticalTimelineGrid> createState() => _VerticalTimelineGridState();
}

class _VerticalTimelineGridState extends State<VerticalTimelineGrid> {
  late final ScrollController _headerHController;
  late final ScrollController _bodyHController;
  bool _syncingHorizontal = false;

  double get totalHeight => 24 * widget.hourHeight;

  @override
  void initState() {
    super.initState();
    _headerHController = ScrollController();
    _bodyHController = ScrollController();
    _bodyHController.addListener(_syncHeaderFromBody);
    _headerHController.addListener(_syncBodyFromHeader);
  }

  void _syncHeaderFromBody() {
    if (_syncingHorizontal ||
        !_bodyHController.hasClients ||
        !_headerHController.hasClients) {
      return;
    }
    _syncingHorizontal = true;
    final target = _bodyHController.offset.clamp(
      0.0,
      _headerHController.position.maxScrollExtent,
    );
    _headerHController.jumpTo(target);
    _syncingHorizontal = false;
  }

  void _syncBodyFromHeader() {
    if (_syncingHorizontal ||
        !_headerHController.hasClients ||
        !_bodyHController.hasClients) {
      return;
    }
    _syncingHorizontal = true;
    final target = _headerHController.offset.clamp(
      0.0,
      _bodyHController.position.maxScrollExtent,
    );
    _bodyHController.jumpTo(target);
    _syncingHorizontal = false;
  }

  @override
  void dispose() {
    _bodyHController.removeListener(_syncHeaderFromBody);
    _headerHController.removeListener(_syncBodyFromHeader);
    _headerHController.dispose();
    _bodyHController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final gutterWidth = widget.isWeekly
        ? (screenWidth < 360 ? 48.0 : 54.0)
        : (screenWidth < 360 ? 52.0 : 60.0);

    return LayoutBuilder(
      builder: (context, constraints) {
        final trackAvailableWidth =
            math.max(120.0, constraints.maxWidth - gutterWidth);
        final columnWidth = widget.isWeekly
            ? math.max(128.0, trackAvailableWidth / 7)
            : trackAvailableWidth;

        return Column(
          children: [
            if (widget.isWeekly)
              _StickyWeeklyColumnsHeader(
                gutterWidth: gutterWidth,
                columnWidth: columnWidth,
                dateKeys: widget.dateKeys,
                schedulesByDate: widget.schedulesByDate,
                selectedDateKey: widget.selectedDateKey,
                todayKey: widget.todayKey,
                horizontalController: _headerHController,
                onSelectDayColumn: widget.onSelectDayColumn,
                onTapTask: widget.onTapTask,
              ),
            Expanded(
              child: SingleChildScrollView(
                controller: widget.verticalController,
                padding: const EdgeInsets.only(bottom: 92),
                child: SizedBox(
                  height: totalHeight + 16,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _TimeGutterAxis(
                        width: gutterWidth,
                        hourHeight: widget.hourHeight,
                        showNowBadge: widget.dateKeys.contains(widget.todayKey),
                        nowMinutesOfDay: widget.nowMinutesOfDay,
                      ),
                      Expanded(
                        child: widget.isWeekly
                            ? SingleChildScrollView(
                                controller: _bodyHController,
                                scrollDirection: Axis.horizontal,
                                child: SizedBox(
                                  width: columnWidth * widget.dateKeys.length,
                                  height: totalHeight + 16,
                                  child: Row(
                                    children: [
                                      for (var i = 0;
                                          i < widget.dateKeys.length;
                                          i++)
                                        Container(
                                          width: columnWidth,
                                          decoration: BoxDecoration(
                                            border: Border(
                                              right: BorderSide(
                                                color: colors.divider,
                                                width: 0.8,
                                              ),
                                            ),
                                          ),
                                          child: _DayTimelineColumnTrack(
                                            dateKey: widget.dateKeys[i],
                                            columnWidth: columnWidth,
                                            hourHeight: widget.hourHeight,
                                            isToday: widget.dateKeys[i] ==
                                                widget.todayKey,
                                            isSelected: widget.dateKeys[i] ==
                                                widget.selectedDateKey,
                                            nowMinutesOfDay:
                                                widget.nowMinutesOfDay,
                                            schedule: widget.schedulesByDate[
                                                    widget.dateKeys[i]] ??
                                                DayTimelineSchedule(
                                                  dateKey: widget.dateKeys[i],
                                                  allDayTasks:
                                                      const <TaskItem>[],
                                                  timedBlocks:
                                                      const <TimelineBlock>[],
                                                ),
                                            compactMode: true,
                                            onTapTask: widget.onTapTask,
                                            onToggleComplete:
                                                widget.onToggleComplete,
                                            onTapEmptySlot:
                                                widget.onTapEmptySlot,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              )
                            : _DayTimelineColumnTrack(
                                dateKey: widget.dateKeys.first,
                                columnWidth: columnWidth,
                                hourHeight: widget.hourHeight,
                                isToday: widget.dateKeys.first == widget.todayKey,
                                isSelected: true,
                                nowMinutesOfDay: widget.nowMinutesOfDay,
                                schedule: widget.schedulesByDate[
                                        widget.dateKeys.first] ??
                                    DayTimelineSchedule(
                                      dateKey: widget.dateKeys.first,
                                      allDayTasks: const <TaskItem>[],
                                      timedBlocks: const <TimelineBlock>[],
                                    ),
                                compactMode: false,
                                onTapTask: widget.onTapTask,
                                onToggleComplete: widget.onToggleComplete,
                                onTapEmptySlot: widget.onTapEmptySlot,
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _StickyWeeklyColumnsHeader extends StatelessWidget {
  const _StickyWeeklyColumnsHeader({
    required this.gutterWidth,
    required this.columnWidth,
    required this.dateKeys,
    required this.schedulesByDate,
    required this.selectedDateKey,
    required this.todayKey,
    required this.horizontalController,
    required this.onSelectDayColumn,
    required this.onTapTask,
  });

  final double gutterWidth;
  final double columnWidth;
  final List<String> dateKeys;
  final Map<String, DayTimelineSchedule> schedulesByDate;
  final String selectedDateKey;
  final String todayKey;
  final ScrollController? horizontalController;
  final ValueChanged<String>? onSelectDayColumn;
  final ValueChanged<TaskItem> onTapTask;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(
          top: BorderSide(color: colors.divider),
          bottom: BorderSide(color: colors.divider),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: gutterWidth,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Center(
                child: Text(
                  'All\nday',
                  textAlign: TextAlign.center,
                  style: textTheme.labelSmall?.copyWith(fontSize: 10),
                ),
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              controller: horizontalController,
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: columnWidth * dateKeys.length,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final dateKey in dateKeys)
                      _WeeklyHeaderCell(
                        dateKey: dateKey,
                        width: columnWidth,
                        isSelected: dateKey == selectedDateKey,
                        isToday: dateKey == todayKey,
                        allDayTasks: schedulesByDate[dateKey]?.allDayTasks ??
                            const <TaskItem>[],
                        onSelect: () => onSelectDayColumn?.call(dateKey),
                        onTapTask: onTapTask,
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

class _WeeklyHeaderCell extends StatelessWidget {
  const _WeeklyHeaderCell({
    required this.dateKey,
    required this.width,
    required this.isSelected,
    required this.isToday,
    required this.allDayTasks,
    required this.onSelect,
    required this.onTapTask,
  });

  final String dateKey;
  final double width;
  final bool isSelected;
  final bool isToday;
  final List<TaskItem> allDayTasks;
  final VoidCallback onSelect;
  final ValueChanged<TaskItem> onTapTask;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final dt = DateTimeUtils.parseLocalDateKey(dateKey);

    return Container(
      width: width,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xs,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: isSelected
            ? colors.accentSoft
            : Colors.transparent,
        border: Border(
          left: BorderSide(color: colors.divider, width: 0.8),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: onSelect,
            borderRadius: BorderRadius.circular(AppRadii.sm),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      DateFormat('EEE d').format(dt),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelMedium?.copyWith(
                        fontWeight: isToday || isSelected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: isToday
                            ? colors.accent
                            : (isSelected
                                ? colors.textPrimary
                                : colors.textSecondary),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (allDayTasks.isNotEmpty) ...[
            const SizedBox(height: 2),
            InkWell(
              onTap: () => onTapTask(allDayTasks.first),
              borderRadius: BorderRadius.circular(AppRadii.sm),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 3,
                ),
                decoration: BoxDecoration(
                  color: colors.surfaceSubtle,
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  border: Border.all(color: colors.divider),
                ),
                child: Text(
                  allDayTasks.length == 1
                      ? allDayTasks.first.title
                      : '${allDayTasks.length} all-day',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelSmall?.copyWith(
                    fontSize: 10,
                    color: colors.textPrimary,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TimeGutterAxis extends StatelessWidget {
  const _TimeGutterAxis({
    required this.width,
    required this.hourHeight,
    required this.showNowBadge,
    required this.nowMinutesOfDay,
  });

  final double width;
  final double hourHeight;
  final bool showNowBadge;
  final int nowMinutesOfDay;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final nowTop = (nowMinutesOfDay / 60.0) * hourHeight;

    return SizedBox(
      width: width,
      height: 24 * hourHeight + 16,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (var hour = 0; hour < 24; hour++)
            Positioned(
              top: hour * hourHeight + 2,
              left: 0,
              right: 8,
              child: Text(
                _formatHourLabel(hour),
                textAlign: TextAlign.right,
                style: textTheme.labelSmall?.copyWith(
                  fontSize: 11,
                  color: colors.textSecondary,
                ),
              ),
            ),
          if (showNowBadge)
            Positioned(
              top: math.max(0, nowTop - 8),
              right: 6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                decoration: BoxDecoration(
                  color: colors.accent,
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                ),
                child: Text(
                  _formatCompactTime(nowMinutesOfDay),
                  style: textTheme.labelSmall?.copyWith(
                    fontSize: 9,
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DayTimelineColumnTrack extends StatelessWidget {
  const _DayTimelineColumnTrack({
    required this.dateKey,
    required this.columnWidth,
    required this.hourHeight,
    required this.isToday,
    required this.isSelected,
    required this.nowMinutesOfDay,
    required this.schedule,
    required this.compactMode,
    required this.onTapTask,
    required this.onToggleComplete,
    required this.onTapEmptySlot,
  });

  final String dateKey;
  final double columnWidth;
  final double hourHeight;
  final bool isToday;
  final bool isSelected;
  final int nowMinutesOfDay;
  final DayTimelineSchedule schedule;
  final bool compactMode;
  final ValueChanged<TaskItem> onTapTask;
  final ValueChanged<TaskItem> onToggleComplete;
  final EmptySlotTapCallback onTapEmptySlot;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final totalHeight = 24 * hourHeight + 16;
    final nowTop = (nowMinutesOfDay / 60.0) * hourHeight + 8;
    final trackPadHorizontal = compactMode ? 4.0 : 8.0;
    final usableTrackWidth = math.max(40.0, columnWidth - trackPadHorizontal * 2);

    return Container(
      height: totalHeight,
      color: isSelected && compactMode
          ? colors.accent.withValues(alpha: 0.04)
          : Colors.transparent,
      child: Stack(
        children: [
          for (var hour = 0; hour < 24; hour++)
            Positioned(
              top: hour * hourHeight + 8,
              left: 0,
              right: 0,
              height: hourHeight,
              child: Semantics(
                button: true,
                label:
                    'Add task at ${FormatUtils.formatMinutesOfDay(hour * 60)} on $dateKey',
                child: InkWell(
                  onTap: () => onTapEmptySlot(dateKey, hour * 60),
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(color: colors.divider, width: 0.9),
                      ),
                    ),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        height: 0.5,
                        color: colors.divider.withValues(alpha: 0.45),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          for (final block in schedule.timedBlocks)
            Positioned(
              top: (block.startMinutes / 60.0) * hourHeight + 9,
              left: trackPadHorizontal + block.leftFraction * usableTrackWidth + 1.5,
              width: math.max(
                28.0,
                block.widthFraction * usableTrackWidth - 3.0,
              ),
              height: math.max(
                36.0,
                ((math.max(
                              TimelineLayoutEngine.minVisualSpanMinutes,
                              block.durationMinutes,
                            ) /
                            60.0) *
                        hourHeight) -
                    3.0,
              ),
              child: _TimelineTaskBlockCard(
                block: block,
                compactMode: compactMode || block.columnCount > 1,
                onTap: () => onTapTask(block.item),
                onToggleComplete: () => onToggleComplete(block.item),
              ),
            ),
          if (isToday)
            Positioned(
              top: nowTop - 4,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: colors.accent,
                        shape: BoxShape.circle,
                      ),
                    ),
                    Expanded(
                      child: Container(
                        height: 1.8,
                        color: colors.accent,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _TimelineTaskBlockCard extends StatelessWidget {
  const _TimelineTaskBlockCard({
    required this.block,
    required this.compactMode,
    required this.onTap,
    required this.onToggleComplete,
  });

  final TimelineBlock block;
  final bool compactMode;
  final VoidCallback onTap;
  final VoidCallback onToggleComplete;

  Color _accentBarColor(BuildContext context, TaskItem item) {
    if (item.category != null) {
      return Color(item.category!.colour);
    }
    final colors = context.flowColors;
    return switch (item.priority) {
      TaskPriority.high => colors.danger,
      TaskPriority.medium => colors.warning,
      TaskPriority.low => colors.textSecondary,
    };
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final item = block.item;
    final stripeColor = _accentBarColor(context, item);

    final startLabel = FormatUtils.formatMinutesOfDay(block.startMinutes);
    final timeSummary = block.hasExplicitDuration
        ? '$startLabel \u00B7 ${block.durationMinutes}m'
        : startLabel;

    return Semantics(
      button: true,
      label: '${item.title}, $timeSummary',
      child: Material(
        color: item.isCompleted
            ? colors.surfaceSubtle
            : (item.isInProgress ? colors.accentSoft : colors.surface),
        borderRadius: BorderRadius.circular(AppRadii.md),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.md),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadii.md),
              border: Border.all(
                color: item.isInProgress ? colors.accent : colors.divider,
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: 3.5,
                  decoration: BoxDecoration(
                    color: stripeColor,
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(AppRadii.md),
                      bottomLeft: Radius.circular(AppRadii.md),
                    ),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: compactMode ? 6 : 10,
                      vertical: 4,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                item.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.labelLarge?.copyWith(
                                  fontSize: compactMode ? 11.5 : 13,
                                  decoration: item.isCompleted
                                      ? TextDecoration.lineThrough
                                      : null,
                                  color: item.isCompleted
                                      ? colors.textSecondary
                                      : colors.textPrimary,
                                ),
                              ),
                            ),
                            if (!compactMode)
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: onToggleComplete,
                                child: Padding(
                                  padding: const EdgeInsets.only(left: 4),
                                  child: Icon(
                                    item.isCompleted
                                        ? Icons.check_circle_rounded
                                        : Icons.radio_button_unchecked_rounded,
                                    size: 16,
                                    color: item.isCompleted
                                        ? colors.accent
                                        : colors.textSecondary,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        Flexible(
                          child: Text(
                            timeSummary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.labelSmall?.copyWith(
                              fontSize: compactMode ? 10 : 11,
                              color: colors.textSecondary,
                            ),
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

String _formatHourLabel(int hour) {
  if (hour == 0) return '12 AM';
  if (hour < 12) return '$hour AM';
  if (hour == 12) return '12 PM';
  return '${hour - 12} PM';
}

String _formatCompactTime(int minutesOfDay) {
  final h = minutesOfDay ~/ 60;
  final m = minutesOfDay % 60;
  return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
}
