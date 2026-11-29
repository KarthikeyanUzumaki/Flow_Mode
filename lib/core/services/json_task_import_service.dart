import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/constants/app_constants.dart';
import '../../features/tasks/data/task_repository.dart';
import '../../features/tasks/domain/task_models.dart';
import '../database/app_database.dart';
import '../database/database_providers.dart';
import '../models/recurrence_models.dart';
import '../utils/clock_provider.dart';
import '../utils/date_time_utils.dart';
import 'reminder_sync_coordinator.dart';
import 'scoreboard_sync_service.dart';

/// Ready-to-copy sample batch JSON payload for Flow Mode offline import.
const String kJsonTaskImportTemplate = '''[
  {
    "title": "Write STM32 GPIO register bitmask driver",
    "priority": "high",
    "category": "study",
    "dueDate": "today",
    "time": "19:30",
    "recurrence": "daily",
    "notes": "Direct BSRR and MODER register config"
  }
]''';

/// Parsed & validated representation of a single task from JSON input.
@immutable
class ParsedJsonTaskItem {
  const ParsedJsonTaskItem({
    required this.title,
    required this.priority,
    required this.categoryKey,
    required this.categoryId,
    required this.dueDate,
    this.dueTimeMinutes,
    this.recurrenceRule,
    this.recurrenceTag,
    required this.notes,
  });

  final String title;
  final TaskPriority priority;
  final String categoryKey;
  final String categoryId;
  final String dueDate;
  final int? dueTimeMinutes;
  final RecurrenceRuleSpec? recurrenceRule;
  final String? recurrenceTag;
  final String notes;
}

/// Live preview produced before importing JSON tasks.
@immutable
class JsonTaskPreview {
  const JsonTaskPreview({
    required this.validTasks,
    required this.errors,
    required this.totalItems,
  });

  final List<ParsedJsonTaskItem> validTasks;
  final List<String> errors;
  final int totalItems;

  int get validCount => validTasks.length;
  int get skippedCount => errors.length;
  bool get hasValidTasks => validTasks.isNotEmpty;
}

/// Final outcome returned after importing JSON tasks locally & syncing remotely.
@immutable
class JsonImportResult {
  const JsonImportResult({
    required this.importedCount,
    required this.skippedCount,
    required this.errors,
    this.importedTaskIds = const <String>[],
  });

  final int importedCount;
  final int skippedCount;
  final List<String> errors;
  final List<String> importedTaskIds;
}

final jsonTaskImportServiceProvider = Provider<JsonTaskImportService>((ref) {
  return JsonTaskImportService(
    db: ref.watch(appDatabaseProvider),
    taskRepository: ref.watch(taskRepositoryProvider),
    reminderSyncCoordinator: ref.watch(reminderSyncCoordinatorProvider),
    scoreboardSyncService: ref.watch(scoreboardSyncServiceProvider),
    nowProvider: ref.watch(nowProvider),
  );
});

/// Offline JSON task batch parser & importer writing to the active account's
/// Drift database and syncing joined squads when signed in.
class JsonTaskImportService {
  JsonTaskImportService({
    required this._db,
    required this._taskRepository,
    required this._reminderSyncCoordinator,
    required this._scoreboardSyncService,
    DateTime Function()? nowProvider,
  }) : _now = nowProvider ?? DateTime.now;

  static const Map<String, String> _categoryMap = <String, String>{
    'study': 'cat_study',
    'work': 'cat_work',
    'personal': 'cat_personal',
    'fitness': 'cat_fitness',
    'health': 'cat_health',
    'other': 'cat_other',
  };

  static const Map<int, String> _weekdayCodeByIso = <int, String>{
    DateTime.monday: 'mon',
    DateTime.tuesday: 'tue',
    DateTime.wednesday: 'wed',
    DateTime.thursday: 'thu',
    DateTime.friday: 'fri',
    DateTime.saturday: 'sat',
    DateTime.sunday: 'sun',
  };

  final AppDatabase _db;
  final TaskRepository _taskRepository;
  final ReminderSyncCoordinator _reminderSyncCoordinator;
  final ScoreboardSyncService _scoreboardSyncService;
  final DateTime Function() _now;

