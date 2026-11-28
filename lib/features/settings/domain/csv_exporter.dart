import 'dart:convert';
import 'dart:typed_data';

import '../../../core/database/app_database.dart';
import '../../progress/domain/progress_calculator.dart';

/// RFC 4180 compliant UTF-8 CSV encoder and Flow Mode dataset formatters.
abstract final class CsvExporter {
  static const List<String> tasksHistoryHeaders = <String>[
    'record_type',
    'task_id',
    'occurrence_id',
    'title',
    'description',
    'category',
    'priority',
    'is_recurring',
    'recurrence_type',
    'scheduled_date',
    'due_time',
    'estimated_minutes',
    'status',
    'completed_at_utc',
    'skipped_at_utc',
    'deleted',
    'created_at_utc',
  ];

  static const List<String> focusSessionsHeaders = <String>[
    'session_id',
    'local_date_started',
    'task_id',
    'task_title',
    'category',
    'session_mode',
    'phase',
    'status',
    'started_at_utc',
    'ended_at_utc',
    'target_duration_seconds',
    'focused_duration_seconds',
    'pause_count',
    'paused_duration_seconds',
  ];

  static const List<String> dailySummaryHeaders = <String>[
    'date',
    'completed_tasks_count',
    'completed_one_off_count',
    'completed_recurring_count',
    'focus_sessions_count',
    'focus_duration_seconds',
    'focus_duration_minutes',
    'daily_focus_goal_minutes',
    'goal_met',
  ];

  /// Escapes a single RFC 4180 CSV field.
  static String escapeField(Object? value) {
    final raw = value?.toString() ?? '';
    final needsQuotes = raw.contains(',') ||
        raw.contains('"') ||
        raw.contains('\n') ||
        raw.contains('\r');
    if (!needsQuotes) return raw;
    return '"${raw.replaceAll('"', '""')}"';
  }

  /// Encodes a matrix of rows into a UTF-8 CSV string.
  static String encodeRows(List<List<Object?>> rows) {
    final buffer = StringBuffer();
    for (int i = 0; i < rows.length; i++) {
      final row = rows[i];
      for (int j = 0; j < row.length; j++) {
        if (j > 0) buffer.write(',');
        buffer.write(escapeField(row[j]));
      }
      if (i < rows.length - 1) {
        buffer.write('\n');
      }
    }
    return buffer.toString();
  }

  static Uint8List encodeUtf8(String csv) => Uint8List.fromList(utf8.encode(csv));

  static String _formatUtcIso(int? utcMs) {
    if (utcMs == null) return '';
    return DateTime.fromMillisecondsSinceEpoch(utcMs, isUtc: true)
        .toIso8601String();
  }

  static String _formatMinutesOfDay(int? minutes) {
    if (minutes == null || minutes < 0 || minutes >= 1440) return '';
    final h = (minutes ~/ 60).toString().padLeft(2, '0');
    final m = (minutes % 60).toString().padLeft(2, '0');
    return '$h:$m';
  }

