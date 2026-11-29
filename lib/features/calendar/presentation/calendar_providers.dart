import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/clock_provider.dart';
import '../../../core/utils/date_time_utils.dart';
import '../../tasks/domain/task_models.dart';
import '../../tasks/presentation/tasks_providers.dart';
import '../data/calendar_preferences_repository.dart';
import '../data/calendar_repository.dart';
import '../domain/calendar_models.dart';
import '../domain/timeline_layout_engine.dart';

final weekStartDayProvider = StreamProvider<WeekStartDay>((ref) {
  return ref.watch(calendarPreferencesRepositoryProvider).watchWeekStartDay();
});

class SelectedCalendarDateController extends Notifier<String> {
  @override
  String build() {
    final now = ref.read(nowProvider)();
    return DateTimeUtils.toLocalDateKey(now);
  }

  void selectDate(String dateKey) {
    DateTimeUtils.parseLocalDateKey(dateKey);
    state = dateKey;
    final parsed = DateTimeUtils.parseLocalDateKey(dateKey);
    ref
        .read(displayedMonthProvider.notifier)
        .setMonthYear(CalendarMonthYear(parsed.year, parsed.month));
  }

  void selectDateWithoutChangingMonth(String dateKey) {
    DateTimeUtils.parseLocalDateKey(dateKey);
    state = dateKey;
  }

  void shiftDays(int days) {
    selectDate(DateTimeUtils.addCalendarDays(state, days));
  }

  void goToToday() {
    final todayKey = DateTimeUtils.toLocalDateKey(ref.read(nowProvider)());
    selectDate(todayKey);
  }
}

final selectedCalendarDateProvider =
    NotifierProvider<SelectedCalendarDateController, String>(
  SelectedCalendarDateController.new,
);

class DisplayedMonthController extends Notifier<CalendarMonthYear> {
  @override
  CalendarMonthYear build() {
    final now = ref.read(nowProvider)();
    return CalendarMonthYear(now.year, now.month);
  }

  void previousMonth() => state = state.shiftMonths(-1);

  void nextMonth() => state = state.shiftMonths(1);

  void setMonthYear(CalendarMonthYear monthYear) {
    if (state != monthYear) {
      state = monthYear;
    }
  }

  void goToToday() {
    final now = ref.read(nowProvider)();
    state = CalendarMonthYear(now.year, now.month);
  }
}

final displayedMonthProvider =
    NotifierProvider<DisplayedMonthController, CalendarMonthYear>(
  DisplayedMonthController.new,
);

class TimelineViewModeController extends Notifier<TimelineViewMode> {
  @override
  TimelineViewMode build() => TimelineViewMode.daily;

  void setMode(TimelineViewMode mode) => state = mode;
}

final timelineViewModeProvider =
    NotifierProvider<TimelineViewModeController, TimelineViewMode>(
  TimelineViewModeController.new,
);

/// Watches all materialized task items and lazily triggers expansion for
/// any viewed month or week outside the initial 90-day rolling horizon.
final calendarVisibleRangeExpansionProvider = FutureProvider<void>((ref) async {
  final displayedMonth = ref.watch(displayedMonthProvider);
  final selectedDate = ref.watch(selectedCalendarDateProvider);
  final weekStart = ref.watch(weekStartDayProvider).value ?? WeekStartDay.monday;

  final monthBounds = TimelineLayoutEngine.monthGridDateBounds(
    monthYear: displayedMonth,
    weekStart: weekStart,
  );
  final weekDates = TimelineLayoutEngine.buildWeekDateKeys(
    anchorDateKey: selectedDate,
    weekStart: weekStart,
  );

  final rangeStart = DateTimeUtils.minDateKey(
    monthBounds.startDateKey,
    weekDates.first,
  );
  final rangeEnd = DateTimeUtils.maxDateKey(
    monthBounds.endDateKey,
    weekDates.last,
  );

  await ref.read(calendarRepositoryProvider).ensureRangeExpanded(
        startDateKey: rangeStart,
        endDateKey: rangeEnd,
      );
});

