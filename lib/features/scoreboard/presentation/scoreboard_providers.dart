import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/google_auth_service.dart';
import '../../../core/services/scoreboard_sync_service.dart';
import '../../tasks/presentation/tasks_providers.dart';
import '../domain/scoreboard_models.dart';

final scoreboardDashboardProvider =
    StreamProvider.autoDispose<ScoreboardDashboardData>(
  (ref) {
    ref.watch(googleAuthProvider.select((s) => s.currentUser));
    ref.watch(
      allTasksProvider.select(
        (async) =>
            async.value?.where((t) => t.isCompleted).length ?? -1,
      ),
    );
    final service = ref.watch(scoreboardSyncServiceProvider);
    return service.watchDashboard();
  },
);
