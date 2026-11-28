import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../app/constants/app_constants.dart';
import '../../../core/database/app_database.dart';
import '../../../core/database/daos/task_dao.dart';
import '../../../core/database/database_providers.dart';
import '../../../core/utils/clock_provider.dart';
import '../../../core/utils/date_time_utils.dart';
import '../../calendar/domain/calendar_models.dart';
import '../../focus/data/focus_stats_repository.dart';
import '../../focus/domain/focus_models.dart';
import '../domain/progress_calculator.dart';
import '../domain/progress_models.dart';

/// Reads bounded historical SQLite records (`activity_records`, `focus_sessions`,
/// `focus_pauses`, `daily_goals`, `task_occurrences`, `categories`) and builds
/// genuine analytics and GitHub-heatmap snapshots without mock data.
class ProgressRepository {
  ProgressRepository({
    required this._db,
    DateTime Function()? nowProvider,
  }) : _nowProvider = nowProvider ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _nowProvider;

  Future<ProgressDashboardState> loadDashboard({
    required int selectedYear,
    required ContributionMode mode,
    required WeekStartDay weekStart,
  }) async {
    final nowLocal = _nowProvider();
    final nowUtcMs = nowLocal.toUtc().millisecondsSinceEpoch;
    final todayKey = DateTimeUtils.toLocalDateKey(nowLocal);
    final currentYear = nowLocal.year;

    final yearStartKey = DateTimeUtils.formatDateParts(selectedYear, 1, 1);
    final yearEndKey = DateTimeUtils.formatDateParts(selectedYear, 12, 31);

    final currentWeekStart = ProgressCalculator.startOfWeekFor(todayKey, weekStart);
    final currentMonthStart = DateTimeUtils.formatDateParts(nowLocal.year, nowLocal.month, 1);
    final trend8WeeksStart = DateTimeUtils.addCalendarDays(currentWeekStart, -7 * 7);
    final last30Start = DateTimeUtils.addCalendarDays(todayKey, -29);
    final last14Start = DateTimeUtils.addCalendarDays(todayKey, -13);

    final recentStartKey = _minDateKey(<String>[
      currentWeekStart,
      currentMonthStart,
      trend8WeeksStart,
      last30Start,
      last14Start,
    ]);

    // Fetch bounded activity records for selected year and trailing window,
    // excluding orphaned or soft-deleted task completions.
    final yearActivities = await _db.activityDao.filterActiveActivityRecords(
      await _db.activityDao.getActivityRecordsInRange(
        yearStartKey,
        yearEndKey,
      ),
    );
    final recentActivities = (selectedYear == currentYear &&
            recentStartKey.compareTo(yearStartKey) >= 0)
        ? yearActivities
        : await _db.activityDao.filterActiveActivityRecords(
            await _db.activityDao.getActivityRecordsInRange(
              recentStartKey,
              todayKey,
            ),
          );

    // Fetch bounded focus sessions + pauses for selected year and trailing window.
    final yearStartBounds = DateTimeUtils.localDayBoundsUtcMs(yearStartKey);
    final yearEndBounds = DateTimeUtils.localDayBoundsUtcMs(yearEndKey);
    final recentStartBounds = DateTimeUtils.localDayBoundsUtcMs(recentStartKey);
    final todayBounds = DateTimeUtils.localDayBoundsUtcMs(todayKey);

    final yearFocusSessions =
        await _db.focusDao.getNonDiscardedFocusSessionsInWindow(
      yearStartBounds.startUtcMs,
      yearEndBounds.endUtcMs,
    );
    final recentFocusSessions = (selectedYear == currentYear &&
            recentStartBounds.startUtcMs >= yearStartBounds.startUtcMs &&
            todayBounds.endUtcMs <= yearEndBounds.endUtcMs)
        ? yearFocusSessions
        : await _db.focusDao.getNonDiscardedFocusSessionsInWindow(
            recentStartBounds.startUtcMs,
            todayBounds.endUtcMs,
          );

    final allNeededSessionIds = <String>{
      for (final s in yearFocusSessions) s.id,
      for (final s in recentFocusSessions) s.id,
    }.toList();
    final pauses = await _db.focusDao.getPausesForSessionIds(allNeededSessionIds);
    final pausesBySession = <String, List<FocusPauseRow>>{};
    for (final p in pauses) {
      pausesBySession.putIfAbsent(p.sessionId, () => <FocusPauseRow>[]).add(p);
    }

    // Focus seconds split cleanly per local calendar day.
    final yearDailyFocus = ProgressCalculator.computeDailyFocusSecondsInRange(
      sessions: yearFocusSessions,
      pausesBySession: pausesBySession,
      startDateKey: yearStartKey,
      endDateKey: yearEndKey,
      nowUtcMs: nowUtcMs,
    );
    final recentDailyFocus = (selectedYear == currentYear &&
            recentStartKey.compareTo(yearStartKey) >= 0)
        ? yearDailyFocus
        : ProgressCalculator.computeDailyFocusSecondsInRange(
            sessions: recentFocusSessions,
            pausesBySession: pausesBySession,
            startDateKey: recentStartKey,
            endDateKey: todayKey,
            nowUtcMs: nowUtcMs,
          );

    // Task completion counts per day.
    final yearTaskActivities = yearActivities
        .where(
          (r) =>
              r.activityType == 'task_completed' ||
              r.activityType == 'occurrence_completed',
        )
        .toList();
    final yearTaskCounts = <String, int>{};
    for (final row in yearTaskActivities) {
      yearTaskCounts[row.localDate] = (yearTaskCounts[row.localDate] ?? 0) + 1;
    }

    final recentTaskCounts = <String, int>{};
    for (final row in recentActivities) {
      if (row.activityType == 'task_completed' ||
          row.activityType == 'occurrence_completed') {
        recentTaskCounts[row.localDate] =
            (recentTaskCounts[row.localDate] ?? 0) + 1;
      }
    }

    // Goals up to max(today, yearEndKey)
    final maxGoalDate =
        todayKey.compareTo(yearEndKey) >= 0 ? todayKey : yearEndKey;
    final goalsUpToMax = await _db.activityDao.getDailyGoalsUpTo(maxGoalDate);
    final todayGoalRow = await _db.activityDao.getGoalForExactDate(todayKey);
    final todayGoalMinutes = ProgressCalculator.effectiveGoalMinutesForDate(
      todayKey,
      goalsUpToMax,
    );

    // Overview counts (today, this week, this month)
    final todayTasksDone = recentTaskCounts[todayKey] ?? 0;
    final weekTasksDone = _sumRangeCounts(recentTaskCounts, currentWeekStart, todayKey);
    final monthTasksDone = _sumRangeCounts(recentTaskCounts, currentMonthStart, todayKey);

    final todayFocusSec = recentDailyFocus[todayKey] ?? 0;
    final weekFocusSec = _sumRangeCounts(recentDailyFocus, currentWeekStart, todayKey);
    final monthFocusSec = _sumRangeCounts(recentDailyFocus, currentMonthStart, todayKey);
    final yearFocusSec = yearDailyFocus.values.fold<int>(0, (a, b) => a + b);

    // Heatmap for selectedYear
    final heatmap = ProgressCalculator.buildYearHeatmap(
      year: selectedYear,
      weekStart: weekStart,
      mode: mode,
      taskCountsByDate: yearTaskCounts,
      focusSecondsByDate: yearDailyFocus,
      todayKey: todayKey,
    );

    // Category distribution (selected year)
    final categories = await _db.categoryDao.getAllCategories();
    final categoriesById = <String, CategoryRow>{
      for (final c in categories) c.id: c,
    };
    final categoryDist = ProgressCalculator.computeCategoryDistribution(
      taskActivities: yearTaskActivities,
      liveCategoriesById: categoriesById,
    );

    // Weekly completed tasks trend (last 8 weeks)
    final weeklyTrend = <TrendBarPoint>[];
    for (int w = 0; w < 8; w++) {
      final wkStart = DateTimeUtils.addCalendarDays(trend8WeeksStart, w * 7);
      final wkEnd = DateTimeUtils.addCalendarDays(wkStart, 6);
      final dt = DateTimeUtils.parseLocalDateKey(wkStart);
      final label = DateFormat('d/M').format(dt);
      weeklyTrend.add(
        TrendBarPoint(
          label: label,
          value: _sumRangeCounts(recentTaskCounts, wkStart, wkEnd),
          isHighlighted: wkStart == currentWeekStart,
        ),
      );
    }

    // Recurring task consistency in selectedYear (never counts future pending occurrences as missed)
    final occEnd = selectedYear < currentYear
        ? yearEndKey
        : (selectedYear == currentYear ? todayKey : '');
    final rawOccurrences = (occEnd.isNotEmpty && occEnd.compareTo(yearStartKey) >= 0)
        ? await _db.taskDao.getOccurrencesInScheduledRange(yearStartKey, occEnd)
        : const <OccurrenceWithParent>[];
    final evaluatedOccurrences = rawOccurrences.where((entry) {
      final occ = entry.occurrence;
      return occ.scheduledDate.compareTo(todayKey) < 0 ||
          occ.status == 'completed' ||
          occ.status == 'skipped';
    }).toList();
    final recurringConsistency =
        ProgressCalculator.computeRecurringConsistency(evaluatedOccurrences);

    // Focus Analytics: sessions overlapping selected year, avg duration, 30d goal consistency, 14d trend
    var yearSessionDurationSum = 0;
    for (final s in yearFocusSessions) {
      yearSessionDurationSum += FocusStatsRepository.computeFocusedSecondsInWindow(
        sessions: <FocusSessionRow>[s],
        pausesBySession: pausesBySession,
        windowStartUtcMs: yearStartBounds.startUtcMs,
        windowEndUtcMs: yearEndBounds.endUtcMs,
        nowUtcMs: nowUtcMs,
      );
    }
    final avgSessionSec = yearFocusSessions.isEmpty
        ? 0
        : yearSessionDurationSum ~/ yearFocusSessions.length;

    var goalMetDays30 = 0;
    for (int i = 0; i < 30; i++) {
      final dayKey = DateTimeUtils.addCalendarDays(last30Start, i);
      final daySec = recentDailyFocus[dayKey] ?? 0;
      final goalMin =
          ProgressCalculator.effectiveGoalMinutesForDate(dayKey, goalsUpToMax);
      if (goalMin > 0 && daySec >= goalMin * 60) {
        goalMetDays30++;
      }
    }

    final focusTrend14 = <TrendBarPoint>[];
    for (int i = 0; i < 14; i++) {
      final dayKey = DateTimeUtils.addCalendarDays(last14Start, i);
      final mins = (recentDailyFocus[dayKey] ?? 0) ~/ 60;
      final goalMin =
          ProgressCalculator.effectiveGoalMinutesForDate(dayKey, goalsUpToMax);
      final dt = DateTimeUtils.parseLocalDateKey(dayKey);
      focusTrend14.add(
        TrendBarPoint(
          label: DateFormat('d').format(dt),
          value: mins,
          isHighlighted: mins > 0 && mins >= goalMin,
        ),
      );
    }

    // Available years sorted ascending, always including currentYear & selectedYear.
    final actYears = await _db.activityDao.getDistinctActivityYears();
    final focusYears = await _db.focusDao.getDistinctFocusYears();
    final yearSet = <int>{
      currentYear,
      selectedYear,
      ...actYears,
      ...focusYears,
    };
    final availableYears = yearSet.toList()..sort();

    return ProgressDashboardState(
      selectedYear: selectedYear,
      currentYear: currentYear,
      todayKey: todayKey,
      availableYears: availableYears,
      mode: mode,
      overview: ProgressOverviewSummary(
        todayCompletedTasks: todayTasksDone,
        weekCompletedTasks: weekTasksDone,
        monthCompletedTasks: monthTasksDone,
        todayFocusSeconds: todayFocusSec,
        weekFocusSeconds: weekFocusSec,
        monthFocusSeconds: monthFocusSec,
        yearFocusSeconds: yearFocusSec,
        todayGoalFocusMinutes: todayGoalMinutes,
        todayGoalTaskCount: todayGoalRow?.taskGoalCount,
      ),
      heatmap: heatmap,
      taskAnalytics: TaskAnalyticsData(
        totalCompletedInYear: yearTaskActivities.length,
        weeklyTrend: weeklyTrend,
        recurringConsistency: recurringConsistency,
        categoryDistribution: categoryDist,
      ),
      focusAnalytics: FocusAnalyticsData(
        todaySeconds: todayFocusSec,
        weekSeconds: weekFocusSec,
        monthSeconds: monthFocusSec,
        yearSeconds: yearFocusSec,
        sessionsInYear: yearFocusSessions.length,
        averageSessionSeconds: avgSessionSec,
        goalMetDaysLast30: goalMetDays30,
        dailyTrendLast14Days: focusTrend14,
      ),
    );
  }

