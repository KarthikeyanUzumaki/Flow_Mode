// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'focus_dao.dart';

// ignore_for_file: type=lint
mixin _$FocusDaoMixin on DatabaseAccessor<AppDatabase> {
  $CategoriesTable get categories => attachedDatabase.categories;
  $RecurrenceRulesTable get recurrenceRules => attachedDatabase.recurrenceRules;
  $TasksTable get tasks => attachedDatabase.tasks;
  $FocusSessionsTable get focusSessions => attachedDatabase.focusSessions;
  $FocusPausesTable get focusPauses => attachedDatabase.focusPauses;
  $ReconciledWidgetEventsTable get reconciledWidgetEvents =>
      attachedDatabase.reconciledWidgetEvents;
  $ActivityRecordsTable get activityRecords => attachedDatabase.activityRecords;
  FocusDaoManager get managers => FocusDaoManager(this);
}

class FocusDaoManager {
  final _$FocusDaoMixin _db;
  FocusDaoManager(this._db);
  $$CategoriesTableTableManager get categories =>
      $$CategoriesTableTableManager(_db.attachedDatabase, _db.categories);
  $$RecurrenceRulesTableTableManager get recurrenceRules =>
      $$RecurrenceRulesTableTableManager(
        _db.attachedDatabase,
        _db.recurrenceRules,
      );
  $$TasksTableTableManager get tasks =>
      $$TasksTableTableManager(_db.attachedDatabase, _db.tasks);
  $$FocusSessionsTableTableManager get focusSessions =>
      $$FocusSessionsTableTableManager(_db.attachedDatabase, _db.focusSessions);
  $$FocusPausesTableTableManager get focusPauses =>
      $$FocusPausesTableTableManager(_db.attachedDatabase, _db.focusPauses);
  $$ReconciledWidgetEventsTableTableManager get reconciledWidgetEvents =>
      $$ReconciledWidgetEventsTableTableManager(
        _db.attachedDatabase,
        _db.reconciledWidgetEvents,
      );
  $$ActivityRecordsTableTableManager get activityRecords =>
      $$ActivityRecordsTableTableManager(
        _db.attachedDatabase,
        _db.activityRecords,
      );
}
