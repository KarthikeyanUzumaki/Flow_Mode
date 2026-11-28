import 'package:flutter/foundation.dart';

import '../../../app/constants/app_constants.dart';
import '../../calendar/domain/calendar_models.dart';

@immutable
class ProgressOverviewSummary {
  const ProgressOverviewSummary({
    required this.todayCompletedTasks,
    required this.weekCompletedTasks,
    required this.monthCompletedTasks,
    required this.todayFocusSeconds,
    required this.weekFocusSeconds,
    required this.monthFocusSeconds,
    required this.yearFocusSeconds,
    required this.todayGoalFocusMinutes,
    this.todayGoalTaskCount,
  });

  final int todayCompletedTasks;
  final int weekCompletedTasks;
  final int monthCompletedTasks;
  final int todayFocusSeconds;
  final int weekFocusSeconds;
  final int monthFocusSeconds;
  final int yearFocusSeconds;
  final int todayGoalFocusMinutes;
  final int? todayGoalTaskCount;

  double get todayFocusGoalProgress {
    final targetSec = todayGoalFocusMinutes * 60;
    if (targetSec <= 0) return 0;
    return (todayFocusSeconds / targetSec).clamp(0.0, 1.0);
  }

  bool get todayFocusGoalMet =>
      todayGoalFocusMinutes > 0 &&
      todayFocusSeconds >= todayGoalFocusMinutes * 60;

  bool get todayTaskGoalMet =>
      todayGoalTaskCount != null && todayCompletedTasks >= todayGoalTaskCount!;
}

@immutable
class HeatmapDayCell {
  const HeatmapDayCell({
    required this.dateKey,
    required this.weekdayIso,
    required this.month,
    required this.day,
    required this.taskCount,
    required this.focusSeconds,
    required this.intensityLevel,
    required this.isToday,
  });

  final String dateKey;
  final int weekdayIso;
  final int month;
  final int day;
  final int taskCount;
  final int focusSeconds;
  final int intensityLevel;
  final bool isToday;

  int get focusMinutes => focusSeconds ~/ 60;
  bool get hasActivity => taskCount > 0 || focusSeconds > 0;
}

@immutable
class HeatmapGridData {
  const HeatmapGridData({
    required this.year,
    required this.weekStart,
    required this.mode,
    required this.isLeapYear,
    required this.totalDaysInYear,
    required this.weeks,
    required this.monthColumnIndices,
    required this.daysByDateKey,
    required this.activeDaysCount,
    required this.currentStreakDays,
    required this.longestStreakDays,
  });

  final int year;
  final WeekStartDay weekStart;
  final ContributionMode mode;
  final bool isLeapYear;
  final int totalDaysInYear;
  final List<List<HeatmapDayCell?>> weeks;
  final Map<int, int> monthColumnIndices;
  final Map<String, HeatmapDayCell> daysByDateKey;
  final int activeDaysCount;
  final int currentStreakDays;
  final int longestStreakDays;
}

@immutable
class TrendBarPoint {
  const TrendBarPoint({
    required this.label,
    required this.value,
    this.isHighlighted = false,
  });

  final String label;
  final int value;
  final bool isHighlighted;
}

@immutable
class CategoryBreakdownItem {
  const CategoryBreakdownItem({
    required this.key,
    required this.name,
    required this.colorArgb,
    required this.completedCount,
    required this.share,
  });

  final String key;
  final String name;
  final int colorArgb;
  final int completedCount;
  final double share;
}

@immutable
class RecurringHabitStat {
  const RecurringHabitStat({
    required this.taskId,
    required this.title,
    required this.completedCount,
    required this.evaluatedCount,
  });

  final String taskId;
  final String title;
  final int completedCount;
  final int evaluatedCount;

  double get consistencyRate =>
      evaluatedCount == 0 ? 0 : (completedCount / evaluatedCount).clamp(0.0, 1.0);
}

@immutable
class RecurringConsistencySummary {
  const RecurringConsistencySummary({
    required this.completedCount,
    required this.skippedCount,
    required this.missedCount,
    required this.totalEvaluated,
    required this.habits,
  });

  final int completedCount;
  final int skippedCount;
  final int missedCount;
  final int totalEvaluated;
  final List<RecurringHabitStat> habits;

  double get consistencyRate =>
      totalEvaluated == 0 ? 0 : (completedCount / totalEvaluated).clamp(0.0, 1.0);
}

@immutable
class TaskAnalyticsData {
  const TaskAnalyticsData({
    required this.totalCompletedInYear,
    required this.weeklyTrend,
    required this.recurringConsistency,
    required this.categoryDistribution,
  });

  final int totalCompletedInYear;
  final List<TrendBarPoint> weeklyTrend;
  final RecurringConsistencySummary recurringConsistency;
  final List<CategoryBreakdownItem> categoryDistribution;
}

@immutable
class FocusAnalyticsData {
  const FocusAnalyticsData({
    required this.todaySeconds,
    required this.weekSeconds,
    required this.monthSeconds,
    required this.yearSeconds,
    required this.sessionsInYear,
    required this.averageSessionSeconds,
    required this.goalMetDaysLast30,
    required this.dailyTrendLast14Days,
  });

  final int todaySeconds;
  final int weekSeconds;
  final int monthSeconds;
  final int yearSeconds;
  final int sessionsInYear;
  final int averageSessionSeconds;
  final int goalMetDaysLast30;
  final List<TrendBarPoint> dailyTrendLast14Days;

  double get goalConsistencyRateLast30 => (goalMetDaysLast30 / 30).clamp(0.0, 1.0);
}

@immutable
class CompletedTaskRecordItem {
  const CompletedTaskRecordItem({
    required this.title,
    required this.isRecurring,
    this.categoryName,
    this.priority,
    required this.occurredAtMs,
  });

  final String title;
  final bool isRecurring;
  final String? categoryName;
  final String? priority;
  final int occurredAtMs;
}

@immutable
class DayFocusSessionDetailItem {
  const DayFocusSessionDetailItem({
    required this.sessionId,
    required this.title,
    required this.mode,
    required this.secondsOnDay,
    required this.startedAtMs,
  });

  final String sessionId;
  final String title;
  final FocusModeType mode;
  final int secondsOnDay;
  final int startedAtMs;
}

@immutable
class DayActivityDetail {
  const DayActivityDetail({
    required this.dateKey,
    required this.completedTasks,
    required this.focusSessions,
    required this.totalFocusSeconds,
    required this.goalFocusMinutes,
  });

  final String dateKey;
  final List<CompletedTaskRecordItem> completedTasks;
  final List<DayFocusSessionDetailItem> focusSessions;
  final int totalFocusSeconds;
  final int goalFocusMinutes;

  bool get goalMet =>
      goalFocusMinutes > 0 && totalFocusSeconds >= goalFocusMinutes * 60;
}

@immutable
class ProgressDashboardState {
  const ProgressDashboardState({
    required this.selectedYear,
    required this.currentYear,
    required this.todayKey,
    required this.availableYears,
    required this.mode,
    required this.overview,
    required this.heatmap,
    required this.taskAnalytics,
    required this.focusAnalytics,
  });

  final int selectedYear;
  final int currentYear;
  final String todayKey;
  final List<int> availableYears;
  final ContributionMode mode;
  final ProgressOverviewSummary overview;
  final HeatmapGridData heatmap;
  final TaskAnalyticsData taskAnalytics;
  final FocusAnalyticsData focusAnalytics;
}
