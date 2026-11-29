import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/constants/app_constants.dart';
import '../../../core/database/database_providers.dart';
import '../../../core/utils/clock_provider.dart';
import '../../calendar/domain/calendar_models.dart';
import '../../calendar/presentation/calendar_providers.dart';
import '../../tasks/presentation/tasks_providers.dart';
import '../data/progress_repository.dart';
import '../domain/progress_models.dart';

class _SelectedProgressYearNotifier extends Notifier<int> {
  @override
  int build() => ref.watch(nowProvider)().year;

  void setYear(int year) => state = year.clamp(2000, 2200);

  void shiftYear(int delta) => setYear(state + delta);
}

final selectedProgressYearProvider =
    NotifierProvider<_SelectedProgressYearNotifier, int>(
  _SelectedProgressYearNotifier.new,
);

class _ContributionModeNotifier extends Notifier<ContributionMode> {
  @override
  ContributionMode build() => ContributionMode.combined;

  void setMode(ContributionMode mode) => state = mode;
}

final selectedContributionModeProvider =
    NotifierProvider<_ContributionModeNotifier, ContributionMode>(
  _ContributionModeNotifier.new,
);

final _activitySignalProvider = StreamProvider<String>((ref) {
  return ref
      .watch(appDatabaseProvider)
      .activityDao
      .watchActivitySignature();
});

final _focusSignalProvider = StreamProvider<String>((ref) {
  return ref
      .watch(appDatabaseProvider)
      .focusDao
      .watchNonDiscardedFocusSessions()
      .map(
        (rows) => rows
            .map((r) => '${r.id}:${r.status}:${r.focusedDurationSeconds}:${r.updatedAt}')
            .join('|'),
      );
});

final _goalsSignalProvider = StreamProvider<String>((ref) {
  return ref
      .watch(appDatabaseProvider)
      .activityDao
      .watchAllDailyGoals()
      .map(
        (rows) => rows
            .map((g) => '${g.date}:${g.focusGoalMinutes}:${g.taskGoalCount}:${g.updatedAt}')
            .join('|'),
      );
});

final progressDashboardProvider =
    FutureProvider<ProgressDashboardState>((ref) async {
  // Watch database change signals so Progress reacts automatically to completions,
  // focus sessions, goals, tasks, and preference updates.
  ref.watch(_activitySignalProvider);
  ref.watch(_focusSignalProvider);
  ref.watch(_goalsSignalProvider);
  ref.watch(allTasksProvider);
  ref.watch(currentDateKeyProvider);
  final weekStart =
      ref.watch(weekStartDayProvider).value ?? WeekStartDay.monday;

  final selectedYear = ref.watch(selectedProgressYearProvider);
  final mode = ref.watch(selectedContributionModeProvider);

  return ref.watch(progressRepositoryProvider).loadDashboard(
        selectedYear: selectedYear,
        mode: mode,
        weekStart: weekStart,
      );
});

final dayActivityDetailProvider =
    FutureProvider.family<DayActivityDetail, String>((ref, dateKey) async {
  ref.watch(_activitySignalProvider);
  ref.watch(_focusSignalProvider);
  ref.watch(_goalsSignalProvider);
  return ref.watch(progressRepositoryProvider).loadDayDetail(dateKey);
});
