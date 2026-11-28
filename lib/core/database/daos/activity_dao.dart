import 'package:drift/drift.dart';

import '../app_database.dart';
import '../tables/analytics_tables.dart';

part 'activity_dao.g.dart';

@DriftAccessor(tables: [ActivityRecords, DailyGoals, AppPreferences])
class ActivityDao extends DatabaseAccessor<AppDatabase>
    with _$ActivityDaoMixin {
  ActivityDao(super.db);

  Stream<List<ActivityRecordRow>> watchActivityRecordsInRange(
    String startDate,
    String endDate,
  ) {
    return (select(activityRecords)
          ..where(
            (t) =>
                t.localDate.isBiggerOrEqualValue(startDate) &
                t.localDate.isSmallerOrEqualValue(endDate),
          )
          ..orderBy([(t) => OrderingTerm.asc(t.occurredAt)]))
        .watch();
  }

  Future<List<ActivityRecordRow>> getActivityRecordsInRange(
    String startDate,
    String endDate,
  ) {
    return (select(activityRecords)
          ..where(
            (t) =>
                t.localDate.isBiggerOrEqualValue(startDate) &
                t.localDate.isSmallerOrEqualValue(endDate),
          )
          ..orderBy([(t) => OrderingTerm.asc(t.occurredAt)]))
        .get();
  }

  Future<List<ActivityRecordRow>> getAllActivityRecords() {
    return (select(activityRecords)
          ..orderBy([(t) => OrderingTerm.asc(t.occurredAt)]))
        .get();
  }

  Stream<int> watchActivityRecordCount() {
    return select(activityRecords).watch().map((rows) => rows.length);
  }

  Stream<String> watchActivitySignature() {
    return select(activityRecords).watch().map(
          (rows) => rows
              .map((r) => '${r.id}:${r.occurredAt}:${r.durationSeconds}')
              .join('|'),
        );
  }

  Future<List<int>> getDistinctActivityYears() async {
    final rows = await customSelect(
      'SELECT DISTINCT CAST(substr(local_date, 1, 4) AS INTEGER) AS yr '
      'FROM activity_records ORDER BY yr ASC',
      readsFrom: {activityRecords},
    ).get();
    return rows
        .map((r) => r.readNullable<int>('yr'))
        .whereType<int>()
        .where((y) => y >= 2000 && y <= 2200)
        .toList();
  }

  Stream<List<DailyGoalRow>> watchAllDailyGoals() {
    return (select(dailyGoals)..orderBy([(t) => OrderingTerm.asc(t.date)]))
        .watch();
  }

  Future<List<DailyGoalRow>> getDailyGoalsUpTo(String endDateKey) {
    return (select(dailyGoals)
          ..where((t) => t.date.isSmallerOrEqualValue(endDateKey))
          ..orderBy([(t) => OrderingTerm.asc(t.date)]))
        .get();
  }

  Stream<DailyGoalRow?> watchGoalEffectiveOn(String dateKey) {
    return (select(dailyGoals)
          ..where((t) => t.date.isSmallerOrEqualValue(dateKey))
          ..orderBy([(t) => OrderingTerm.desc(t.date)])
          ..limit(1))
        .watchSingleOrNull();
  }

  Future<DailyGoalRow?> getGoalForExactDate(String dateKey) {
    return (select(dailyGoals)..where((t) => t.date.equals(dateKey)))
        .getSingleOrNull();
  }

  Future<void> upsertDailyGoal(DailyGoalsCompanion entry) {
    return into(dailyGoals).insertOnConflictUpdate(entry);
  }

  Stream<String?> watchPreference(String key) {
    return (select(appPreferences)..where((t) => t.key.equals(key)))
        .watchSingleOrNull()
        .map((row) => row?.value);
  }

  Future<String?> getPreference(String key) async {
    final row = await (select(appPreferences)..where((t) => t.key.equals(key)))
        .getSingleOrNull();
    return row?.value;
  }

  Future<void> setPreference({
    required String key,
    required String value,
    required int updatedAtMs,
  }) {
    return into(appPreferences).insertOnConflictUpdate(
      AppPreferencesCompanion.insert(
        key: key,
        value: value,
        updatedAt: updatedAtMs,
      ),
    );
  }
}
