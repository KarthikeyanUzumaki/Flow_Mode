import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/google_auth_service.dart';
import '../../../core/services/scoreboard_sync_service.dart';
import '../domain/scoreboard_models.dart';

final scoreboardCategoryProvider =
    NotifierProvider<ScoreboardCategoryController, ScoreboardCategory>(
  ScoreboardCategoryController.new,
);

class ScoreboardCategoryController extends Notifier<ScoreboardCategory> {
  @override
  ScoreboardCategory build() => ScoreboardCategory.overallPerformance;

  void selectCategory(ScoreboardCategory category) {
    state = category;
  }
}

final scoreboardFilterProvider =
    NotifierProvider<ScoreboardFilterController, ScoreboardScopeFilter>(
  ScoreboardFilterController.new,
);

class ScoreboardFilterController extends Notifier<ScoreboardScopeFilter> {
  @override
  ScoreboardScopeFilter build() => ScoreboardScopeFilter.allUsers;

  void selectFilter(ScoreboardScopeFilter filter) {
    state = filter;
  }
}

final scoreboardDashboardProvider = FutureProvider.autoDispose<ScoreboardDashboardData>(
  (ref) async {
    final category = ref.watch(scoreboardCategoryProvider);
    final filter = ref.watch(scoreboardFilterProvider);
    ref.watch(googleAuthProvider.select((s) => s.currentUser));
    final service = ref.watch(scoreboardSyncServiceProvider);
    return service.loadDashboard(category: category, filter: filter);
  },
);
