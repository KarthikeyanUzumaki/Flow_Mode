import 'dart:math' as math;

import '../../../core/utils/date_time_utils.dart';
import '../../tasks/domain/task_models.dart';
import 'calendar_models.dart';

/// Pure calendar grid builder and 24-hour vertical timeline sweep-line layout.
abstract final class TimelineLayoutEngine {
  static const int minutesPerDay = 24 * 60;
  static const int defaultUntimedBlockDurationMinutes = 45;
  static const int minVisualSpanMinutes = 35;

  /// Returns leading/trailing padded calendar cells (always full 7-day weeks)
  /// for `(monthYear.year, monthYear.month)`.
  static List<CalendarDaySummary> buildMonthGrid({
    required CalendarMonthYear monthYear,
    required WeekStartDay weekStart,
    required List<TaskItem> items,
    required String todayKey,
  }) {
    final firstOfMonthKey = DateTimeUtils.formatDateParts(
      monthYear.year,
      monthYear.month,
      1,
    );
    final daysInMonth =
        DateTimeUtils.daysInMonth(monthYear.year, monthYear.month);

    final order = weekStart.orderedIsoWeekdays;
    final firstIsoWeekday = DateTimeUtils.isoWeekday(firstOfMonthKey);
    final leadingDays = order.indexOf(firstIsoWeekday);

    final totalLeadingPlusMonth = leadingDays + daysInMonth;
    final totalCells = ((totalLeadingPlusMonth + 6) ~/ 7) * 7;

    final byDate = <String, List<TaskItem>>{};
    for (final item in items) {
      if (item.dueDate == null) continue;
      if (item.isSkipped) continue;
      if (!item.isRecurring && item.oneOffStatus == TaskStatus.archived) {
        continue;
      }
      byDate.putIfAbsent(item.dueDate!, () => <TaskItem>[]).add(item);
    }

    final startKey = DateTimeUtils.addCalendarDays(
      firstOfMonthKey,
      -leadingDays,
    );

    final cells = <CalendarDaySummary>[];
    for (var i = 0; i < totalCells; i++) {
      final dateKey = DateTimeUtils.addCalendarDays(startKey, i);
      final parsed = DateTimeUtils.parseLocalDateKey(dateKey);
      final dayItems = byDate[dateKey] ?? const <TaskItem>[];

      var openCount = 0;
      var completedCount = 0;
      var overdueCount = 0;
      for (final item in dayItems) {
        if (item.isCompleted) {
          completedCount++;
        } else if (item.isOpen) {
          openCount++;
          if (item.isOverdueOn(todayKey)) {
            overdueCount++;
          }
        }
      }

      cells.add(
        CalendarDaySummary(
          dateKey: dateKey,
          dayNumber: parsed.day,
          isCurrentMonth:
              parsed.year == monthYear.year && parsed.month == monthYear.month,
          isToday: dateKey == todayKey,
          openCount: openCount,
          completedCount: completedCount,
          overdueCount: overdueCount,
        ),
      );
    }

    return cells;
  }

  /// Returns `[startDateKey, ..., endDateKey]` covering the full displayed
  /// calendar grid so lazy occurrence materialization covers visible leading/trailing days too.
  static ({String startDateKey, String endDateKey}) monthGridDateBounds({
    required CalendarMonthYear monthYear,
    required WeekStartDay weekStart,
  }) {
    final firstOfMonthKey = DateTimeUtils.formatDateParts(
      monthYear.year,
      monthYear.month,
      1,
    );
    final daysInMonth =
        DateTimeUtils.daysInMonth(monthYear.year, monthYear.month);
    final leadingDays =
        weekStart.orderedIsoWeekdays.indexOf(DateTimeUtils.isoWeekday(firstOfMonthKey));
    final totalCells = ((leadingDays + daysInMonth + 6) ~/ 7) * 7;
    final startKey = DateTimeUtils.addCalendarDays(
      firstOfMonthKey,
      -leadingDays,
    );
    final endKey = DateTimeUtils.addCalendarDays(startKey, totalCells - 1);
    return (startDateKey: startKey, endDateKey: endKey);
  }

  /// Returns the 7 ordered date keys for the week containing [anchorDateKey].
  static List<String> buildWeekDateKeys({
    required String anchorDateKey,
    required WeekStartDay weekStart,
  }) {
    final anchorWeekday = DateTimeUtils.isoWeekday(anchorDateKey);
    final offsetFromStart = weekStart.orderedIsoWeekdays.indexOf(anchorWeekday);
    final weekStartKey = DateTimeUtils.addCalendarDays(
      anchorDateKey,
      -offsetFromStart,
    );
    return List<String>.generate(
      7,
      (i) => DateTimeUtils.addCalendarDays(weekStartKey, i),
    );
  }

