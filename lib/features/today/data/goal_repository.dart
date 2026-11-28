import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_providers.dart';
import '../../../core/utils/clock_provider.dart';
import '../../../core/utils/date_time_utils.dart';

@immutable
class DailyGoalSummary {
  const DailyGoalSummary({
    required this.focusGoalMinutes,
    this.taskGoalCount,
    required this.isCustomForToday,
  });

  static const int defaultFocusGoalMinutes = 180;

  final int focusGoalMinutes;
  final int? taskGoalCount;
  final bool isCustomForToday;
}

/// Manages daily focus & optional task count targets backed by SQLite `daily_goals`.
class GoalRepository {
  GoalRepository({
    required this._db,
    Uuid? uuid,
    DateTime Function()? nowProvider,
  })  : _uuid = uuid ?? const Uuid(),
        _nowProvider = nowProvider ?? DateTime.now;

  final AppDatabase _db;
  final Uuid _uuid;
  final DateTime Function() _nowProvider;

  Stream<DailyGoalSummary> watchGoalForDate(String dateKey) {
    DateTimeUtils.parseLocalDateKey(dateKey);
    return _db.activityDao.watchGoalEffectiveOn(dateKey).map((row) {
      if (row == null) {
        return const DailyGoalSummary(
          focusGoalMinutes: DailyGoalSummary.defaultFocusGoalMinutes,
          isCustomForToday: false,
        );
      }
      return DailyGoalSummary(
        focusGoalMinutes: row.focusGoalMinutes,
        taskGoalCount: row.taskGoalCount,
        isCustomForToday: row.date == dateKey,
      );
    });
  }

  Future<void> setDailyGoal({
    required String dateKey,
    required int focusGoalMinutes,
    int? taskGoalCount,
  }) async {
    DateTimeUtils.parseLocalDateKey(dateKey);
    if (focusGoalMinutes <= 0) {
      throw ArgumentError.value(focusGoalMinutes, 'focusGoalMinutes', 'Must be > 0');
    }
    if (taskGoalCount != null && taskGoalCount <= 0) {
      throw ArgumentError.value(taskGoalCount, 'taskGoalCount', 'Must be > 0');
    }

    final nowMs = _nowProvider().toUtc().millisecondsSinceEpoch;
    final existing = await _db.activityDao.getGoalForExactDate(dateKey);

    await _db.activityDao.upsertDailyGoal(
      DailyGoalsCompanion(
        id: Value(existing?.id ?? _uuid.v4()),
        date: Value(dateKey),
        focusGoalMinutes: Value(focusGoalMinutes),
        taskGoalCount: Value(taskGoalCount),
        createdAt: Value(existing?.createdAt ?? nowMs),
        updatedAt: Value(nowMs),
      ),
    );
  }
}

final goalRepositoryProvider = Provider<GoalRepository>((ref) {
  return GoalRepository(
    db: ref.watch(appDatabaseProvider),
    nowProvider: ref.watch(nowProvider),
  );
});