  /// Fetches genuine tasks & focus sessions for a single tapped calendar day.
  Future<DayActivityDetail> loadDayDetail(String dateKey) async {
    final nowUtcMs = _nowProvider().toUtc().millisecondsSinceEpoch;
    final records = await _db.activityDao.filterActiveActivityRecords(
      await _db.activityDao.getActivityRecordsInRange(
        dateKey,
        dateKey,
      ),
    );
    final bounds = DateTimeUtils.localDayBoundsUtcMs(dateKey);
    final sessions = await _db.focusDao.getNonDiscardedFocusSessionsInWindow(
      bounds.startUtcMs,
      bounds.endUtcMs,
    );
    final pauses = await _db.focusDao.getPausesForSessionIds(
      sessions.map((s) => s.id).toList(),
    );
    final pausesBySession = <String, List<FocusPauseRow>>{};
    for (final p in pauses) {
      pausesBySession.putIfAbsent(p.sessionId, () => <FocusPauseRow>[]).add(p);
    }

    final categories = await _db.categoryDao.getAllCategories();
    final categoriesById = <String, CategoryRow>{
      for (final c in categories) c.id: c,
    };

    final completedTasks = <CompletedTaskRecordItem>[];
    for (final r in records) {
      if (r.activityType != 'task_completed' &&
          r.activityType != 'occurrence_completed') {
        continue;
      }
      final meta = ProgressCalculator.parseMetadata(r.metadata);
      final rawCatId = meta['categoryId'] as String?;
      final catName = (rawCatId != null ? categoriesById[rawCatId]?.name : null) ??
          (meta['categoryName'] as String?);
      completedTasks.add(
        CompletedTaskRecordItem(
          title: (meta['title'] as String?) ?? 'Completed task',
          isRecurring: r.activityType == 'occurrence_completed' ||
              (meta['isRecurring'] as bool? ?? false),
          categoryName: catName,
          priority: meta['priority'] as String?,
          occurredAtMs: r.occurredAt,
        ),
      );
    }

    final focusItems = <DayFocusSessionDetailItem>[];
    var totalFocusSec = 0;
    for (final s in sessions) {
      final sec = FocusStatsRepository.computeFocusedSecondsInWindow(
        sessions: <FocusSessionRow>[s],
        pausesBySession: pausesBySession,
        windowStartUtcMs: bounds.startUtcMs,
        windowEndUtcMs: bounds.endUtcMs,
        nowUtcMs: nowUtcMs,
      );
      if (sec <= 0) continue;
      totalFocusSec += sec;
      focusItems.add(
        DayFocusSessionDetailItem(
          sessionId: s.id,
          title: s.taskTitleSnapshot ?? 'Deep Focus',
          mode: FocusModeTypeDbExtension.fromDb(s.sessionMode),
          secondsOnDay: sec,
          startedAtMs: s.startedAt,
        ),
      );
    }

    final goals = await _db.activityDao.getDailyGoalsUpTo(dateKey);
    final goalMinutes =
        ProgressCalculator.effectiveGoalMinutesForDate(dateKey, goals);

    return DayActivityDetail(
      dateKey: dateKey,
      completedTasks: completedTasks,
      focusSessions: focusItems,
      totalFocusSeconds: totalFocusSec,
      goalFocusMinutes: goalMinutes,
    );
  }

  int _sumRangeCounts(
    Map<String, int> map,
    String startDateKey,
    String endDateKey,
  ) {
    if (startDateKey.compareTo(endDateKey) > 0) return 0;
    var total = 0;
    for (final entry in map.entries) {
      if (entry.key.compareTo(startDateKey) >= 0 &&
          entry.key.compareTo(endDateKey) <= 0) {
        total += entry.value;
      }
    }
    return total;
  }

  String _minDateKey(List<String> keys) {
    var best = keys.first;
    for (final k in keys.skip(1)) {
      if (k.compareTo(best) < 0) best = k;
    }
    return best;
  }
}

final progressRepositoryProvider = Provider<ProgressRepository>((ref) {
  return ProgressRepository(
    db: ref.watch(appDatabaseProvider),
    nowProvider: ref.watch(nowProvider),
  );
});
