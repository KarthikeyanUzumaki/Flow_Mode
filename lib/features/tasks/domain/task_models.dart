import 'package:flutter/foundation.dart';

import '../../../app/constants/app_constants.dart';
import '../../../core/models/recurrence_models.dart';
import '../../../core/utils/date_time_utils.dart';

enum TaskStatus {
  todo('todo'),
  inProgress('in_progress'),
  completed('completed'),
  archived('archived');

  const TaskStatus(this.dbValue);
  final String dbValue;

  static TaskStatus fromDb(String value) {
    return TaskStatus.values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () => throw ArgumentError.value(value, 'taskStatus'),
    );
  }
}

enum RecurringTaskLifecycle {
  active('active'),
  stopped('stopped'),
  archived('archived');

  const RecurringTaskLifecycle(this.dbValue);
  final String dbValue;

  static RecurringTaskLifecycle fromDb(String value) {
    return RecurringTaskLifecycle.values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () => throw ArgumentError.value(value, 'recurringLifecycle'),
    );
  }
}

enum OccurrenceStatus {
  pending('pending'),
  inProgress('in_progress'),
  completed('completed'),
  skipped('skipped');

  const OccurrenceStatus(this.dbValue);
  final String dbValue;

  static OccurrenceStatus fromDb(String value) {
    return OccurrenceStatus.values.firstWhere(
      (e) => e.dbValue == value,
      orElse: () => throw ArgumentError.value(value, 'occurrenceStatus'),
    );
  }
}

enum TaskBucket {
  pending,
  today,
  tomorrow,
  upcoming,
  unscheduled,
  completed,
  skipped,
  archived,
}

@immutable
class CategoryItem {
  const CategoryItem({
    required this.id,
    required this.name,
    required this.colour,
    required this.isDefault,
    required this.sortOrder,
    required this.createdAtMs,
  });

  final String id;
  final String name;
  final int colour;
  final bool isDefault;
  final int sortOrder;
  final int createdAtMs;
}

/// Unified domain projection representing either a one-off task
/// or a single materialized recurring [TaskOccurrence].
@immutable
class TaskItem {
  const TaskItem({
    required this.taskId,
    this.occurrenceId,
    required this.title,
    required this.description,
    this.dueDate,
    this.dueTimeMinutes,
    this.estimatedMinutes,
    required this.priority,
    this.category,
    required this.isRecurring,
    this.recurrenceRuleId,
    this.recurrenceRule,
    this.isRecurrenceActive = false,
    this.oneOffStatus,
    this.occurrenceStatus,
    this.reminderOffsetMinutes,
    this.completedAtMs,
    this.skippedAtMs,
    required this.createdAtMs,
    required this.updatedAtMs,
  });

  final String taskId;
  final String? occurrenceId;
  final String title;
  final String description;
  final String? dueDate;
  final int? dueTimeMinutes;
  final int? estimatedMinutes;
  final TaskPriority priority;
  final CategoryItem? category;
  final bool isRecurring;
  final String? recurrenceRuleId;
  final RecurrenceRuleSpec? recurrenceRule;
  final bool isRecurrenceActive;
  final TaskStatus? oneOffStatus;
  final OccurrenceStatus? occurrenceStatus;
  final int? reminderOffsetMinutes;
  final int? completedAtMs;
  final int? skippedAtMs;
  final int createdAtMs;
  final int updatedAtMs;

  String get itemKey => occurrenceId ?? taskId;

  bool get isCompleted => isRecurring
      ? occurrenceStatus == OccurrenceStatus.completed
      : oneOffStatus == TaskStatus.completed;

  bool get isSkipped =>
      isRecurring && occurrenceStatus == OccurrenceStatus.skipped;

  bool get isInProgress => isRecurring
      ? occurrenceStatus == OccurrenceStatus.inProgress
      : oneOffStatus == TaskStatus.inProgress;

  bool get isOpen => isRecurring
      ? occurrenceStatus == OccurrenceStatus.pending ||
          occurrenceStatus == OccurrenceStatus.inProgress
      : oneOffStatus == TaskStatus.todo ||
          oneOffStatus == TaskStatus.inProgress;

  bool isOverdueOn(String localTodayKey) {
    if (!isOpen || dueDate == null) return false;
    return dueDate!.compareTo(localTodayKey) < 0;
  }

  TaskBucket bucketOn(String localTodayKey) {
    if (isCompleted) return TaskBucket.completed;
    if (isSkipped) return TaskBucket.skipped;
    if (!isRecurring && oneOffStatus == TaskStatus.archived) {
      return TaskBucket.archived;
    }
    if (dueDate == null) return TaskBucket.unscheduled;
    final cmpToday = dueDate!.compareTo(localTodayKey);
    if (cmpToday < 0) return TaskBucket.pending;
    if (cmpToday == 0) return TaskBucket.today;
    final tomorrowKey = DateTimeUtils.addCalendarDays(localTodayKey, 1);
    if (dueDate == tomorrowKey) return TaskBucket.tomorrow;
    return TaskBucket.upcoming;
  }
}

@immutable
class TaskFilter {
  const TaskFilter({
    this.priority,
    this.categoryId,
    this.dateFrom,
    this.dateTo,
    this.bucket,
    this.includeCompleted = true,
    this.includeSkipped = false,
    this.searchQuery,
  });

  final TaskPriority? priority;
  final String? categoryId;
  final String? dateFrom;
  final String? dateTo;
  final TaskBucket? bucket;
  final bool includeCompleted;
  final bool includeSkipped;
  final String? searchQuery;
}

class DuplicateCategoryException implements Exception {
  DuplicateCategoryException(this.name);
  final String name;

  @override
  String toString() => 'Category "$name" already exists.';
}

class OccurrenceConflictException implements Exception {
  OccurrenceConflictException(this.taskId, this.scheduledDate);
  final String taskId;
  final String scheduledDate;

  @override
  String toString() =>
      'Task $taskId already has an occurrence scheduled for $scheduledDate.';
}
