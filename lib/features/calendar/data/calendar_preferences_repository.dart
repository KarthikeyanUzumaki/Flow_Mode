import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_providers.dart';
import '../../../core/utils/clock_provider.dart';
import '../domain/calendar_models.dart';

/// Persists calendar and timeline user preferences in SQLite `app_preferences`.
class CalendarPreferencesRepository {
  CalendarPreferencesRepository({
    required this._db,
    DateTime Function()? nowProvider,
  }) : _nowProvider = nowProvider ?? DateTime.now;

  static const String weekStartDayKey = 'week_start_day';

  final AppDatabase _db;
  final DateTime Function() _nowProvider;

  Stream<WeekStartDay> watchWeekStartDay() {
    return _db.activityDao
        .watchPreference(weekStartDayKey)
        .map(WeekStartDay.fromStorage);
  }

  Future<void> setWeekStartDay(WeekStartDay day) {
    return _db.activityDao.setPreference(
      key: weekStartDayKey,
      value: day.name,
      updatedAtMs: _nowProvider().toUtc().millisecondsSinceEpoch,
    );
  }
}

final calendarPreferencesRepositoryProvider =
    Provider<CalendarPreferencesRepository>((ref) {
  return CalendarPreferencesRepository(
    db: ref.watch(appDatabaseProvider),
    nowProvider: ref.watch(nowProvider),
  );
});
