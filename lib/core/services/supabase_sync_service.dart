import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app/constants/app_constants.dart';
import '../../features/tasks/data/task_repository.dart';
import '../../features/tasks/domain/task_models.dart';
import '../config/supabase_config.dart';
import '../database/app_database.dart';
import '../database/database_providers.dart';
import '../utils/clock_provider.dart';
import '../utils/date_time_utils.dart';
import 'reminder_sync_coordinator.dart';

/// Abstraction over the remote `incoming_tasks` table for testability.
abstract interface class IncomingTaskRemoteClient {
  Future<List<Map<String, dynamic>>> fetchUnsyncedTasks();
  Future<void> markTaskSynced(String remoteId);
}

class SupabaseIncomingTaskRemoteClient implements IncomingTaskRemoteClient {
  const SupabaseIncomingTaskRemoteClient(this._client);

  final SupabaseClient _client;

  @override
  Future<List<Map<String, dynamic>>> fetchUnsyncedTasks() async {
    final response = await _client
        .from('incoming_tasks')
        .select()
        .eq('synced', false)
        .order('created_at', ascending: true);
    return List<Map<String, dynamic>>.from(
      (response as List<dynamic>).map(
        (row) => Map<String, dynamic>.from(row as Map),
      ),
    );
  }

  @override
  Future<void> markTaskSynced(String remoteId) async {
    await _client
        .from('incoming_tasks')
        .update(<String, dynamic>{'synced': true})
        .eq('id', remoteId);
  }
}

/// One-way cloud inbox sync bridge pulling unsynced rows from Supabase
/// `incoming_tasks` into the local Drift `Tasks` database without ever blocking
/// offline operation.
class SupabaseSyncService {
  SupabaseSyncService({
    required this.db,
    required this.taskRepository,
    required this.reminderSyncCoordinator,
    IncomingTaskRemoteClient? remoteClient,
    DateTime Function()? nowProvider,
    this.autoSyncCooldown = const Duration(seconds: 20),
  })  : _remoteClientOverride = remoteClient,
        _nowProvider = nowProvider ?? DateTime.now;

  final AppDatabase db;
  final TaskRepository taskRepository;
  final ReminderSyncCoordinator reminderSyncCoordinator;
  final IncomingTaskRemoteClient? _remoteClientOverride;
  final DateTime Function() _nowProvider;
  final Duration autoSyncCooldown;

  Future<int>? _inFlightSync;
  DateTime? _lastSyncAttemptAt;
  String? _lastSyncError;

  String? get lastSyncError => _lastSyncError;
  DateTime? get lastSyncAttemptAt => _lastSyncAttemptAt;
  bool get isSyncing => _inFlightSync != null;

  /// Pulls all rows from Supabase `incoming_tasks` where `synced == false`,
  /// inserts valid new tasks into local SQLite, marks them synced remotely,
  /// and reconciles local notification reminders.
  ///
  /// Returns the number of newly inserted tasks, or `0` on offline/error/cooldown.
  Future<int> pullIncomingTasks({bool respectCooldown = false}) {
    if (_inFlightSync != null) {
      return _inFlightSync!;
    }
    if (respectCooldown && _lastSyncAttemptAt != null) {
      final elapsed = _nowProvider().difference(_lastSyncAttemptAt!);
      if (elapsed < autoSyncCooldown) {
        return Future<int>.value(0);
      }
    }

    final future = _executeSync();
    _inFlightSync = future;
    future.whenComplete(() {
      if (identical(_inFlightSync, future)) {
        _inFlightSync = null;
      }
    });
    return future;
  }

  IncomingTaskRemoteClient? _resolveRemoteClient() {
    if (_remoteClientOverride != null) {
      return _remoteClientOverride;
    }
    if (!SupabaseConfig.isConfigured) {
      _lastSyncError = 'Supabase is not configured.';
      return null;
    }
    try {
      return SupabaseIncomingTaskRemoteClient(Supabase.instance.client);
    } catch (e) {
      _lastSyncError = 'Supabase unavailable: $e';
      return null;
    }
  }