  /// Validates and parses either a single JSON object `{...}` or an array
  /// `[{...}, ...]` without performing database writes.
  static JsonTaskPreview parseJson(
    String rawJson, {
    DateTime? now,
  }) {
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty) {
      return const JsonTaskPreview(
        validTasks: <ParsedJsonTaskItem>[],
        errors: <String>['Paste a JSON task object or array to import.'],
        totalItems: 0,
      );
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } on FormatException catch (e) {
      return JsonTaskPreview(
        validTasks: const <ParsedJsonTaskItem>[],
        errors: <String>['Invalid JSON syntax: ${e.message}'],
        totalItems: 0,
      );
    }

    final List<Object?> items;
    if (decoded is Map) {
      items = <Object?>[decoded];
    } else if (decoded is List) {
      if (decoded.isEmpty) {
        return const JsonTaskPreview(
          validTasks: <ParsedJsonTaskItem>[],
          errors: <String>['JSON array is empty.'],
          totalItems: 0,
        );
      }
      items = decoded;
    } else {
      return const JsonTaskPreview(
        validTasks: <ParsedJsonTaskItem>[],
        errors: <String>[
          'Expected a JSON object {...} or array of objects [{...}].',
        ],
        totalItems: 0,
      );
    }

    final referenceNow = now ?? DateTime.now();
    final todayKey = DateTimeUtils.toLocalDateKey(referenceNow);
    final tomorrowKey = DateTimeUtils.addCalendarDays(todayKey, 1);

    final valid = <ParsedJsonTaskItem>[];
    final errors = <String>[];

    for (var i = 0; i < items.length; i++) {
      final itemNumber = i + 1;
      final raw = items[i];
      if (raw is! Map) {
        errors.add('Item #$itemNumber: Expected a JSON object.');
        continue;
      }

      final map = Map<String, dynamic>.from(raw);
      final parsed = _parseSingleObject(
        map,
        itemNumber: itemNumber,
        todayKey: todayKey,
        tomorrowKey: tomorrowKey,
        errors: errors,
      );
      if (parsed != null) {
        valid.add(parsed);
      }
    }

