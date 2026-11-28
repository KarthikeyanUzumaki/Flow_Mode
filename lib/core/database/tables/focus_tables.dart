import 'package:drift/drift.dart';

import 'tasks_table.dart';

/// Persisted focus sessions with snapshot attributes for historical preservation.
@DataClassName('FocusSessionRow')
class FocusSessions extends Table {
  TextColumn get id => text()();
  TextColumn get taskId => text()
      .nullable()
      .references(Tasks, #id, onDelete: KeyAction.setNull)();
  TextColumn get taskTitleSnapshot => text().nullable()();
  TextColumn get categoryIdSnapshot => text().nullable()();
  TextColumn get sessionMode => text()();
  TextColumn get phase => text().withDefault(const Constant('focus'))();
  IntColumn get targetDurationSeconds => integer().nullable()();
  IntColumn get startedAt => integer()();
  IntColumn get endedAt => integer().nullable()();
  IntColumn get focusedDurationSeconds =>
      integer().withDefault(const Constant(0))();
  TextColumn get status => text()();
  TextColumn get localDateStarted => text()();
  IntColumn get bootCount => integer().nullable()();
  TextColumn get lastReconciledEventId => text().nullable()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<String> get customConstraints => <String>[
        "CHECK (session_mode IN ('stopwatch', 'pomodoro_25_5', 'pomodoro_50_10', 'pomodoro_custom'))",
        "CHECK (phase IN ('focus', 'break'))",
        'CHECK (focused_duration_seconds >= 0)',
        "CHECK (status IN ('running', 'paused', 'completed', 'discarded'))",
      ];
}

/// Pause intervals excluded from actual focused duration.
@DataClassName('FocusPauseRow')
class FocusPauses extends Table {
  TextColumn get id => text()();
  TextColumn get sessionId => text()
      .references(FocusSessions, #id, onDelete: KeyAction.cascade)();
  IntColumn get pausedAt => integer()();
  IntColumn get resumedAt => integer().nullable()();
  TextColumn get reason => text().withDefault(const Constant('user'))();

  @override
  Set<Column<Object>> get primaryKey => {id};

  @override
  List<String> get customConstraints => <String>[
        "CHECK (reason IN ('user', 'device_reboot'))",
      ];
}