/// Streams all task items with recurring tasks projected dynamically in memory
/// for the currently viewed month and week without persisting rows to SQLite.
final calendarTasksProvider = StreamProvider<List<TaskItem>>((ref) {
  ref.watch(currentDateKeyProvider);
  final displayedMonth = ref.watch(displayedMonthProvider);
  final selectedDate = ref.watch(selectedCalendarDateProvider);
  final weekStart = ref.watch(weekStartDayProvider).value ?? WeekStartDay.monday;

  final monthBounds = TimelineLayoutEngine.monthGridDateBounds(
    monthYear: displayedMonth,
    weekStart: weekStart,
  );
  final weekDates = TimelineLayoutEngine.buildWeekDateKeys(
    anchorDateKey: selectedDate,
    weekStart: weekStart,
  );

  final rangeStart = DateTimeUtils.minDateKey(
    monthBounds.startDateKey,
    weekDates.first,
  );
  final rangeEnd = DateTimeUtils.maxDateKey(
    monthBounds.endDateKey,
    weekDates.last,
  );

  return ref.watch(calendarRepositoryProvider).watchCalendarItemsForRange(
        rangeStartDate: rangeStart,
        rangeEndDate: rangeEnd,
      );
});

final monthGridProvider = Provider<AsyncValue<List<CalendarDaySummary>>>((ref) {
  final tasksAsync = ref.watch(calendarTasksProvider);
  final displayedMonth = ref.watch(displayedMonthProvider);
  final weekStart = ref.watch(weekStartDayProvider).value ?? WeekStartDay.monday;
  final todayKey = ref.watch(todayDateKeyProvider);

  return tasksAsync.whenData(
    (items) => TimelineLayoutEngine.buildMonthGrid(
      monthYear: displayedMonth,
      weekStart: weekStart,
      items: items,
      todayKey: todayKey,
    ),
  );
});

final selectedCalendarDayTasksProvider =
    Provider<AsyncValue<List<TaskItem>>>((ref) {
  final tasksAsync = ref.watch(calendarTasksProvider);
  final selectedDate = ref.watch(selectedCalendarDateProvider);

  return tasksAsync.whenData((items) {
    final dayTasks = items.where((item) {
      if (item.dueDate != selectedDate) return false;
      if (item.isSkipped) return false;
      if (!item.isRecurring && item.oneOffStatus == TaskStatus.archived) {
        return false;
      }
      return true;
    }).toList();

    dayTasks.sort((a, b) {
      if (a.isCompleted != b.isCompleted) {
        return a.isCompleted ? 1 : -1;
      }
      return compareTasksForDisplay(a, b, TaskOrgSection.allOpen);
    });
    return dayTasks;
  });
});

final selectedDayTimelineProvider =
    Provider<AsyncValue<DayTimelineSchedule>>((ref) {
  final tasksAsync = ref.watch(calendarTasksProvider);
  final selectedDate = ref.watch(selectedCalendarDateProvider);

  return tasksAsync.whenData((items) {
    final dayItems = items.where((item) => item.dueDate == selectedDate).toList();
    return TimelineLayoutEngine.buildDayTimelineSchedule(
      dateKey: selectedDate,
      dayItems: dayItems,
    );
  });
});

final selectedWeekDateKeysProvider = Provider<List<String>>((ref) {
  final selectedDate = ref.watch(selectedCalendarDateProvider);
  final weekStart = ref.watch(weekStartDayProvider).value ?? WeekStartDay.monday;
  return TimelineLayoutEngine.buildWeekDateKeys(
    anchorDateKey: selectedDate,
    weekStart: weekStart,
  );
});

final selectedWeekTimelineProvider =
    Provider<AsyncValue<Map<String, DayTimelineSchedule>>>((ref) {
  final tasksAsync = ref.watch(calendarTasksProvider);
  final weekDates = ref.watch(selectedWeekDateKeysProvider);

  return tasksAsync.whenData((items) {
    final byDate = <String, List<TaskItem>>{};
    final weekSet = weekDates.toSet();
    for (final item in items) {
      if (item.dueDate != null && weekSet.contains(item.dueDate)) {
        byDate.putIfAbsent(item.dueDate!, () => <TaskItem>[]).add(item);
      }
    }

    return <String, DayTimelineSchedule>{
      for (final dateKey in weekDates)
        dateKey: TimelineLayoutEngine.buildDayTimelineSchedule(
          dateKey: dateKey,
          dayItems: byDate[dateKey] ?? const <TaskItem>[],
        ),
    };
  });
});
