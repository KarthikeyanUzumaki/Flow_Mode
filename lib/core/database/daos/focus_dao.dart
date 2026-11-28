import 'package:drift/drift.dart';

import '../app_database.dart';
import '../tables/analytics_tables.dart';
import '../tables/focus_tables.dart';
import '../tables/tasks_table.dart';

part 'focus_dao.g.dart';

@DriftAccessor(
  tables: [
    FocusSessions,
    FocusPauses,
    ReconciledWidgetEvents,
    ActivityRecords,
    Tasks,
  ],
)
class FocusDao extends DatabaseAccessor<AppDatabase> with _$FocusDaoMixin {
  FocusDao(super.db);

  Future<FocusSessionRow?> getActiveSession() {
    return (select(focusSessions)
          ..where((t) => t.status.isIn(const ['running', 'paused']))
          ..limit(1))
        .getSingleOrNull();
  }

  Stream<FocusSessionRow?> watchActiveSession() {
    return (select(focusSessions)
          ..where((t) => t.status.isIn(const ['running', 'paused']))
          ..limit(1))
        .watchSingleOrNull();
  }

  Future<FocusSessionRow?> getSessionById(String id) {
    return (select(focusSessions)..where((t) => t.id.equals(id)))
        .getSingleOrNull();
  }

  Future<List<FocusPauseRow>> getPausesForSession(String sessionId) {
    return (select(focusPauses)
          ..where((t) => t.sessionId.equals(sessionId))
          ..orderBy([(t) => OrderingTerm.asc(t.pausedAt)]))
        .get();
  }

  Future<void> insertSession(FocusSessionsCompanion entry) {
    return into(focusSessions).insert(entry);
  }

  Future<void> upsertSession(FocusSessionsCompanion entry) {
    return into(focusSessions).insertOnConflictUpdate(entry);
  }

  Future<int> updateSession(String id, FocusSessionsCompanion companion) {
    return (update(focusSessions)..where((t) => t.id.equals(id)))
        .write(companion);
  }

  Future<void> insertPause(FocusPausesCompanion entry) {
    return into(focusPauses).insert(entry);
  }

  Future<int> closeOpenPauses(String sessionId, int resumedAtMs) {
    return (update(focusPauses)
          ..where((t) => t.sessionId.equals(sessionId) & t.resumedAt.isNull()))
        .write(FocusPausesCompanion(resumedAt: Value(resumedAtMs)));
  }

  Future<bool> isWidgetEventReconciled(String eventId) async {
    final row = await (select(reconciledWidgetEvents)
          ..where((t) => t.eventId.equals(eventId)))
        .getSingleOrNull();
    return row != null;
  }

  Future<void> insertReconciledWidgetEvent(
    ReconciledWidgetEventsCompanion entry,
  ) {
    return into(reconciledWidgetEvents).insert(
      entry,
      mode: InsertMode.insertOrIgnore,
    );
  }

  Future<void> insertActivityIgnoreConflict(
    ActivityRecordsCompanion entry,
  ) {
    return into(activityRecords).insert(
      entry,
      mode: InsertMode.insertOrIgnore,
    );
  }

  Future<bool> taskExists(String taskId) async {
    final row = await (select(tasks)..where((t) => t.id.equals(taskId)))
        .getSingleOrNull();
    return row != null;
  }

  Stream<List<FocusSessionRow>> watchNonDiscardedFocusSessions() {
    return (select(focusSessions)
          ..where(
            (t) => t.phase.equals('focus') & t.status.equals('discarded').not(),
          )
          ..orderBy([(t) => OrderingTerm.desc(t.startedAt)]))
        .watch();
  }

  Stream<List<FocusSessionRow>> watchRecentCompletedSessions({int limit = 15}) {
    return (select(focusSessions)
          ..where((t) => t.status.equals('completed'))
          ..orderBy([(t) => OrderingTerm.desc(t.endedAt)])
          ..limit(limit))
        .watch();
  }

  Future<List<FocusSessionRow>> getRecentCompletedSessions({int limit = 15}) {
    return (select(focusSessions)
          ..where((t) => t.status.equals('completed'))
          ..orderBy([(t) => OrderingTerm.desc(t.endedAt)])
          ..limit(limit))
        .get();
  }

  Future<List<FocusSessionRow>> getNonDiscardedFocusSessions() {
    return (select(focusSessions)
          ..where(
            (t) => t.phase.equals('focus') & t.status.equals('discarded').not(),
          )
          ..orderBy([(t) => OrderingTerm.desc(t.startedAt)]))
        .get();
  }

  Future<List<FocusSessionRow>> getNonDiscardedFocusSessionsInWindow(
    int windowStartUtcMs,
    int windowEndUtcMs,
  ) {
    return (select(focusSessions)
          ..where(
            (t) =>
                t.phase.equals('focus') &
                t.status.equals('discarded').not() &
                t.startedAt.isSmallerThanValue(windowEndUtcMs) &
                (t.endedAt.isNull() |
                    t.endedAt.isBiggerThanValue(windowStartUtcMs)),
          )
          ..orderBy([(t) => OrderingTerm.asc(t.startedAt)]))
        .get();
  }

  Future<List<int>> getDistinctFocusYears() async {
    final rows = await customSelect(
      "SELECT DISTINCT CAST(substr(local_date_started, 1, 4) AS INTEGER) AS yr "
      "FROM focus_sessions WHERE phase = 'focus' AND status != 'discarded' ORDER BY yr ASC",
      readsFrom: {focusSessions},
    ).get();
    return rows
        .map((r) => r.readNullable<int>('yr'))
        .whereType<int>()
        .where((y) => y >= 2000 && y <= 2200)
        .toList();
  }

  Future<List<FocusPauseRow>> getPausesForSessionIds(List<String> sessionIds) {
    if (sessionIds.isEmpty) return Future.value(const <FocusPauseRow>[]);
    return (select(focusPauses)
          ..where((t) => t.sessionId.isIn(sessionIds))
          ..orderBy([(t) => OrderingTerm.asc(t.pausedAt)]))
        .get();
  }
}
