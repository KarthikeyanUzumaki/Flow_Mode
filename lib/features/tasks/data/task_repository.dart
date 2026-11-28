import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../app/constants/app_constants.dart';
import '../../../core/database/app_database.dart';
import '../../../core/database/daos/task_dao.dart';
import '../../../core/database/database_providers.dart';
import '../../../core/models/recurrence_models.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/services/recurrence_engine.dart';
import '../../../core/utils/clock_provider.dart';
import '../../../core/utils/date_time_utils.dart';
import '../domain/task_models.dart';

/// Repository managing tasks, recurring rules, materialized occurrences,
/// overdue/bucket queries, and historical preservation invariants.
class TaskRepository {
  TaskRepository({
    required this._db,
    RecurrenceEngine? recurrenceEngine,
    Uuid? uuid,
    DateTime Function()? nowProvider,
    this.rollingHorizonDays = 90,
    this.reminderHorizonDays = 30,
  })  : _recurrenceEngine = recurrenceEngine ?? const RecurrenceEngine(),
        _uuid = uuid ?? const Uuid(),
        _nowProvider = nowProvider ?? DateTime.now;

  final AppDatabase _db;
  final RecurrenceEngine _recurrenceEngine;
  final Uuid _uuid;
  final DateTime Function() _nowProvider;
  final int rollingHorizonDays;
  final int reminderHorizonDays;
  final Set<String> _lazilyExpandedWindows = <String>{};

  String get _localTodayKey => DateTimeUtils.toLocalDateKey(_nowProvider());
  String get _reminderCutoffDateKey =>
      DateTimeUtils.addCalendarDays(_localTodayKey, reminderHorizonDays);

