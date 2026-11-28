import 'package:flutter/foundation.dart';

import '../../tasks/domain/task_models.dart';

enum WeekStartDay {
  monday('Monday', DateTime.monday),
  sunday('Sunday', DateTime.sunday);

  const WeekStartDay(this.label, this.isoWeekday);
  final String label;
  final int isoWeekday;

  static WeekStartDay fromStorage(String? raw) {
    return WeekStartDay.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => WeekStartDay.monday,
    );
  }

  List<int> get orderedIsoWeekdays => switch (this) {
        WeekStartDay.monday => const <int>[1, 2, 3, 4, 5, 6, 7],
        WeekStartDay.sunday => const <int>[7, 1, 2, 3, 4, 5, 6],
      };

  String shortWeekdayLabel(int isoWeekday) => switch (isoWeekday) {
        DateTime.monday => 'Mon',
        DateTime.tuesday => 'Tue',
        DateTime.wednesday => 'Wed',
        DateTime.thursday => 'Thu',
        DateTime.friday => 'Fri',
        DateTime.saturday => 'Sat',
        DateTime.sunday => 'Sun',
        _ => '',
      };
}

enum TimelineViewMode {
  daily('Daily'),
  weekly('Weekly');

  const TimelineViewMode(this.label);
  final String label;
}

@immutable
class CalendarMonthYear {
  const CalendarMonthYear(this.year, this.month);

  final int year;
  final int month;

  CalendarMonthYear shiftMonths(int delta) {
    final zeroBased = year * 12 + (month - 1) + delta;
    final targetYear = zeroBased ~/ 12;
    final targetMonth = (zeroBased % 12) + 1;
    return CalendarMonthYear(targetYear, targetMonth);
  }

  @override
  bool operator ==(Object other) {
    return other is CalendarMonthYear &&
        other.year == year &&
        other.month == month;
  }

  @override
  int get hashCode => Object.hash(year, month);
}

@immutable
class CalendarDaySummary {
  const CalendarDaySummary({
    required this.dateKey,
    required this.dayNumber,
    required this.isCurrentMonth,
    required this.isToday,
    required this.openCount,
    required this.completedCount,
    required this.overdueCount,
  });

  final String dateKey;
  final int dayNumber;
  final bool isCurrentMonth;
  final bool isToday;
  final int openCount;
  final int completedCount;
  final int overdueCount;

  bool get hasAnyTasks => openCount > 0 || completedCount > 0;
}

@immutable
class TimelineBlock {
  const TimelineBlock({
    required this.item,
    required this.startMinutes,
    required this.durationMinutes,
    required this.visualEndMinutes,
    required this.hasExplicitDuration,
    required this.columnIndex,
    required this.columnCount,
  });

  final TaskItem item;
  final int startMinutes;
  final int durationMinutes;
  final int visualEndMinutes;
  final bool hasExplicitDuration;
  final int columnIndex;
  final int columnCount;

  int get actualEndMinutes => startMinutes + durationMinutes;
  double get leftFraction => columnIndex / columnCount;
  double get widthFraction => 1.0 / columnCount;
}

@immutable
class DayTimelineSchedule {
  const DayTimelineSchedule({
    required this.dateKey,
    required this.allDayTasks,
    required this.timedBlocks,
  });

  final String dateKey;
  final List<TaskItem> allDayTasks;
  final List<TimelineBlock> timedBlocks;
}
