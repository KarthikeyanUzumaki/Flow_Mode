import 'dart:convert';
import 'dart:math' as math;

import '../../../app/constants/app_constants.dart';
import '../../../core/database/app_database.dart';
import '../../../core/database/daos/task_dao.dart';
import '../../../core/utils/date_time_utils.dart';
import '../../calendar/domain/calendar_models.dart';
import '../../focus/data/focus_stats_repository.dart';
import '../../today/data/goal_repository.dart';
import 'progress_models.dart';

/// Pure deterministic analytics, GitHub-heatmap, and streak math over persisted data.
abstract final class ProgressCalculator {
  /// Returns 0..4 contribution intensity level for task completion count.
  static int taskIntensity(int completedCount) {
    if (completedCount <= 0) return 0;
    if (completedCount == 1) return 1;
    if (completedCount <= 3) return 2;
    if (completedCount <= 5) return 3;
    return 4;
  }

  /// Returns 0..4 contribution intensity level for focused seconds on a day.
  static int focusIntensity(int focusSeconds) {
    final mins = focusSeconds ~/ 60;
    if (focusSeconds <= 0) return 0;
    if (mins < 30) return 1;
    if (mins < 60) return 2;
    if (mins < 120) return 3;
    return 4;
  }

  /// Evaluates heatmap level (0..4) for [mode].
  ///
  /// Combined mode takes `max(taskIntensity, focusIntensity)` so meaningful task
  /// completions and meaningful focus sessions stay represented cleanly without
  /// blending unrelated units.
  static int computeIntensity({
    required ContributionMode mode,
    required int taskCount,
    required int focusSeconds,
  }) {
    return switch (mode) {
      ContributionMode.tasks => taskIntensity(taskCount),
      ContributionMode.focus => focusIntensity(focusSeconds),
      ContributionMode.combined => math.max(
          taskIntensity(taskCount),
          focusIntensity(focusSeconds),
        ),
    };
  }

  /// Splits non-paused active intervals of [sessions] into per-local-day
  /// focused seconds across `[startDateKey, endDateKey]` inclusive.
  static Map<String, int> computeDailyFocusSecondsInRange({
    required List<FocusSessionRow> sessions,
    required Map<String, List<FocusPauseRow>> pausesBySession,
    required String startDateKey,
    required String endDateKey,
    required int nowUtcMs,
  }) {
    final result = <String, int>{};
    if (sessions.isEmpty || startDateKey.compareTo(endDateKey) > 0) {
      return result;
    }

    // Walk active focus segments cleanly and clip against local calendar day windows.
    for (final session in sessions) {
      if (session.phase != 'focus' || session.status == 'discarded') continue;

      final pauses = List<FocusPauseRow>.from(
        pausesBySession[session.id] ?? const <FocusPauseRow>[],
      )..sort((a, b) => a.pausedAt.compareTo(b.pausedAt));

      final openPause = pauses.cast<FocusPauseRow?>().firstWhere(
            (p) => p!.resumedAt == null,
            orElse: () => null,
          );
      final effectiveEnd = session.endedAt ??
          (session.status == 'paused' && openPause != null
              ? openPause.pausedAt
              : nowUtcMs);
      if (effectiveEnd <= session.startedAt) continue;

      final firstDay = DateTimeUtils.toLocalDateKey(
        DateTime.fromMillisecondsSinceEpoch(session.startedAt, isUtc: true)
            .toLocal(),
      );
      final lastDay = DateTimeUtils.toLocalDateKey(
        DateTime.fromMillisecondsSinceEpoch(effectiveEnd, isUtc: true)
            .toLocal(),
      );

      var cursorDate =
          firstDay.compareTo(startDateKey) < 0 ? startDateKey : firstDay;
      final clipEnd = lastDay.compareTo(endDateKey) > 0 ? endDateKey : lastDay;

      while (cursorDate.compareTo(clipEnd) <= 0) {
        final bounds = DateTimeUtils.localDayBoundsUtcMs(cursorDate);
        final sec = FocusStatsRepository.computeFocusedSecondsInWindow(
          sessions: <FocusSessionRow>[session],
          pausesBySession: pausesBySession,
          windowStartUtcMs: bounds.startUtcMs,
          windowEndUtcMs: bounds.endUtcMs,
          nowUtcMs: nowUtcMs,
        );
        if (sec > 0) {
          result[cursorDate] = (result[cursorDate] ?? 0) + sec;
        }
        cursorDate = DateTimeUtils.addCalendarDays(cursorDate, 1);
      }
    }

    return result;
  }