    return JsonTaskPreview(
      validTasks: List<ParsedJsonTaskItem>.unmodifiable(valid),
      errors: List<String>.unmodifiable(errors),
      totalItems: items.length,
    );
  }

  static ParsedJsonTaskItem? _parseSingleObject(
    Map<String, dynamic> map, {
    required int itemNumber,
    required String todayKey,
    required String tomorrowKey,
    required List<String> errors,
  }) {
    final rawTitle = map['title'];
    if (rawTitle is! String || rawTitle.trim().isEmpty) {
      errors.add("Item #$itemNumber: Missing or empty required 'title'.");
      return null;
    }
    final title = rawTitle.trim();

    // priority (optional String, default "medium")
    final rawPriority = map['priority'];
    var priority = TaskPriority.medium;
    if (rawPriority != null) {
      if (rawPriority is! String) {
        errors.add("Item #$itemNumber: 'priority' must be a string.");
        return null;
      }
      final cleanedPriority = _stripLeadingHash(rawPriority.trim()).toLowerCase();
      if (cleanedPriority.isNotEmpty) {
        switch (cleanedPriority) {
          case 'high':
            priority = TaskPriority.high;
          case 'medium':
            priority = TaskPriority.medium;
          case 'low':
            priority = TaskPriority.low;
          default:
            errors.add(
              "Item #$itemNumber: Invalid priority '$rawPriority' (use high, medium, or low).",
            );
            return null;
        }
      }
    }

    // category (optional String, default "personal")
    final rawCategory = map['category'];
    var categoryKey = 'personal';
    var categoryId = _categoryMap['personal']!;
    if (rawCategory != null) {
      if (rawCategory is! String) {
        errors.add("Item #$itemNumber: 'category' must be a string.");
        return null;
      }
      final cleanedCategory =
          _stripLeadingHash(rawCategory.trim()).toLowerCase();
      if (cleanedCategory.isNotEmpty) {
        final mappedId = _categoryMap[cleanedCategory];
        if (mappedId == null) {
          errors.add(
            "Item #$itemNumber: Unknown category '$rawCategory' (use study, work, or personal).",
          );
          return null;
        }
        categoryKey = cleanedCategory;
        categoryId = mappedId;
      }
    }

    // dueDate (optional String, default today; supports YYYY-MM-DD, "today", "tomorrow")
    final rawDueDate = map['dueDate'];
    var dueDate = todayKey;
    if (rawDueDate != null) {
      if (rawDueDate is! String) {
        errors.add("Item #$itemNumber: 'dueDate' must be a string.");
        return null;
      }
      final cleanedDue = rawDueDate.trim();
      if (cleanedDue.isNotEmpty) {
        final lowerDue = cleanedDue.toLowerCase();
        if (lowerDue == 'today') {
          dueDate = todayKey;
        } else if (lowerDue == 'tomorrow') {
          dueDate = tomorrowKey;
        } else {
          final parsedDate = _parseStrictDateKey(cleanedDue);
          if (parsedDate == null) {
            errors.add(
              "Item #$itemNumber: Invalid dueDate '$cleanedDue' (use YYYY-MM-DD, today, or tomorrow).",
            );
            return null;
          }
          dueDate = parsedDate;
        }
      }
    }

    // time (optional String, e.g. "19:30")
    final rawTime = map['time'];
    int? dueTimeMinutes;
    if (rawTime != null) {
      if (rawTime is! String) {
        errors.add("Item #$itemNumber: 'time' must be a string.");
        return null;
      }
      final cleanedTime = rawTime.trim().replaceFirst(RegExp(r'^@+'), '');
      if (cleanedTime.isNotEmpty) {
        dueTimeMinutes = _parse24HourTime(cleanedTime);
        if (dueTimeMinutes == null) {
          errors.add(
            "Item #$itemNumber: Invalid time '$rawTime' (expected HH:mm 24-hour format).",
          );
          return null;
        }
      }
    }

    // recurrence (optional String, supports "daily", "weekly", "days:mon,wed,fri")
    final rawRecurrence = map['recurrence'];
    RecurrenceRuleSpec? recurrenceRule;
    String? recurrenceTag;
    if (rawRecurrence != null) {
      if (rawRecurrence is! String) {
        errors.add("Item #$itemNumber: 'recurrence' must be a string.");
        return null;
      }
      final cleanedRec =
          rawRecurrence.trim().replaceFirst(RegExp(r'^@+'), '').toLowerCase();
      if (cleanedRec.isNotEmpty) {
        if (cleanedRec == 'daily') {
          recurrenceRule = RecurrenceRuleSpec(
            type: RecurrenceType.daily,
            startDate: dueDate,
          );
          recurrenceTag = '@daily';
        } else if (cleanedRec == 'weekly') {
          recurrenceRule = RecurrenceRuleSpec(
            type: RecurrenceType.weekly,
            startDate: dueDate,
            weekdays: <int>{DateTimeUtils.isoWeekday(dueDate)},
          );
          recurrenceTag = '@weekly';
        } else if (cleanedRec.startsWith('days:')) {
          final daysRaw = cleanedRec.substring('days:'.length);
          final parsedDays = _parseWeekdays(daysRaw);
          if (parsedDays.isEmpty) {
            errors.add(
              "Item #$itemNumber: Invalid weekday list in recurrence '$rawRecurrence' (e.g. days:mon,wed,fri).",
            );
            return null;
          }
          recurrenceRule = RecurrenceRuleSpec(
            type: RecurrenceType.weekly,
            startDate: dueDate,
            weekdays: parsedDays,
          );
          final sortedCodes = parsedDays.toList()..sort();
          final tags = sortedCodes
              .map((d) => _weekdayCodeByIso[d])
              .whereType<String>()
              .join(',');
          recurrenceTag = '@days:$tags';
        } else {
          errors.add(
            "Item #$itemNumber: Invalid recurrence '$rawRecurrence' (use daily, weekly, or days:mon,wed,fri).",
          );
          return null;
        }
      }
    }

    // notes (optional String, default "")
    final rawNotes = map['notes'];
    var notes = '';
    if (rawNotes != null) {
      if (rawNotes is! String) {
        errors.add("Item #$itemNumber: 'notes' must be a string.");
        return null;
      }
      notes = rawNotes.trim();
    }

    return ParsedJsonTaskItem(
      title: title,
      priority: priority,
      categoryKey: categoryKey,
      categoryId: categoryId,
      dueDate: dueDate,
      dueTimeMinutes: dueTimeMinutes,
      recurrenceRule: recurrenceRule,
      recurrenceTag: recurrenceTag,
      notes: notes,
    );
  }

  static String _stripLeadingHash(String value) =>
      value.replaceFirst(RegExp(r'^#+'), '').trim();

  static String? _parseStrictDateKey(String input) {
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(input);
    if (match == null) return null;
    final y = int.parse(match.group(1)!);
    final m = int.parse(match.group(2)!);
    final d = int.parse(match.group(3)!);
    final dt = DateTime(y, m, d);
    if (dt.year != y || dt.month != m || dt.day != d) return null;
    return DateTimeUtils.formatDateParts(y, m, d);
  }

  static int? _parse24HourTime(String input) {
    final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(input);
    if (match == null) return null;
    final h = int.tryParse(match.group(1)!);
    final m = int.tryParse(match.group(2)!);
    if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) {
      return null;
    }
    return h * 60 + m;
  }

  static Set<int> _parseWeekdays(String raw) {
    final days = <int>{};
    final tokens = raw.split(RegExp(r'[,\s]+'));
    for (final rawToken in tokens) {
      final token = rawToken.trim().toLowerCase();
      if (token.isEmpty) continue;
      if (token.startsWith('mon')) {
        days.add(DateTime.monday);
      } else if (token.startsWith('tue')) {
        days.add(DateTime.tuesday);
      } else if (token.startsWith('wed')) {
        days.add(DateTime.wednesday);
      } else if (token.startsWith('thu')) {
        days.add(DateTime.thursday);
      } else if (token.startsWith('fri')) {
        days.add(DateTime.friday);
      } else if (token.startsWith('sat')) {
        days.add(DateTime.saturday);
      } else if (token.startsWith('sun')) {
        days.add(DateTime.sunday);
      } else {
        return <int>{};
      }
    }
    return days;
  }

  /// Validates [rawJson], inserts valid tasks into the active account's Drift
  /// database, refreshes reminders + joined squads, and pushes to Google Tasks
  /// when signed in.
  Future<JsonImportResult> importJson(String rawJson) async {
    final preview = parseJson(rawJson, now: _now());
    if (preview.validTasks.isEmpty) {
      return JsonImportResult(
        importedCount: 0,
        skippedCount: preview.skippedCount,
        errors: preview.errors,
      );
    }

    final categories = await _db.categoryDao.getAllCategories();
    final validCategoryIds = categories.map((c) => c.id).toSet();
    final fallbackCategoryId = categories.any((c) => c.id == 'cat_personal')
        ? 'cat_personal'
        : (categories.isNotEmpty ? categories.first.id : null);

    final importedIds = <String>[];
    final errors = List<String>.from(preview.errors);
    var skipped = preview.skippedCount;

    for (final item in preview.validTasks) {
      try {
        final resolvedCategoryId = validCategoryIds.contains(item.categoryId)
            ? item.categoryId
            : fallbackCategoryId;

        final String taskId;
        if (item.recurrenceRule != null) {
          taskId = await _taskRepository.createRecurringTask(
            title: item.title,
            description: item.notes,
            dueTimeMinutes: item.dueTimeMinutes,
            priority: item.priority,
            categoryId: resolvedCategoryId,
            recurrenceRule: item.recurrenceRule!,
          );
        } else {
          taskId = await _taskRepository.createOneOffTask(
            title: item.title,
            description: item.notes,
            dueDate: item.dueDate,
            dueTimeMinutes: item.dueTimeMinutes,
            priority: item.priority,
            categoryId: resolvedCategoryId,
            initialStatus: TaskStatus.todo,
          );
        }
        importedIds.add(taskId);
      } catch (e) {
        debugPrint('JSON task insert failed for "${item.title}": $e');
        skipped++;
        errors.add('Failed to save "${item.title}": $e');
      }
    }

    if (importedIds.isNotEmpty) {
      await _reminderSyncCoordinator.syncNow();
      await _scoreboardSyncService.syncStatsToAllJoinedSquads();
    }

    return JsonImportResult(
      importedCount: importedIds.length,
      skippedCount: skipped,
      errors: List<String>.unmodifiable(errors),
      importedTaskIds: List<String>.unmodifiable(importedIds),
    );
  }
}