  /// Builds Tasks & Completion History CSV including one-off tasks, recurring
  /// occurrences, unmaterialized recurring parents, and preserved completions.
  static String buildTasksHistoryCsv({
    required List<CategoryRow> categories,
    required List<TaskRow> tasks,
    required List<RecurrenceRuleRow> recurrenceRules,
    required List<TaskOccurrenceRow> occurrences,
  }) {
    final categoryNames = <String, String>{
      for (final c in categories) c.id: c.name,
    };
    final rulesById = <String, RecurrenceRuleRow>{
      for (final r in recurrenceRules) r.id: r,
    };
    final occByTaskId = <String, List<TaskOccurrenceRow>>{};
    for (final occ in occurrences) {
      occByTaskId.putIfAbsent(occ.taskId, () => <TaskOccurrenceRow>[]).add(occ);
    }

    final rows = <List<Object?>>[tasksHistoryHeaders];
    final sortedTasks = List<TaskRow>.from(tasks)
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

    for (final task in sortedTasks) {
      final categoryName =
          task.categoryId != null ? (categoryNames[task.categoryId] ?? '') : '';
      final rule = task.recurrenceRuleId != null
          ? rulesById[task.recurrenceRuleId]
          : null;
      final isRecurring = task.recurrenceRuleId != null;

      if (!isRecurring) {
        rows.add(<Object?>[
          'one_off',
          task.id,
          '',
          task.title,
          task.description,
          categoryName,
          task.priority,
          'false',
          '',
          task.dueDate ?? '',
          _formatMinutesOfDay(task.dueTime),
          task.estimatedMinutes ?? '',
          task.status,
          _formatUtcIso(task.completedAt),
          '',
          task.deletedAt != null ? 'true' : 'false',
          _formatUtcIso(task.createdAt),
        ]);
      } else {
        final taskOccs = List<TaskOccurrenceRow>.from(
          occByTaskId[task.id] ?? const <TaskOccurrenceRow>[],
        )..sort((a, b) => a.scheduledDate.compareTo(b.scheduledDate));

        if (taskOccs.isEmpty) {
          rows.add(<Object?>[
            'recurring_parent_only',
            task.id,
            '',
            task.title,
            task.description,
            categoryName,
            task.priority,
            'true',
            rule?.recurrenceType ?? '',
            rule?.startDate ?? task.dueDate ?? '',
            _formatMinutesOfDay(task.dueTime),
            task.estimatedMinutes ?? '',
            task.status,
            '',
            '',
            task.deletedAt != null ? 'true' : 'false',
            _formatUtcIso(task.createdAt),
          ]);
        } else {
          for (final occ in taskOccs) {
            rows.add(<Object?>[
              'recurring_occurrence',
              task.id,
              occ.id,
              task.title,
              task.description,
              categoryName,
              task.priority,
              'true',
              rule?.recurrenceType ?? '',
              occ.scheduledDate,
              _formatMinutesOfDay(occ.scheduledTime ?? task.dueTime),
              task.estimatedMinutes ?? '',
              occ.status,
              _formatUtcIso(occ.completedAt),
              _formatUtcIso(occ.skippedAt),
              task.deletedAt != null ? 'true' : 'false',
              _formatUtcIso(occ.createdAt),
            ]);
          }
        }
      }
    }

    return encodeRows(rows);
  }

  /// Builds Focus Sessions CSV with linked/snapshot metadata and pause totals.
  static String buildFocusSessionsCsv({
    required List<FocusSessionRow> sessions,
    required List<FocusPauseRow> pauses,
    required List<TaskRow> tasks,
    required List<CategoryRow> categories,
  }) {
    final categoryNames = <String, String>{
      for (final c in categories) c.id: c.name,
    };
    final tasksById = <String, TaskRow>{for (final t in tasks) t.id: t};
    final pausesBySession = <String, List<FocusPauseRow>>{};
    for (final p in pauses) {
      pausesBySession.putIfAbsent(p.sessionId, () => <FocusPauseRow>[]).add(p);
    }

    final sorted = List<FocusSessionRow>.from(sessions)
      ..sort((a, b) => a.startedAt.compareTo(b.startedAt));
    final rows = <List<Object?>>[focusSessionsHeaders];

    for (final s in sorted) {
      final liveTask = s.taskId != null ? tasksById[s.taskId] : null;
      final title = liveTask?.title ?? s.taskTitleSnapshot ?? '';
      final categoryId = liveTask?.categoryId ?? s.categoryIdSnapshot;
      final categoryName =
          categoryId != null ? (categoryNames[categoryId] ?? '') : '';

      final sessionPauses = pausesBySession[s.id] ?? const <FocusPauseRow>[];
      var totalPausedMs = 0;
      for (final p in sessionPauses) {
        final end = p.resumedAt ?? s.endedAt ?? p.pausedAt;
        if (end > p.pausedAt) {
          totalPausedMs += (end - p.pausedAt);
        }
      }

      rows.add(<Object?>[
        s.id,
        s.localDateStarted,
        s.taskId ?? '',
        title,
        categoryName,
        s.sessionMode,
        s.phase,
        s.status,
        _formatUtcIso(s.startedAt),
        _formatUtcIso(s.endedAt),
        s.targetDurationSeconds ?? '',
        s.focusedDurationSeconds,
        sessionPauses.length,
        totalPausedMs ~/ 1000,
      ]);
    }

    return encodeRows(rows);
  }