  /// Resolves week start key (`YYYY-MM-DD`) containing [dateKey].
  static String startOfWeekFor(String dateKey, WeekStartDay weekStart) {
    final iso = DateTimeUtils.isoWeekday(dateKey);
    final offset = switch (weekStart) {
      WeekStartDay.monday => iso - 1,
      WeekStartDay.sunday => iso % 7,
    };
    return DateTimeUtils.addCalendarDays(dateKey, -offset);
  }

  /// Builds a full-year GitHub-style calendar heatmap matrix (7 rows x N week cols)
  /// preserving exact weekday rows and Gregorian leap years.
  static HeatmapGridData buildYearHeatmap({
    required int year,
    required WeekStartDay weekStart,
    required ContributionMode mode,
    required Map<String, int> taskCountsByDate,
    required Map<String, int> focusSecondsByDate,
    required String todayKey,
  }) {
    final isLeap = DateTimeUtils.isLeapYear(year);
    final totalDays = isLeap ? 366 : 365;
    final jan1Key = DateTimeUtils.formatDateParts(year, 1, 1);
    final jan1Iso = DateTimeUtils.isoWeekday(jan1Key);

    int rowForIso(int isoWeekday) => switch (weekStart) {
          WeekStartDay.monday => isoWeekday - 1,
          WeekStartDay.sunday => isoWeekday % 7,
        };

    final leadingEmpty = rowForIso(jan1Iso);
    final flat = <HeatmapDayCell?>[
      for (int i = 0; i < leadingEmpty; i++) null,
    ];

    final daysByDateKey = <String, HeatmapDayCell>{};
    final monthColumnIndices = <int, int>{};

    var activeDays = 0;
    var cursorDate = jan1Key;

    for (int i = 0; i < totalDays; i++) {
      final parsed = DateTimeUtils.parseLocalDateKey(cursorDate);
      final taskCount = taskCountsByDate[cursorDate] ?? 0;
      final focusSec = focusSecondsByDate[cursorDate] ?? 0;
      final level = computeIntensity(
        mode: mode,
        taskCount: taskCount,
        focusSeconds: focusSec,
      );
      if (level > 0) activeDays++;

      final cell = HeatmapDayCell(
        dateKey: cursorDate,
        weekdayIso: parsed.weekday,
        month: parsed.month,
        day: parsed.day,
        taskCount: taskCount,
        focusSeconds: focusSec,
        intensityLevel: level,
        isToday: cursorDate == todayKey,
      );

      final flatIdx = flat.length;
      final colIdx = flatIdx ~/ 7;
      if (parsed.day == 1) {
        monthColumnIndices[parsed.month] = colIdx;
      }

      daysByDateKey[cursorDate] = cell;
      flat.add(cell);
      cursorDate = DateTimeUtils.addCalendarDays(cursorDate, 1);
    }

    while (flat.length % 7 != 0) {
      flat.add(null);
    }

    final weeks = <List<HeatmapDayCell?>>[];
    for (int i = 0; i < flat.length; i += 7) {
      weeks.add(flat.sublist(i, i + 7));
    }

    // Compute longest streak in selected year & current streak up to min(today, dec31).
    final dec31Key = DateTimeUtils.formatDateParts(year, 12, 31);
    var longest = 0;
    var run = 0;
    var scan = jan1Key;
    for (int i = 0; i < totalDays; i++) {
      final lvl = daysByDateKey[scan]?.intensityLevel ?? 0;
      if (lvl > 0) {
        run++;
        if (run > longest) longest = run;
      } else {
        run = 0;
      }
      scan = DateTimeUtils.addCalendarDays(scan, 1);
    }

    var currentStreak = 0;
    final streakAnchor = todayKey.compareTo(dec31Key) <= 0 ? todayKey : dec31Key;
    if (streakAnchor.compareTo(jan1Key) >= 0) {
      var back = streakAnchor;
      if ((daysByDateKey[back]?.intensityLevel ?? 0) == 0 &&
          back != jan1Key) {
        back = DateTimeUtils.addCalendarDays(back, -1);
      }
      while (back.compareTo(jan1Key) >= 0 &&
          (daysByDateKey[back]?.intensityLevel ?? 0) > 0) {
        currentStreak++;
        back = DateTimeUtils.addCalendarDays(back, -1);
      }
    }

    return HeatmapGridData(
      year: year,
      weekStart: weekStart,
      mode: mode,
      isLeapYear: isLeap,
      totalDaysInYear: totalDays,
      weeks: weeks,
      monthColumnIndices: monthColumnIndices,
      daysByDateKey: daysByDateKey,
      activeDaysCount: activeDays,
      currentStreakDays: currentStreak,
      longestStreakDays: longest,
    );
  }