  Future<int> _executeSync() async {
    _lastSyncAttemptAt = _nowProvider();
    final remoteClient = _resolveRemoteClient();
    if (remoteClient == null) {
      return 0;
    }

    var insertedCount = 0;
    var hasScheduledReminder = false;

    try {
      final rows = await remoteClient.fetchUnsyncedTasks();
      if (rows.isEmpty) {
        _lastSyncError = null;
        return 0;
      }

      final categories = await db.categoryDao.getAllCategories();
      final validCategoryIds = categories.map((c) => c.id).toSet();
      final fallbackCategoryId =
          validCategoryIds.contains('cat_other') ? 'cat_other' : null;

      for (final row in rows) {
        final remoteId = row['id']?.toString().trim() ?? '';
        final title = row['title']?.toString().trim() ?? '';
        if (remoteId.isEmpty || title.isEmpty) {
          continue;
        }

        final existing = await db.taskDao.getTaskById(remoteId);
        if (existing == null) {
          final description = row['description']?.toString().trim() ?? '';
          final priority = _parsePriority(row['priority']?.toString());
          final categoryId = _resolveCategoryId(
            row['category_id']?.toString(),
            validCategoryIds: validCategoryIds,
            fallbackCategoryId: fallbackCategoryId,
          );
          final dueDate = _parseDueDate(row['due_date']?.toString());
          final scheduledTime = _parseScheduledTime(row['scheduled_time']);
          final estimatedMinutes =
              _parseEstimatedMinutes(row['estimated_minutes']);
          final reminderOffsetMinutes =
              (dueDate != null && scheduledTime != null) ? 0 : null;

          await taskRepository.createOneOffTask(
            taskId: remoteId,
            title: title,
            description: description,
            dueDate: dueDate,
            dueTimeMinutes: scheduledTime,
            estimatedMinutes: estimatedMinutes,
            priority: priority,
            categoryId: categoryId,
            reminderOffsetMinutes: reminderOffsetMinutes,
            initialStatus: TaskStatus.todo,
          );

          insertedCount++;
          if (reminderOffsetMinutes != null) {
            hasScheduledReminder = true;
          }
        }

        await remoteClient.markTaskSynced(remoteId);
      }

      if (hasScheduledReminder || insertedCount > 0) {
        try {
          await reminderSyncCoordinator.syncNow();
        } catch (e) {
          debugPrint('Reminder sync after cloud pull skipped: $e');
        }
      }

      _lastSyncError = null;
      return insertedCount;
    } catch (e) {
      _lastSyncError = e.toString();
      debugPrint('SupabaseSyncService pullIncomingTasks error: $e');
      if (hasScheduledReminder) {
        try {
          await reminderSyncCoordinator.syncNow();
        } catch (_) {}
      }
      return insertedCount;
    }
  }

  static TaskPriority _parsePriority(String? raw) {
    final normalized = raw?.trim().toLowerCase();
    return switch (normalized) {
      'high' => TaskPriority.high,
      'low' => TaskPriority.low,
      _ => TaskPriority.medium,
    };
  }

  static String? _resolveCategoryId(
    String? raw, {
    required Set<String> validCategoryIds,
    required String? fallbackCategoryId,
  }) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }
    if (validCategoryIds.contains(trimmed)) {
      return trimmed;
    }
    return fallbackCategoryId;
  }

  static String? _parseDueDate(String? raw) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    try {
      DateTimeUtils.parseLocalDateKey(trimmed);
      return trimmed;
    } catch (_) {
      return null;
    }
  }

  static int? _parseScheduledTime(dynamic raw) {
    final int? value = switch (raw) {
      int v => v,
      num v => v.toInt(),
      String s => int.tryParse(s.trim()),
      _ => null,
    };
    if (value == null || value < 0 || value >= 1440) {
      return null;
    }
    return value;
  }

  static int? _parseEstimatedMinutes(dynamic raw) {
    final int? value = switch (raw) {
      int v => v,
      num v => v.toInt(),
      String s => int.tryParse(s.trim()),
      _ => null,
    };
    if (value == null || value <= 0) {
      return null;
    }
    return value;
  }
}

final supabaseSyncServiceProvider = Provider<SupabaseSyncService>((ref) {
  return SupabaseSyncService(
    db: ref.watch(appDatabaseProvider),
    taskRepository: ref.watch(taskRepositoryProvider),
    reminderSyncCoordinator: ref.watch(reminderSyncCoordinatorProvider),
    nowProvider: ref.watch(nowProvider),
  );
});