  static TaskPriority _priorityFromDb(String raw) {
    return TaskPriority.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => throw ArgumentError.value(raw, 'priority'),
    );
  }

  static CategoryItem? _mapCategory(CategoryRow? row) {
    if (row == null) return null;
    return CategoryItem(
      id: row.id,
      name: row.name,
      colour: row.colour,
      isDefault: row.isDefault,
      sortOrder: row.sortOrder,
      createdAtMs: row.createdAt,
    );
  }

  static TaskItem _mapOneOff(OneOffTaskWithCategory row) {
    return TaskItem(
      taskId: row.task.id,
      title: row.task.title,
      description: row.task.description,
      dueDate: row.task.dueDate,
      dueTimeMinutes: row.task.dueTime,
      estimatedMinutes: row.task.estimatedMinutes,
      priority: _priorityFromDb(row.task.priority),
      category: _mapCategory(row.category),
      isRecurring: false,
      oneOffStatus: TaskStatus.fromDb(row.task.status),
      reminderOffsetMinutes: row.task.reminderOffsetMinutes,
      completedAtMs: row.task.completedAt,
      createdAtMs: row.task.createdAt,
      updatedAtMs: row.task.updatedAt,
    );
  }

  static TaskItem _mapOccurrence(OccurrenceWithParent row) {
    RecurrenceRuleSpec? spec;
    if (row.rule != null) {
      spec = RecurrenceRuleSpec.fromDatabase(
        recurrenceType: row.rule!.recurrenceType,
        configurationJson: row.rule!.recurrenceConfiguration,
        startDate: row.rule!.startDate,
        endDate: row.rule!.endDate,
      );
    }

    return TaskItem(
      taskId: row.task.id,
      occurrenceId: row.occurrence.id,
      title: row.task.title,
      description: row.task.description,
      dueDate: row.occurrence.scheduledDate,
      dueTimeMinutes: row.occurrence.scheduledTime,
      estimatedMinutes: row.task.estimatedMinutes,
      priority: _priorityFromDb(row.task.priority),
      category: _mapCategory(row.category),
      isRecurring: true,
      recurrenceRuleId: row.task.recurrenceRuleId,
      recurrenceRule: spec,
      isRecurrenceActive: row.rule?.isActive ?? false,
      occurrenceStatus: OccurrenceStatus.fromDb(row.occurrence.status),
      reminderOffsetMinutes: row.task.reminderOffsetMinutes,
      completedAtMs: row.occurrence.completedAt,
      skippedAtMs: row.occurrence.skippedAt,
      createdAtMs: row.occurrence.createdAt,
      updatedAtMs: row.occurrence.updatedAt,
    );
  }

  void _validateInputs({
    required String title,
    String? dueDate,
    int? dueTimeMinutes,
    int? estimatedMinutes,
  }) {
    if (title.trim().isEmpty) {
      throw ArgumentError('Task title must not be empty.');
    }
    if (dueDate != null) {
      DateTimeUtils.parseLocalDateKey(dueDate);
    }
    if (dueTimeMinutes != null &&
        (dueTimeMinutes < 0 || dueTimeMinutes >= 1440)) {
      throw RangeError.range(dueTimeMinutes, 0, 1439, 'dueTimeMinutes');
    }
    if (estimatedMinutes != null && estimatedMinutes <= 0) {
      throw ArgumentError.value(
        estimatedMinutes,
        'estimatedMinutes',
        'Must be > 0',
      );
    }
  }

  /// Creates a non-recurring task and optional reminder inside a transaction.
  Future<String> createOneOffTask({
    String? taskId,
    required String title,
    String description = '',
    String? dueDate,
    int? dueTimeMinutes,
    int? estimatedMinutes,
    TaskPriority priority = TaskPriority.medium,
    String? categoryId,
    int? reminderOffsetMinutes,
    TaskStatus initialStatus = TaskStatus.todo,
  }) async {
    _validateInputs(
      title: title,
      dueDate: dueDate,
      dueTimeMinutes: dueTimeMinutes,
      estimatedMinutes: estimatedMinutes,
    );
    if (initialStatus == TaskStatus.completed) {
      throw ArgumentError('Create task open then call completeOneOffTask.');
    }

    final resolvedTaskId = taskId ?? _uuid.v4();
    final nowMs = _nowProvider().toUtc().millisecondsSinceEpoch;

    await _db.transaction(() async {
      await _db.taskDao.insertTask(
        TasksCompanion.insert(
          id: resolvedTaskId,
          title: title.trim(),
          description: Value(description.trim()),
          dueDate: Value(dueDate),
          dueTime: Value(dueTimeMinutes),
          estimatedMinutes: Value(estimatedMinutes),
          priority: priority.name,
          categoryId: Value(categoryId),
          status: initialStatus.dbValue,
          reminderOffsetMinutes: Value(reminderOffsetMinutes),
          createdAt: nowMs,
          updatedAt: nowMs,
        ),
      );

      if (dueDate != null && reminderOffsetMinutes != null) {
        await _insertReminderForSchedule(
          taskId: resolvedTaskId,
          title: title.trim(),
          dateKey: dueDate,
          dueTimeMinutes: dueTimeMinutes,
          offsetMinutes: reminderOffsetMinutes,
          nowMs: nowMs,
        );
      }
    });

    return resolvedTaskId;
  }

  /// Creates a recurring task definition and materializes its initial rolling window.
  Future<String> createRecurringTask({
    String? taskId,
    required String title,
    String description = '',
    int? dueTimeMinutes,
    int? estimatedMinutes,
    TaskPriority priority = TaskPriority.medium,
    String? categoryId,
    int? reminderOffsetMinutes,
    required RecurrenceRuleSpec recurrenceRule,
  }) async {
    _validateInputs(
      title: title,
      dueDate: recurrenceRule.startDate,
      dueTimeMinutes: dueTimeMinutes,
      estimatedMinutes: estimatedMinutes,
    );

    final resolvedTaskId = taskId ?? _uuid.v4();
    final ruleId = _uuid.v4();
    final nowMs = _nowProvider().toUtc().millisecondsSinceEpoch;
    final todayKey = _localTodayKey;

    final horizonEnd = DateTimeUtils.maxDateKey(
      DateTimeUtils.addCalendarDays(todayKey, rollingHorizonDays),
      DateTimeUtils.addCalendarDays(recurrenceRule.startDate, rollingHorizonDays),
    );
    final effectiveHorizonEnd = recurrenceRule.endDate == null
        ? horizonEnd
        : DateTimeUtils.minDateKey(recurrenceRule.endDate!, horizonEnd);

    await _db.transaction(() async {
      // Insert with recurrenceRuleId = null first so bidirectional FKs stay valid.
      await _db.taskDao.insertTask(
        TasksCompanion.insert(
          id: resolvedTaskId,
          title: title.trim(),
          description: Value(description.trim()),
          dueDate: Value(recurrenceRule.startDate),
          dueTime: Value(dueTimeMinutes),
          estimatedMinutes: Value(estimatedMinutes),
          priority: priority.name,
          categoryId: Value(categoryId),
          status: TaskStatus.todo.dbValue,
          reminderOffsetMinutes: Value(reminderOffsetMinutes),
          createdAt: nowMs,
          updatedAt: nowMs,
        ),
      );

      await _db.taskDao.insertRecurrenceRule(
        RecurrenceRulesCompanion.insert(
          id: ruleId,
          taskId: resolvedTaskId,
          recurrenceType: recurrenceRule.type.dbValue,
          recurrenceConfiguration: recurrenceRule.toConfigurationJson(),
          startDate: recurrenceRule.startDate,
          endDate: Value(recurrenceRule.endDate),
          materializedUntil: Value(effectiveHorizonEnd),
          isActive: const Value(true),
          createdAt: nowMs,
          updatedAt: nowMs,
        ),
      );

      await _db.taskDao.updateTaskById(
        resolvedTaskId,
        TasksCompanion(
          recurrenceRuleId: Value(ruleId),
          status: Value(RecurringTaskLifecycle.active.dbValue),
          updatedAt: Value(nowMs),
        ),
      );

      await _materializeRuleDates(
        taskId: resolvedTaskId,
        rule: recurrenceRule,
        rangeStart: recurrenceRule.startDate,
        rangeEnd: effectiveHorizonEnd,
        scheduledTime: dueTimeMinutes,
        nowMs: nowMs,
      );

      if (reminderOffsetMinutes != null) {
        await _syncOccurrenceRemindersInWindowTx(
          taskId: resolvedTaskId,
          title: title.trim(),
          reminderOffsetMinutes: reminderOffsetMinutes,
          fromDate: DateTimeUtils.maxDateKey(todayKey, recurrenceRule.startDate),
          toDate: DateTimeUtils.minDateKey(
            effectiveHorizonEnd,
            _reminderCutoffDateKey,
          ),
          nowMs: nowMs,
        );
      }
    });

    return resolvedTaskId;
  }

  Future<void> _materializeRuleDates({
    required String taskId,
    required RecurrenceRuleSpec rule,
    required String rangeStart,
    required String rangeEnd,
    required int? scheduledTime,
    required int nowMs,
  }) async {
    final dates = _recurrenceEngine.generateDatesInRange(
      rule: rule,
      rangeStartDate: rangeStart,
      rangeEndDate: rangeEnd,
    );

    for (final dateKey in dates) {
      await _db.taskDao.insertOccurrenceIgnoreConflict(
        TaskOccurrencesCompanion.insert(
          id: _uuid.v4(),
          taskId: taskId,
          scheduledDate: dateKey,
          scheduledTime: Value(scheduledTime),
          status: OccurrenceStatus.pending.dbValue,
          createdAt: nowMs,
          updatedAt: nowMs,
        ),
      );
    }
  }

  /// Advances rolling 90-day materialization window for active recurring rules.
  Future<void> ensureRollingHorizon() async {
    final todayKey = _localTodayKey;
    final targetHorizon =
        DateTimeUtils.addCalendarDays(todayKey, rollingHorizonDays);
    final reminderCutoff = _reminderCutoffDateKey;
    final nowMs = _nowProvider().toUtc().millisecondsSinceEpoch;

    await _db.transaction(() async {
      final rules = await _db.taskDao.getActiveRecurrenceRules();
      for (final ruleRow in rules) {
        final taskRow = await _db.taskDao.getTaskById(ruleRow.taskId);
        if (taskRow == null || taskRow.deletedAt != null) continue;

        final spec = RecurrenceRuleSpec.fromDatabase(
          recurrenceType: ruleRow.recurrenceType,
          configurationJson: ruleRow.recurrenceConfiguration,
          startDate: ruleRow.startDate,
          endDate: ruleRow.endDate,
        );

        final clippedTarget = spec.endDate == null
            ? targetHorizon
            : DateTimeUtils.minDateKey(spec.endDate!, targetHorizon);

        final currentUntil = ruleRow.materializedUntil;
        if (currentUntil == null ||
            currentUntil.compareTo(clippedTarget) < 0) {
          final rangeStart = currentUntil == null
              ? spec.startDate
              : DateTimeUtils.addCalendarDays(currentUntil, 1);

          if (rangeStart.compareTo(clippedTarget) <= 0) {
            await _materializeRuleDates(
              taskId: taskRow.id,
              rule: spec,
              rangeStart: rangeStart,
              rangeEnd: clippedTarget,
              scheduledTime: taskRow.dueTime,
              nowMs: nowMs,
            );
          }

          await _db.taskDao.updateRecurrenceRuleById(
            ruleRow.id,
            RecurrenceRulesCompanion(
              materializedUntil: Value(clippedTarget),
              updatedAt: Value(nowMs),
            ),
          );
        }

        if (taskRow.reminderOffsetMinutes != null) {
          await _syncOccurrenceRemindersInWindowTx(
            taskId: taskRow.id,
            title: taskRow.title,
            reminderOffsetMinutes: taskRow.reminderOffsetMinutes!,
            fromDate: todayKey,
            toDate: DateTimeUtils.minDateKey(clippedTarget, reminderCutoff),
            nowMs: nowMs,
          );
        }
      }
    });
  }

  /// Lazily materializes recurring occurrences for an arbitrary calendar window
  /// without filling all intermediate years upfront.
  Future<void> ensureOccurrencesForRange({
    required String rangeStartDate,
    required String rangeEndDate,
  }) async {
    DateTimeUtils.parseLocalDateKey(rangeStartDate);
    DateTimeUtils.parseLocalDateKey(rangeEndDate);
    if (rangeEndDate.compareTo(rangeStartDate) < 0) return;

    final nowMs = _nowProvider().toUtc().millisecondsSinceEpoch;
    final todayKey = _localTodayKey;
    final reminderCutoff = _reminderCutoffDateKey;

    await _db.transaction(() async {
      final rules = await _db.taskDao.getActiveRecurrenceRules();
      for (final ruleRow in rules) {
        final taskRow = await _db.taskDao.getTaskById(ruleRow.taskId);
        if (taskRow == null || taskRow.deletedAt != null) continue;

        final spec = RecurrenceRuleSpec.fromDatabase(
          recurrenceType: ruleRow.recurrenceType,
          configurationJson: ruleRow.recurrenceConfiguration,
          startDate: ruleRow.startDate,
          endDate: ruleRow.endDate,
        );

        final materializedUntil = ruleRow.materializedUntil;
        final effectiveStart = materializedUntil == null
            ? rangeStartDate
            : DateTimeUtils.maxDateKey(
                rangeStartDate,
                DateTimeUtils.addCalendarDays(materializedUntil, 1),
              );

        if (effectiveStart.compareTo(rangeEndDate) > 0) continue;

        final cacheKey =
            '${taskRow.id}|${ruleRow.updatedAt}|$effectiveStart..$rangeEndDate';
        if (_lazilyExpandedWindows.contains(cacheKey)) continue;

        await _materializeRuleDates(
          taskId: taskRow.id,
          rule: spec,
          rangeStart: effectiveStart,
          rangeEnd: rangeEndDate,
          scheduledTime: taskRow.dueTime,
          nowMs: nowMs,
        );
        _lazilyExpandedWindows.add(cacheKey);

        if (taskRow.reminderOffsetMinutes != null &&
            effectiveStart.compareTo(reminderCutoff) <= 0) {
          await _syncOccurrenceRemindersInWindowTx(
            taskId: taskRow.id,
            title: taskRow.title,
            reminderOffsetMinutes: taskRow.reminderOffsetMinutes!,
            fromDate: DateTimeUtils.maxDateKey(todayKey, effectiveStart),
            toDate: DateTimeUtils.minDateKey(rangeEndDate, reminderCutoff),
            nowMs: nowMs,
          );
        }
      }
    });
  }

  /// Updates parent task properties; for recurring tasks, updates ONLY future
  /// pending occurrences (`scheduled_date >= localToday`) so history stays intact.
  Future<void> updateTask({
    required String taskId,
    String? title,
    String? description,
    String? dueDate,
    bool clearDueDate = false,
    int? dueTimeMinutes,
    bool clearDueTime = false,
    int? estimatedMinutes,
    bool clearEstimatedMinutes = false,
    TaskPriority? priority,
    String? categoryId,
    bool clearCategory = false,
    int? reminderOffsetMinutes,
    bool clearReminder = false,
  }) async {
    final existing = await _db.taskDao.getTaskById(taskId);
    if (existing == null || existing.deletedAt != null) {
      throw StateError('Task $taskId not found.');
    }

    final nextTitle = title?.trim() ?? existing.title;
    final nextDueDate = clearDueDate ? null : (dueDate ?? existing.dueDate);
    final nextDueTime =
        clearDueTime ? null : (dueTimeMinutes ?? existing.dueTime);
    final nextEstimated = clearEstimatedMinutes
        ? null
        : (estimatedMinutes ?? existing.estimatedMinutes);

    _validateInputs(
      title: nextTitle,
      dueDate: existing.recurrenceRuleId == null ? nextDueDate : null,
      dueTimeMinutes: nextDueTime,
      estimatedMinutes: nextEstimated,
    );

    final nowMs = _nowProvider().toUtc().millisecondsSinceEpoch;
    final todayKey = _localTodayKey;

    await _db.transaction(() async {
      await _db.taskDao.updateTaskById(
        taskId,
        TasksCompanion(
          title: Value(nextTitle),
          description: description != null
              ? Value(description.trim())
              : const Value.absent(),
          dueDate: existing.recurrenceRuleId == null
              ? Value(nextDueDate)
              : const Value.absent(),
          dueTime: Value(nextDueTime),
          estimatedMinutes: Value(nextEstimated),
          priority: priority != null
              ? Value(priority.name)
              : const Value.absent(),
          categoryId: clearCategory
              ? const Value(null)
              : (categoryId != null ? Value(categoryId) : const Value.absent()),
          reminderOffsetMinutes: clearReminder
              ? const Value(null)
              : (reminderOffsetMinutes != null
                  ? Value(reminderOffsetMinutes)
                  : const Value.absent()),
          updatedAt: Value(nowMs),
        ),
      );

      if (existing.recurrenceRuleId != null &&
          (clearDueTime || dueTimeMinutes != null)) {
        await _db.taskDao.updateFuturePendingOccurrencesForTask(
          taskId: taskId,
          fromDate: todayKey,
          companion: TaskOccurrencesCompanion(
            scheduledTime: Value(nextDueTime),
            updatedAt: Value(nowMs),
          ),
        );
      }

      final nextOffset = clearReminder
          ? null
          : (reminderOffsetMinutes ?? existing.reminderOffsetMinutes);

      if (existing.recurrenceRuleId == null) {
        await _db.taskDao.deleteScheduledRemindersForTask(taskId);
        if (nextDueDate != null &&
            nextOffset != null &&
            existing.status != TaskStatus.completed.dbValue &&
            existing.status != TaskStatus.archived.dbValue) {
          await _insertReminderForSchedule(
            taskId: taskId,
            title: nextTitle,
            dateKey: nextDueDate,
            dueTimeMinutes: nextDueTime,
            offsetMinutes: nextOffset,
            nowMs: nowMs,
          );
        }
      } else {
        await _db.taskDao.deleteScheduledRemindersForTask(taskId);
        if (nextOffset != null) {
          await _syncOccurrenceRemindersInWindowTx(
            taskId: taskId,
            title: nextTitle,
            reminderOffsetMinutes: nextOffset,
            fromDate: todayKey,
            toDate: _reminderCutoffDateKey,
            nowMs: nowMs,
          );
        }
      }
    });
  }

  Future<void> changePriority(String taskId, TaskPriority priority) {
    return updateTask(taskId: taskId, priority: priority);
  }

  Future<void> rescheduleOneOffTask(
    String taskId, {
    required String? newDueDate,
    int? newDueTimeMinutes,
    bool clearTime = false,
  }) async {
    final existing = await _db.taskDao.getTaskById(taskId);
    if (existing == null || existing.deletedAt != null) {
      throw StateError('Task $taskId not found.');
    }
    if (existing.recurrenceRuleId != null) {
      throw StateError(
        'Cannot reschedule recurring parent directly; reschedule a specific occurrence.',
      );
    }

    await updateTask(
      taskId: taskId,
      dueDate: newDueDate,
      clearDueDate: newDueDate == null,
      dueTimeMinutes: newDueTimeMinutes,
      clearDueTime: clearTime,
    );
  }

  Future<void> setOneOffTaskStatus(String taskId, TaskStatus status) async {
    if (status == TaskStatus.completed) {
      await completeOneOffTask(taskId);
      return;
    }

    final existing = await _db.taskDao.getTaskById(taskId);
    if (existing == null || existing.deletedAt != null) {
      throw StateError('Task $taskId not found.');
    }
    if (existing.recurrenceRuleId != null) {
      throw StateError(
        'Recurring tasks cannot use parent status; update a TaskOccurrence instead.',
      );
    }

    final nowMs = _nowProvider().toUtc().millisecondsSinceEpoch;
    await _db.transaction(() async {
      await _db.taskDao.updateTaskById(
        taskId,
        TasksCompanion(
          status: Value(status.dbValue),
          completedAt: const Value(null),
          updatedAt: Value(nowMs),
        ),
      );
      await _db.taskDao.deleteActivityRecordFor(
        activityType: 'task_completed',
        relatedRecordId: taskId,
      );
      await _db.taskDao.deleteScheduledRemindersForTask(taskId);
      if (status != TaskStatus.archived &&
          existing.dueDate != null &&
          existing.reminderOffsetMinutes != null) {
        await _insertReminderForSchedule(
          taskId: taskId,
          title: existing.title,
          dateKey: existing.dueDate!,
          dueTimeMinutes: existing.dueTime,
          offsetMinutes: existing.reminderOffsetMinutes!,
          nowMs: nowMs,
        );
      }
    });
  }

  Future<void> completeOneOffTask(
    String taskId, {
    Duration? fixedTimezoneOffset,
  }) async {
    final existing = await _db.taskDao.getTaskById(taskId);
    if (existing == null || existing.deletedAt != null) {
      throw StateError('Task $taskId not found.');
    }
    if (existing.recurrenceRuleId != null) {
      throw StateError(
        'Recurring task must be completed per occurrence via completeOccurrence().',
      );
    }

    final nowUtc = _nowProvider().toUtc();
    final nowMs = nowUtc.millisecondsSinceEpoch;
    final dayInfo = DateTimeUtils.localDateAndOffsetFromUtcMs(
      nowMs,
      fixedOffset: fixedTimezoneOffset,
    );
    final category = existing.categoryId == null
        ? null
        : await _db.categoryDao.getCategoryById(existing.categoryId!);

    await _db.transaction(() async {
      await _db.taskDao.updateTaskById(
        taskId,
        TasksCompanion(
          status: Value(TaskStatus.completed.dbValue),
          completedAt: Value(nowMs),
          updatedAt: Value(nowMs),
        ),
      );
      await _db.taskDao.cancelPendingRemindersForTask(taskId);
      await _db.taskDao.upsertActivityRecordIgnoreConflict(
        ActivityRecordsCompanion.insert(
          id: _uuid.v4(),
          activityType: 'task_completed',
          relatedRecordId: taskId,
          occurredAt: nowMs,
          localDate: dayInfo.localDate,
          utcOffsetMinutes: dayInfo.utcOffsetMinutes,
          durationSeconds: const Value(0),
          metadata: Value(
            jsonEncode(<String, dynamic>{
              'taskId': taskId,
              'title': existing.title,
              'priority': existing.priority,
              'categoryId': existing.categoryId,
              'categoryName': category?.name,
              'isRecurring': false,
            }),
          ),
        ),
      );
    });
  }

  Future<void> completeOccurrence(
    String occurrenceId, {
    Duration? fixedTimezoneOffset,
  }) async {
    final occ = await _db.taskDao.getOccurrenceById(occurrenceId);
    if (occ == null) {
      throw StateError('Occurrence $occurrenceId not found.');
    }
    final parent = await _db.taskDao.getTaskById(occ.taskId);
    if (parent == null || parent.deletedAt != null) {
      throw StateError('Parent task ${occ.taskId} not found.');
    }

    final nowMs = _nowProvider().toUtc().millisecondsSinceEpoch;
    final dayInfo = DateTimeUtils.localDateAndOffsetFromUtcMs(
      nowMs,
      fixedOffset: fixedTimezoneOffset,
    );
    final category = parent.categoryId == null
        ? null
        : await _db.categoryDao.getCategoryById(parent.categoryId!);

    await _db.transaction(() async {
      await _db.taskDao.updateOccurrenceById(
        occurrenceId,
        TaskOccurrencesCompanion(
          status: Value(OccurrenceStatus.completed.dbValue),
          completedAt: Value(nowMs),
          skippedAt: const Value(null),
          updatedAt: Value(nowMs),
        ),
      );
      await _db.taskDao.cancelPendingReminderForOccurrence(occurrenceId);

      await _db.taskDao.upsertActivityRecordIgnoreConflict(
        ActivityRecordsCompanion.insert(
          id: _uuid.v4(),
          activityType: 'occurrence_completed',
          relatedRecordId: occurrenceId,
          occurredAt: nowMs,
          localDate: dayInfo.localDate,
          utcOffsetMinutes: dayInfo.utcOffsetMinutes,
          durationSeconds: const Value(0),
          metadata: Value(
            jsonEncode(<String, dynamic>{
              'taskId': parent.id,
              'occurrenceId': occurrenceId,
              'scheduledDate': occ.scheduledDate,
              'title': parent.title,
              'priority': parent.priority,
              'categoryId': parent.categoryId,
              'categoryName': category?.name,
              'isRecurring': true,
            }),
          ),
        ),
      );
    });
  }

  Future<void> skipOccurrence(String occurrenceId) async {
    final occ = await _db.taskDao.getOccurrenceById(occurrenceId);
    if (occ == null) {
      throw StateError('Occurrence $occurrenceId not found.');
    }
    final nowMs = _nowProvider().toUtc().millisecondsSinceEpoch;

    await _db.transaction(() async {
      await _db.taskDao.updateOccurrenceById(
        occurrenceId,
        TaskOccurrencesCompanion(
          status: Value(OccurrenceStatus.skipped.dbValue),
          skippedAt: Value(nowMs),
          completedAt: const Value(null),
          updatedAt: Value(nowMs),
        ),
      );
      await _db.taskDao.cancelPendingReminderForOccurrence(occurrenceId);
      await _db.taskDao.deleteActivityRecordFor(
        activityType: 'occurrence_completed',
        relatedRecordId: occurrenceId,
      );
    });
  }

  Future<void> reopenOccurrence(
    String occurrenceId, {
    OccurrenceStatus targetStatus = OccurrenceStatus.pending,
  }) async {
    if (targetStatus != OccurrenceStatus.pending &&
        targetStatus != OccurrenceStatus.inProgress) {
      throw ArgumentError('Reopen target must be pending or inProgress.');
    }
    final occ = await _db.taskDao.getOccurrenceById(occurrenceId);
    if (occ == null) {
      throw StateError('Occurrence $occurrenceId not found.');
    }
    final parent = await _db.taskDao.getTaskById(occ.taskId);
    final nowMs = _nowProvider().toUtc().millisecondsSinceEpoch;

    await _db.transaction(() async {
      await _db.taskDao.updateOccurrenceById(
        occurrenceId,
        TaskOccurrencesCompanion(
          status: Value(targetStatus.dbValue),
          completedAt: const Value(null),
          skippedAt: const Value(null),
          updatedAt: Value(nowMs),
        ),
      );
      await _db.taskDao.deleteActivityRecordFor(
        activityType: 'occurrence_completed',
        relatedRecordId: occurrenceId,
      );
      await _db.taskDao.deleteReminderForOccurrence(occurrenceId);
      if (parent != null &&
          parent.deletedAt == null &&
          parent.reminderOffsetMinutes != null &&
          occ.scheduledDate.compareTo(_reminderCutoffDateKey) <= 0) {
        await _insertReminderForSchedule(
          taskId: parent.id,
          occurrenceId: occ.id,
          title: parent.title,
          dateKey: occ.scheduledDate,
          dueTimeMinutes: occ.scheduledTime,
          offsetMinutes: parent.reminderOffsetMinutes!,
          nowMs: nowMs,
        );
      }
    });
  }

  Future<void> rescheduleOccurrence(
    String occurrenceId, {
    required String newDate,
    int? newTimeMinutes,
    bool clearTime = false,
  }) async {
    DateTimeUtils.parseLocalDateKey(newDate);
    if (newTimeMinutes != null &&
        (newTimeMinutes < 0 || newTimeMinutes >= 1440)) {
      throw RangeError.range(newTimeMinutes, 0, 1439, 'newTimeMinutes');
    }

    final occ = await _db.taskDao.getOccurrenceById(occurrenceId);
    if (occ == null) {
      throw StateError('Occurrence $occurrenceId not found.');
    }

    if (occ.scheduledDate != newDate) {
      final existingOnTarget = await _db.taskDao.getOccurrenceByTaskAndDate(
        occ.taskId,
        newDate,
      );
      if (existingOnTarget != null) {
        throw OccurrenceConflictException(occ.taskId, newDate);
      }
    }

    final parent = await _db.taskDao.getTaskById(occ.taskId);
    final nextTime = clearTime ? null : (newTimeMinutes ?? occ.scheduledTime);
    final nowMs = _nowProvider().toUtc().millisecondsSinceEpoch;

    await _db.transaction(() async {
      await _db.taskDao.updateOccurrenceById(
        occurrenceId,
        TaskOccurrencesCompanion(
          scheduledDate: Value(newDate),
          scheduledTime: clearTime
              ? const Value(null)
              : (newTimeMinutes != null
                  ? Value(newTimeMinutes)
                  : const Value.absent()),
          updatedAt: Value(nowMs),
        ),
      );
      await _db.taskDao.deleteReminderForOccurrence(occurrenceId);
      if (parent != null &&
          parent.deletedAt == null &&
          parent.reminderOffsetMinutes != null &&
          (occ.status == OccurrenceStatus.pending.dbValue ||
              occ.status == OccurrenceStatus.inProgress.dbValue)) {
        await _insertReminderForSchedule(
          taskId: parent.id,
          occurrenceId: occurrenceId,
          title: parent.title,
          dateKey: newDate,
          dueTimeMinutes: nextTime,
          offsetMinutes: parent.reminderOffsetMinutes!,
          nowMs: nowMs,
        );
      }
    });
  }

  /// Edits recurrence rule without altering historical completed/skipped occurrences.
  Future<void> updateRecurrenceRule(
    String taskId,
    RecurrenceRuleSpec newRule,
  ) async {
    final task = await _db.taskDao.getTaskById(taskId);
    if (task == null || task.deletedAt != null) {
      throw StateError('Task $taskId not found.');
    }
    if (task.recurrenceRuleId == null) {
      throw StateError('Task $taskId has no recurrence rule.');
    }

    final todayKey = _localTodayKey;
    final nowMs = _nowProvider().toUtc().millisecondsSinceEpoch;
    final horizonEnd = DateTimeUtils.maxDateKey(
      DateTimeUtils.addCalendarDays(todayKey, rollingHorizonDays),
      DateTimeUtils.addCalendarDays(newRule.startDate, rollingHorizonDays),
    );
    final effectiveHorizonEnd = newRule.endDate == null
        ? horizonEnd
        : DateTimeUtils.minDateKey(newRule.endDate!, horizonEnd);
    final materializeFrom = DateTimeUtils.maxDateKey(newRule.startDate, todayKey);
    _lazilyExpandedWindows.removeWhere((k) => k.startsWith('$taskId|'));

    await _db.transaction(() async {
      await _db.taskDao.updateRecurrenceRuleById(
        task.recurrenceRuleId!,
        RecurrenceRulesCompanion(
          recurrenceType: Value(newRule.type.dbValue),
          recurrenceConfiguration: Value(newRule.toConfigurationJson()),
          startDate: Value(newRule.startDate),
          endDate: Value(newRule.endDate),
          materializedUntil: Value(effectiveHorizonEnd),
          isActive: const Value(true),
          updatedAt: Value(nowMs),
        ),
      );

      await _db.taskDao.updateTaskById(
        taskId,
        TasksCompanion(
          status: Value(RecurringTaskLifecycle.active.dbValue),
          updatedAt: Value(nowMs),
        ),
      );

      await _db.taskDao.deleteScheduledRemindersForTask(taskId);
      await _db.taskDao.deleteFuturePendingOccurrences(
        taskId: taskId,
        fromDate: todayKey,
      );

      if (materializeFrom.compareTo(effectiveHorizonEnd) <= 0) {
        await _materializeRuleDates(
          taskId: taskId,
          rule: newRule,
          rangeStart: materializeFrom,
          rangeEnd: effectiveHorizonEnd,
          scheduledTime: task.dueTime,
          nowMs: nowMs,
        );
      }

      if (task.reminderOffsetMinutes != null) {
        await _syncOccurrenceRemindersInWindowTx(
          taskId: taskId,
          title: task.title,
          reminderOffsetMinutes: task.reminderOffsetMinutes!,
          fromDate: todayKey,
          toDate: DateTimeUtils.minDateKey(
            effectiveHorizonEnd,
            _reminderCutoffDateKey,
          ),
          nowMs: nowMs,
        );
      }
    });
  }

  /// Stops future occurrence generation while preserving past completions & skips.
  Future<void> stopFutureRecurrence(String taskId) async {
    final task = await _db.taskDao.getTaskById(taskId);
    if (task == null || task.deletedAt != null) {
      throw StateError('Task $taskId not found.');
    }
    if (task.recurrenceRuleId == null) {
      throw StateError('Task $taskId is not recurring.');
    }

    final todayKey = _localTodayKey;
    final nowMs = _nowProvider().toUtc().millisecondsSinceEpoch;
    _lazilyExpandedWindows.removeWhere((k) => k.startsWith('$taskId|'));

    await _db.transaction(() async {
      await _db.taskDao.updateRecurrenceRuleById(
        task.recurrenceRuleId!,
        RecurrenceRulesCompanion(
          isActive: const Value(false),
          updatedAt: Value(nowMs),
        ),
      );
      await _db.taskDao.updateTaskById(
        taskId,
        TasksCompanion(
          status: Value(RecurringTaskLifecycle.stopped.dbValue),
          updatedAt: Value(nowMs),
        ),
      );
      await _db.taskDao.deleteScheduledRemindersForTask(taskId);
      await _db.taskDao.deleteFuturePendingOccurrences(
        taskId: taskId,
        fromDate: todayKey,
      );
    });
  }

  /// Deletes a task and cleans up its reminders, occurrences, and task
  /// completion activity records so deleted tasks no longer count toward
  /// daily progress or scoreboard metrics. If a historical [FocusSession] links
  /// to [taskId], soft-deletes the parent [Tasks] row to preserve focus logs.
  Future<void> deleteTask(String taskId) async {
    final task = await _db.taskDao.getTaskById(taskId);
    if (task == null || task.deletedAt != null) return;

    final nowMs = _nowProvider().toUtc().millisecondsSinceEpoch;
    _lazilyExpandedWindows.removeWhere((k) => k.startsWith('$taskId|'));

    await _db.transaction(() async {
      await _db.taskDao.deleteAllRemindersForTask(taskId);
      await _db.taskDao.deleteTaskCompletionActivitiesForTask(taskId);
      await _db.taskDao.deleteAllOccurrencesForTask(taskId);

      final hasLinkedSession =
          await _db.taskDao.hasLinkedFocusSession(taskId);
      if (hasLinkedSession) {
        if (task.recurrenceRuleId != null) {
          await _db.taskDao.updateRecurrenceRuleById(
            task.recurrenceRuleId!,
            RecurrenceRulesCompanion(
              isActive: const Value(false),
              updatedAt: Value(nowMs),
            ),
          );
        }
        await _db.taskDao.updateTaskById(
          taskId,
          TasksCompanion(
            status: Value(
              task.recurrenceRuleId != null
                  ? RecurringTaskLifecycle.archived.dbValue
                  : TaskStatus.archived.dbValue,
            ),
            completedAt: const Value(null),
            deletedAt: Value(nowMs),
            updatedAt: Value(nowMs),
          ),
        );
      } else {
        if (task.recurrenceRuleId != null) {
          await _db.taskDao.updateTaskById(
            taskId,
            TasksCompanion(
              recurrenceRuleId: const Value(null),
              status: Value(TaskStatus.todo.dbValue),
              updatedAt: Value(nowMs),
            ),
          );
          await _db.taskDao.deleteRulesForTask(taskId);
        }
        await _db.taskDao.deleteUnworkedTaskRow(taskId);
      }
    });
  }

  /// Deletes all completed non-recurring tasks and cleans up orphaned metadata
  /// while preserving historical linked focus sessions.
  Future<int> clearCompletedTasks() async {
    final rows = await _db.taskDao.getActiveOneOffTasks();
    final completedIds = rows
        .where((r) => r.task.status == TaskStatus.completed.dbValue)
        .map((r) => r.task.id)
        .toList(growable: false);
    for (final id in completedIds) {
      await deleteTask(id);
    }
    return completedIds.length;
  }

  /// Watches all active task items (one-off + materialized occurrences) from SQLite.
  Stream<List<TaskItem>> watchAllTaskItems() {
    return _db
        .customSelect(
          'SELECT 1',
          readsFrom: {
            _db.tasks,
            _db.taskOccurrences,
            _db.recurrenceRules,
            _db.categories,
          },
        )
        .watch()
        .asyncMap((_) => getAllTaskItems());
  }

  Future<List<TaskItem>> getAllTaskItems() async {
    final oneOffs = await _db.taskDao.getActiveOneOffTasks();
    final occurrences = await _db.taskDao.getAllActiveOccurrences();
    return <TaskItem>[
      ...oneOffs.map(_mapOneOff),
      ...occurrences.map(_mapOccurrence),
    ];
  }

  Future<List<TaskItem>> queryTasks(TaskFilter filter) async {
    final all = await getAllTaskItems();
    final todayKey = _localTodayKey;
    final queryLower = filter.searchQuery?.trim().toLowerCase();

    return all.where((item) {
      if (!filter.includeCompleted && item.isCompleted) return false;
      if (!filter.includeSkipped && item.isSkipped) return false;
      if (filter.priority != null && item.priority != filter.priority) {
        return false;
      }
      if (filter.categoryId != null && item.category?.id != filter.categoryId) {
        return false;
      }
      if (filter.dateFrom != null) {
        if (item.dueDate == null ||
            item.dueDate!.compareTo(filter.dateFrom!) < 0) {
          return false;
        }
      }
      if (filter.dateTo != null) {
        if (item.dueDate == null ||
            item.dueDate!.compareTo(filter.dateTo!) > 0) {
          return false;
        }
      }
      if (filter.bucket != null && item.bucketOn(todayKey) != filter.bucket) {
        return false;
      }
      if (queryLower != null && queryLower.isNotEmpty) {
        final inTitle = item.title.toLowerCase().contains(queryLower);
        final inDesc = item.description.toLowerCase().contains(queryLower);
        if (!inTitle && !inDesc) return false;
      }
      return true;
    }).toList();
  }

  Stream<List<TaskItem>> watchPendingOverdueTasks() {
    return watchAllTaskItems().map((items) {
      final todayKey = _localTodayKey;
      return items.where((item) => item.isOverdueOn(todayKey)).toList();
    });
  }

  Stream<List<TaskItem>> watchTodayTasks() {
    return watchAllTaskItems().map((items) {
      final todayKey = _localTodayKey;
      return items
          .where((item) => item.bucketOn(todayKey) == TaskBucket.today)
          .toList();
    });
  }

  Stream<List<TaskItem>> watchTomorrowTasks() {
    return watchAllTaskItems().map((items) {
      final todayKey = _localTodayKey;
      return items
          .where((item) => item.bucketOn(todayKey) == TaskBucket.tomorrow)
          .toList();
    });
  }

  Stream<List<TaskItem>> watchUpcomingTasks() {
    return watchAllTaskItems().map((items) {
      final todayKey = _localTodayKey;
      return items
          .where((item) => item.bucketOn(todayKey) == TaskBucket.upcoming)
          .toList();
    });
  }

  Stream<List<TaskItem>> watchCompletedTasks() {
    return watchAllTaskItems().map((items) {
      final completed = items.where((item) => item.isCompleted).toList();
      completed.sort(
        (a, b) => (b.completedAtMs ?? 0).compareTo(a.completedAtMs ?? 0),
      );
      return completed;
    });
  }

  Future<List<TaskOccurrenceRow>> getOccurrenceHistory(String taskId) {
    return _db.taskDao.getOccurrencesForTask(taskId);
  }

  /// Looks up a single [TaskItem] for deep-linking from a tapped notification.
  Future<TaskItem?> getTaskItemByTarget({
    required String taskId,
    String? occurrenceId,
  }) async {
    final items = await getAllTaskItems();
    if (occurrenceId != null) {
      for (final item in items) {
        if (item.occurrenceId == occurrenceId) return item;
      }
    }
    for (final item in items) {
      if (item.taskId == taskId) return item;
    }
    return null;
  }

  Stream<List<ReminderRow>> watchAllScheduledReminders() {
    return _db.taskDao.watchAllScheduledReminders();
  }

  Future<List<ReminderRow>> getAllScheduledReminders() {
    return _db.taskDao.getAllScheduledReminders();
  }

  /// Recalculates all active scheduled reminders against the current local
  /// timezone (for timezone travel or daylight-saving shifts) so wall-clock
  /// schedules such as "9:00 AM - 10m" preserve their intended local time.
  Future<void> recalculateScheduledRemindersForTimezone({
    String? timezoneName,
  }) async {
    final nowMs = _nowProvider().toUtc().millisecondsSinceEpoch;
    final todayKey = _localTodayKey;
    final items = await getAllTaskItems();
    final byItemKey = <String, TaskItem>{
      for (final item in items) item.itemKey: item,
    };

    await _db.transaction(() async {
      final scheduled = await _db.taskDao.getAllScheduledReminders();
      for (final rem in scheduled) {
        final targetKey = rem.occurrenceId ?? rem.taskId;
        final item = targetKey == null ? null : byItemKey[targetKey];
        if (item == null ||
            !item.isOpen ||
            item.dueDate == null ||
            item.reminderOffsetMinutes == null) {
          if (rem.occurrenceId != null) {
            await _db.taskDao
                .cancelPendingReminderForOccurrence(rem.occurrenceId!);
          } else if (rem.taskId != null) {
            await _db.taskDao.cancelPendingRemindersForTask(rem.taskId!);
          }
          continue;
        }
        if (item.dueDate!.compareTo(todayKey) < 0 &&
            rem.remindAtUtc < nowMs - 24 * 60 * 60 * 1000) {
          continue;
        }
        await _insertReminderForSchedule(
          taskId: item.taskId,
          occurrenceId: item.occurrenceId,
          title: item.title,
          dateKey: item.dueDate!,
          dueTimeMinutes: item.dueTimeMinutes,
          offsetMinutes: item.reminderOffsetMinutes!,
          nowMs: nowMs,
          timezoneName: timezoneName,
        );
      }
    });
  }

  Future<void> _syncOccurrenceRemindersInWindowTx({
    required String taskId,
    required String title,
    required int reminderOffsetMinutes,
    required String fromDate,
    required String toDate,
    required int nowMs,
  }) async {
    if (toDate.compareTo(fromDate) < 0) return;
    final occurrences = await _db.taskDao.getOccurrencesForTask(taskId);
    for (final occ in occurrences) {
      final isOpen = occ.status == OccurrenceStatus.pending.dbValue ||
          occ.status == OccurrenceStatus.inProgress.dbValue;
      if (!isOpen) continue;
      if (occ.scheduledDate.compareTo(fromDate) < 0 ||
          occ.scheduledDate.compareTo(toDate) > 0) {
        continue;
      }
      await _insertReminderForSchedule(
        taskId: taskId,
        occurrenceId: occ.id,
        title: title,
        dateKey: occ.scheduledDate,
        dueTimeMinutes: occ.scheduledTime,
        offsetMinutes: reminderOffsetMinutes,
        nowMs: nowMs,
      );
    }
  }

  Future<int> _allocateNotificationIdTx({
    required String key,
    required String taskId,
    String? occurrenceId,
  }) async {
    var candidate = computeDeterministicNotificationId(key);
    while (true) {
      final existing = await _db.taskDao.getReminderByNotificationId(candidate);
      if (existing == null ||
          (existing.taskId == taskId && existing.occurrenceId == occurrenceId)) {
        return candidate;
      }
      candidate = (candidate % 0x7ffffffe) + 1;
    }
  }

  Future<void> _insertReminderForSchedule({
    required String taskId,
    String? occurrenceId,
    required String title,
    required String dateKey,
    required int? dueTimeMinutes,
    required int offsetMinutes,
    required int nowMs,
    String? timezoneName,
  }) async {
    final location = timezoneName != null
        ? ReminderScheduleCalculator.resolveLocation(timezoneName)
        : null;
    final computed = ReminderScheduleCalculator.computeTrigger(
      dateKey: dateKey,
      dueTimeMinutes: dueTimeMinutes,
      offsetMinutes: offsetMinutes,
      location: location,
    );

    final deterministicKey =
        occurrenceId != null ? 'occurrence:$occurrenceId' : 'task:$taskId';
    final existingRow = occurrenceId != null
        ? await _db.taskDao.getReminderForOccurrence(occurrenceId)
        : await _db.taskDao.getReminderForOneOffTask(taskId);

    final notifId = await _allocateNotificationIdTx(
      key: deterministicKey,
      taskId: taskId,
      occurrenceId: occurrenceId,
    );

    await _db.taskDao.upsertReminderByTarget(
      RemindersCompanion(
        id: Value(existingRow?.id ?? _uuid.v4()),
        taskId: Value(taskId),
        occurrenceId: Value(occurrenceId),
        title: Value(title),
        remindAtUtc: Value(computed.remindAtUtcMs),
        localDate: Value(computed.localDate),
        remindTimeMinutes: Value(computed.remindTimeMinutes),
        notificationId: Value(notifId),
        status: const Value('scheduled'),
        createdAt: Value(existingRow?.createdAt ?? nowMs),
      ),
    );
  }
}

final taskRepositoryProvider = Provider<TaskRepository>((ref) {
  return TaskRepository(
    db: ref.watch(appDatabaseProvider),
    nowProvider: ref.watch(nowProvider),
  );
});