  /// Resolves the effective daily focus goal in minutes for [dateKey] from
  /// ascending [sortedGoals].
  static int effectiveGoalMinutesForDate(
    String dateKey,
    List<DailyGoalRow> sortedGoals,
  ) {
    var effective = DailyGoalSummary.defaultFocusGoalMinutes;
    for (final g in sortedGoals) {
      if (g.date.compareTo(dateKey) <= 0) {
        effective = g.focusGoalMinutes;
      } else {
        break;
      }
    }
    return effective;
  }

  /// Aggregates category completion breakdown from task/occurrence `activity_records`.
  static List<CategoryBreakdownItem> computeCategoryDistribution({
    required List<ActivityRecordRow> taskActivities,
    required Map<String, CategoryRow> liveCategoriesById,
  }) {
    if (taskActivities.isEmpty) return const <CategoryBreakdownItem>[];

    final counts = <String, int>{};
    final names = <String, String>{};
    final colors = <String, int>{};

    for (final row in taskActivities) {
      final meta = parseMetadata(row.metadata);
      final rawCatId = meta['categoryId'] as String?;
      final key = (rawCatId != null && rawCatId.isNotEmpty)
          ? rawCatId
          : 'uncategorized';

      final liveCat = rawCatId != null ? liveCategoriesById[rawCatId] : null;
      final fallbackName = (meta['categoryName'] as String?)?.trim();
      names[key] = liveCat?.name ??
          (fallbackName != null && fallbackName.isNotEmpty
              ? fallbackName
              : 'Uncategorized');
      colors[key] = liveCat?.colour ?? 0xFF7B8794;
      counts[key] = (counts[key] ?? 0) + 1;
    }

    final total = taskActivities.length;
    final items = counts.entries.map((entry) {
      return CategoryBreakdownItem(
        key: entry.key,
        name: names[entry.key] ?? 'Uncategorized',
        colorArgb: colors[entry.key] ?? 0xFF7B8794,
        completedCount: entry.value,
        share: total == 0 ? 0.0 : entry.value / total,
      );
    }).toList()
      ..sort((a, b) => b.completedCount.compareTo(a.completedCount));

    return items;
  }

  /// Computes recurring consistency from materialized past/current occurrences.
  static RecurringConsistencySummary computeRecurringConsistency(
    List<OccurrenceWithParent> occurrencesUpToToday,
  ) {
    if (occurrencesUpToToday.isEmpty) {
      return const RecurringConsistencySummary(
        completedCount: 0,
        skippedCount: 0,
        missedCount: 0,
        totalEvaluated: 0,
        habits: <RecurringHabitStat>[],
      );
    }

    var completed = 0;
    var skipped = 0;
    var missed = 0;
    final habitTitles = <String, String>{};
    final habitCompleted = <String, int>{};
    final habitEvaluated = <String, int>{};

    for (final entry in occurrencesUpToToday) {
      final occ = entry.occurrence;
      habitTitles[entry.task.id] = entry.task.title;
      habitEvaluated[entry.task.id] =
          (habitEvaluated[entry.task.id] ?? 0) + 1;

      switch (occ.status) {
        case 'completed':
          completed++;
          habitCompleted[entry.task.id] =
              (habitCompleted[entry.task.id] ?? 0) + 1;
        case 'skipped':
          skipped++;
        default:
          missed++;
      }
    }

    final habits = habitEvaluated.keys.map((id) {
      return RecurringHabitStat(
        taskId: id,
        title: habitTitles[id] ?? 'Recurring Task',
        completedCount: habitCompleted[id] ?? 0,
        evaluatedCount: habitEvaluated[id] ?? 0,
      );
    }).toList()
      ..sort((a, b) => b.evaluatedCount.compareTo(a.evaluatedCount));

    return RecurringConsistencySummary(
      completedCount: completed,
      skippedCount: skipped,
      missedCount: missed,
      totalEvaluated: completed + skipped + missed,
      habits: habits.take(5).toList(),
    );
  }

  static Map<String, dynamic> parseMetadata(String raw) {
    if (raw.trim().isEmpty || raw == '{}') return const <String, dynamic>{};
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : const {};
    } catch (_) {
      return const <String, dynamic>{};
    }
  }
}
