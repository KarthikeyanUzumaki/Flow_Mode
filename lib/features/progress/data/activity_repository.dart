import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_providers.dart';

enum ActivityType {
  taskCompleted('task_completed'),
  occurrenceCompleted('occurrence_completed'),
  focusCompleted('focus_completed');

  const ActivityType(this.dbValue);
  final String dbValue;

  static ActivityType fromDb(String value) {
    return ActivityType.values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () => throw ArgumentError.value(value, 'activityType'),
    );
  }
}

@immutable
class ActivityRecordItem {
  const ActivityRecordItem({
    required this.id,
    required this.type,
    required this.relatedRecordId,
    required this.occurredAtMs,
    required this.localDate,
    required this.utcOffsetMinutes,
    required this.durationSeconds,
    required this.metadataJson,
  });

  final String id;
  final ActivityType type;
  final String relatedRecordId;
  final int occurredAtMs;
  final String localDate;
  final int utcOffsetMinutes;
  final int durationSeconds;
  final String metadataJson;
}

class ActivityRepository {
  ActivityRepository({required this._db});

  final AppDatabase _db;

  Stream<List<ActivityRecordItem>> watchActivityInRange({
    required String startDate,
    required String endDate,
  }) {
    return _db.activityDao
        .watchActivityRecordsInRange(startDate, endDate)
        .map((rows) => rows.map(_mapRow).toList());
  }

  Future<List<ActivityRecordItem>> getActivityInRange({
    required String startDate,
    required String endDate,
  }) async {
    final rows = await _db.activityDao.getActivityRecordsInRange(
      startDate,
      endDate,
    );
    return rows.map(_mapRow).toList();
  }

  Future<List<ActivityRecordItem>> getAllActivityRecords() async {
    final rows = await _db.activityDao.getAllActivityRecords();
    return rows.map(_mapRow).toList();
  }

  static ActivityRecordItem _mapRow(ActivityRecordRow row) {
    return ActivityRecordItem(
      id: row.id,
      type: ActivityType.fromDb(row.activityType),
      relatedRecordId: row.relatedRecordId,
      occurredAtMs: row.occurredAt,
      localDate: row.localDate,
      utcOffsetMinutes: row.utcOffsetMinutes,
      durationSeconds: row.durationSeconds,
      metadataJson: row.metadata,
    );
  }
}

final activityRepositoryProvider = Provider<ActivityRepository>((ref) {
  return ActivityRepository(db: ref.watch(appDatabaseProvider));
});