  /// Builds Daily Productivity Summary CSV aggregated across all dates having
  /// activity records, completed/active focus sessions, or custom daily goals.
  static String buildDailySummaryCsv({
    required List<ActivityRecordRow> activityRecords,
    required List<FocusSessionRow> sessions,
    required List<FocusPauseRow> pauses,
    required List<DailyGoalRow> dailyGoals,
    DateTime? now,
  }) {
    final oneOffByDate = <String, int>{};
    final recurringByDate = <String, int>{};
    final focusSessionCountByDate = <String, int>{};
    final allDates = <String>{};

    for (final a in activityRecords) {
      if (a.activityType == 'task_completed') {
        oneOffByDate[a.localDate] = (oneOffByDate[a.localDate] ?? 0) + 1;
        allDates.add(a.localDate);
      } else if (a.activityType == 'occurrence_completed') {
        recurringByDate[a.localDate] = (recurringByDate[a.localDate] ?? 0) + 1;
        allDates.add(a.localDate);
      }
    }

    final pausesBySession = <String, List<FocusPauseRow>>{};
    for (final p in pauses) {
      pausesBySession.putIfAbsent(p.sessionId, () => <FocusPauseRow>[]).add(p);
    }

    final nonDiscardedFocusSessions = <FocusSessionRow>[];
    for (final s in sessions) {
      if (s.status == 'discarded' || s.phase != 'focus') continue;
      nonDiscardedFocusSessions.add(s);
      focusSessionCountByDate[s.localDateStarted] =
          (focusSessionCountByDate[s.localDateStarted] ?? 0) + 1;
      allDates.add(s.localDateStarted);
    }

    for (final g in dailyGoals) {
      allDates.add(g.date);
    }

    final sortedDates = allDates.toList()..sort();
    final rows = <List<Object?>>[dailySummaryHeaders];
    if (sortedDates.isEmpty) {
      return encodeRows(rows);
    }

    final nowUtcMs = (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    final dailyFocusSec = ProgressCalculator.computeDailyFocusSecondsInRange(
      sessions: nonDiscardedFocusSessions,
      pausesBySession: pausesBySession,
      startDateKey: sortedDates.first,
      endDateKey: sortedDates.last,
      nowUtcMs: nowUtcMs,
    );

    final sortedGoals = List<DailyGoalRow>.from(dailyGoals)
      ..sort((a, b) => a.date.compareTo(b.date));

    for (final dateKey in sortedDates) {
      final oneOffCount = oneOffByDate[dateKey] ?? 0;
      final recurringCount = recurringByDate[dateKey] ?? 0;
      final completedTasks = oneOffCount + recurringCount;
      final focusSec = dailyFocusSec[dateKey] ?? 0;
      final focusMinStr = (focusSec / 60).toStringAsFixed(1);
      final goalMinutes =
          ProgressCalculator.effectiveGoalMinutesForDate(dateKey, sortedGoals);
      final goalMet = focusSec >= goalMinutes * 60;

      rows.add(<Object?>[
        dateKey,
        completedTasks,
        oneOffCount,
        recurringCount,
        focusSessionCountByDate[dateKey] ?? 0,
        focusSec,
        focusMinStr,
        goalMinutes,
        goalMet ? 'true' : 'false',
      ]);
    }

    return encodeRows(rows);
  }
}