  /// Separates [dayItems] into all-day items and side-by-side non-overlapping
  /// 24-hour positioned blocks using a connected-cluster sweep-line algorithm.
  static DayTimelineSchedule buildDayTimelineSchedule({
    required String dateKey,
    required List<TaskItem> dayItems,
  }) {
    final allDay = <TaskItem>[];
    final timed = <TaskItem>[];

    for (final item in dayItems) {
      if (item.isSkipped) continue;
      if (!item.isRecurring && item.oneOffStatus == TaskStatus.archived) {
        continue;
      }
      if (item.dueTimeMinutes == null) {
        allDay.add(item);
      } else {
        timed.add(item);
      }
    }

    allDay.sort((a, b) {
      if (a.isCompleted != b.isCompleted) {
        return a.isCompleted ? 1 : -1;
      }
      final pri = a.priority.index.compareTo(b.priority.index);
      if (pri != 0) return pri;
      return a.createdAtMs.compareTo(b.createdAtMs);
    });

    final positioned = computeOverlappingBlocks(timed);
    return DayTimelineSchedule(
      dateKey: dateKey,
      allDayTasks: allDay,
      timedBlocks: positioned,
    );
  }

  /// Assigns `(columnIndex, columnCount)` to overlapping timed tasks so no
  /// concurrent or overlapping task ever obscures another.
  static List<TimelineBlock> computeOverlappingBlocks(List<TaskItem> items) {
    final raw = items.where((t) => t.dueTimeMinutes != null).toList();
    if (raw.isEmpty) return const <TimelineBlock>[];

    raw.sort((a, b) {
      final startCmp = a.dueTimeMinutes!.compareTo(b.dueTimeMinutes!);
      if (startCmp != 0) return startCmp;
      final durA = a.estimatedMinutes ?? defaultUntimedBlockDurationMinutes;
      final durB = b.estimatedMinutes ?? defaultUntimedBlockDurationMinutes;
      final durCmp = durB.compareTo(durA);
      if (durCmp != 0) return durCmp;
      return a.itemKey.compareTo(b.itemKey);
    });

    final result = <TimelineBlock>[];
    var cluster = <_PendingPlacement>[];
    var clusterMaxEnd = -1;

    void flushCluster() {
      if (cluster.isEmpty) return;
      final columnEnds = <int>[];
      for (final placement in cluster) {
        var assignedCol = -1;
        for (var col = 0; col < columnEnds.length; col++) {
          if (columnEnds[col] <= placement.startMinutes) {
            assignedCol = col;
            columnEnds[col] = placement.visualEndMinutes;
            break;
          }
        }
        if (assignedCol == -1) {
          assignedCol = columnEnds.length;
          columnEnds.add(placement.visualEndMinutes);
        }
        placement.columnIndex = assignedCol;
      }

      final colCount = columnEnds.length;
      for (final placement in cluster) {
        result.add(
          TimelineBlock(
            item: placement.item,
            startMinutes: placement.startMinutes,
            durationMinutes: placement.durationMinutes,
            visualEndMinutes: placement.visualEndMinutes,
            hasExplicitDuration: placement.hasExplicitDuration,
            columnIndex: placement.columnIndex,
            columnCount: colCount,
          ),
        );
      }
      cluster = <_PendingPlacement>[];
      clusterMaxEnd = -1;
    }

    for (final item in raw) {
      final start = item.dueTimeMinutes!.clamp(0, minutesPerDay - 1);
      final hasExplicit = item.estimatedMinutes != null;
      final duration = item.estimatedMinutes ?? defaultUntimedBlockDurationMinutes;
      final visualEnd = math.min<int>(
        minutesPerDay,
        start + math.max<int>(minVisualSpanMinutes, duration),
      );

      if (cluster.isNotEmpty && start >= clusterMaxEnd) {
        flushCluster();
      }
      cluster.add(
        _PendingPlacement(
          item: item,
          startMinutes: start,
          durationMinutes: duration,
          visualEndMinutes: visualEnd,
          hasExplicitDuration: hasExplicit,
        ),
      );
      if (visualEnd > clusterMaxEnd) {
        clusterMaxEnd = visualEnd;
      }
    }
    flushCluster();

    return result;
  }
}

class _PendingPlacement {
  _PendingPlacement({
    required this.item,
    required this.startMinutes,
    required this.durationMinutes,
    required this.visualEndMinutes,
    required this.hasExplicitDuration,
  });

  final TaskItem item;
  final int startMinutes;
  final int durationMinutes;
  final int visualEndMinutes;
  final bool hasExplicitDuration;
  int columnIndex = 0;
}
