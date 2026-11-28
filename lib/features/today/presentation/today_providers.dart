import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/constants/app_constants.dart';
import '../../../core/database/app_database.dart';
import '../../../core/database/database_providers.dart';
import '../../../core/utils/clock_provider.dart';
import '../../../core/utils/date_time_utils.dart';
import '../../focus/data/focus_stats_repository.dart';
import '../../tasks/domain/task_models.dart';
import '../../tasks/presentation/tasks_providers.dart';
import '../data/goal_repository.dart';

@immutable
class TodayDashboardState {
  const TodayDashboardState({
    required this.now,
    required this.todayKey,
    required this.tomorrowKey,
    required this.todayTasks,
    required this.tomorrowTasks,
    required this.pendingTasks,
    required this.urgentHighPriorityTasks,
    required this.totalHighPriorityOpenCount,
    required this.completedTodayCount,
    required this.todayTaskDenominator,
    required this.inProgressCount,
    required this.todayFocusSeconds,
    required this.dailyGoal,
    required this.todayReminders,
  });

  final DateTime now;
  final String todayKey;
  final String tomorrowKey;
  final List<TaskItem> todayTasks;
  final List<TaskItem> tomorrowTasks;
  final List<TaskItem> pendingTasks;
  final List<TaskItem> urgentHighPriorityTasks;
  final int totalHighPriorityOpenCount;
  final int completedTodayCount;
  final int todayTaskDenominator;
  final int inProgressCount;
  final int todayFocusSeconds;
  final DailyGoalSummary dailyGoal;
  final List<ReminderRow> todayReminders;

  int get alertCount => pendingTasks.length + todayReminders.length;

  int get remainingFocusSeconds {
    final goalSeconds = dailyGoal.focusGoalMinutes * 60;
    final diff = goalSeconds - todayFocusSeconds;
    return diff > 0 ? diff : 0;
  }

  double get focusGoalProgress {
    final goalSeconds = dailyGoal.focusGoalMinutes * 60;
    if (goalSeconds <= 0) return 0;
    return (todayFocusSeconds / goalSeconds).clamp(0.0, 1.0);
  }
}

final todayGoalProvider = StreamProvider<DailyGoalSummary>((ref) {
  final now = ref.watch(nowProvider)();
  final todayKey = DateTimeUtils.toLocalDateKey(now);
  return ref.watch(goalRepositoryProvider).watchGoalForDate(todayKey);
});

final todayFocusSecondsProvider = StreamProvider<int>((ref) {
  final now = ref.watch(nowProvider)();
  final todayKey = DateTimeUtils.toLocalDateKey(now);
  return ref
      .watch(focusStatsRepositoryProvider)
      .watchFocusedSecondsForDate(todayKey);
});

final todayRemindersProvider = StreamProvider<List<ReminderRow>>((ref) {
  final now = ref.watch(nowProvider)();
  final todayKey = DateTimeUtils.toLocalDateKey(now);
  return ref
      .watch(appDatabaseProvider)
      .taskDao
      .watchScheduledRemindersForDate(todayKey);
});

final todayDashboardProvider = Provider<AsyncValue<TodayDashboardState>>((ref) {
  final tasksAsync = ref.watch(allTasksProvider);
  final goalAsync = ref.watch(todayGoalProvider);
  final focusAsync = ref.watch(todayFocusSecondsProvider);
  final remindersAsync = ref.watch(todayRemindersProvider);
  final now = ref.watch(nowProvider)();

  if (tasksAsync.hasError) {
    return AsyncValue.error(tasksAsync.error!, tasksAsync.stackTrace!);
  }
  if (!tasksAsync.hasValue) {
    return const AsyncValue.loading();
  }

  final items = tasksAsync.requireValue;
  final todayKey = DateTimeUtils.toLocalDateKey(now);
  final tomorrowKey = DateTimeUtils.addCalendarDays(todayKey, 1);
  final todayBounds = DateTimeUtils.localDayBoundsUtcMs(todayKey);

  final todayList = <TaskItem>[];
  final tomorrowList = <TaskItem>[];
  final pendingList = <TaskItem>[];
  final highPriorityOpen = <TaskItem>[];
  var completedTodayCount = 0;
  var openTodayCount = 0;
  var inProgressCount = 0;

  for (final item in items) {
    if (item.isSkipped) continue;
    if (!item.isRecurring && item.oneOffStatus == TaskStatus.archived) {
      continue;
    }

    if (item.isCompleted &&
        item.completedAtMs != null &&
        item.completedAtMs! >= todayBounds.startUtcMs &&
        item.completedAtMs! < todayBounds.endUtcMs) {
      completedTodayCount++;
    }

    if (item.isInProgress) {
      inProgressCount++;
    }

    if (item.isOpen && item.priority == TaskPriority.high) {
      highPriorityOpen.add(item);
    }

    final bucket = item.bucketOn(todayKey);
    if (item.dueDate == todayKey && (item.isOpen || item.isCompleted)) {
      todayList.add(item);
      if (item.isOpen) openTodayCount++;
    } else if (bucket == TaskBucket.tomorrow) {
      tomorrowList.add(item);
    } else if (bucket == TaskBucket.pending) {
      pendingList.add(item);
    }
  }

  // Sort today's tasks: open first (time -> priority), then completed today.
  todayList.sort((a, b) {
    if (a.isCompleted != b.isCompleted) {
      return a.isCompleted ? 1 : -1;
    }
    return compareTasksForDisplay(a, b, TaskOrgSection.today);
  });

  tomorrowList.sort((a, b) => compareTasksForDisplay(a, b, TaskOrgSection.tomorrow));

  // Pending overdue: most recent or highest priority first.
  pendingList.sort((a, b) {
    final priCmp = a.priority.index.compareTo(b.priority.index);
    if (priCmp != 0) return priCmp;
    return (a.dueDate ?? '').compareTo(b.dueDate ?? '');
  });

  // Urgent high-priority: overdue first, then today, tomorrow, earliest due date.
  highPriorityOpen.sort((a, b) {
    final aOverdue = a.isOverdueOn(todayKey);
    final bOverdue = b.isOverdueOn(todayKey);
    if (aOverdue != bOverdue) return aOverdue ? -1 : 1;
    final dateA = a.dueDate ?? '9999-12-31';
    final dateB = b.dueDate ?? '9999-12-31';
    final dateCmp = dateA.compareTo(dateB);
    if (dateCmp != 0) return dateCmp;
    return (a.dueTimeMinutes ?? 9999).compareTo(b.dueTimeMinutes ?? 9999);
  });

  final dailyGoal = goalAsync.value ??
      const DailyGoalSummary(
        focusGoalMinutes: DailyGoalSummary.defaultFocusGoalMinutes,
        isCustomForToday: false,
      );

  return AsyncValue.data(
    TodayDashboardState(
      now: now,
      todayKey: todayKey,
      tomorrowKey: tomorrowKey,
      todayTasks: todayList,
      tomorrowTasks: tomorrowList,
      pendingTasks: pendingList,
      urgentHighPriorityTasks: highPriorityOpen.take(4).toList(),
      totalHighPriorityOpenCount: highPriorityOpen.length,
      completedTodayCount: completedTodayCount,
      todayTaskDenominator: openTodayCount + completedTodayCount,
      inProgressCount: inProgressCount,
      todayFocusSeconds: focusAsync.value ?? 0,
      dailyGoal: dailyGoal,
      todayReminders: remindersAsync.value ?? const <ReminderRow>[],
    ),
  );
});
