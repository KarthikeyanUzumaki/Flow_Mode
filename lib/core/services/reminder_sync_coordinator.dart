import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/tasks/data/task_repository.dart';
import '../database/app_database.dart';
import 'notification_service.dart';

/// Bridges Drift `Reminders` mutations to Android [NotificationService], ensuring
/// OS alarms mirror the SQLite source of truth across edits, completions,
/// reschedules, deletions, timezone changes, and cold launches.
class ReminderSyncCoordinator {
  ReminderSyncCoordinator({
    required this._taskRepository,
    required this._notificationService,
  });

  final TaskRepository _taskRepository;
  final NotificationService _notificationService;

  StreamSubscription<List<ReminderRow>>? _subscription;
  bool _started = false;
  bool _disposed = false;

  Future<void> start() async {
    if (_started || _disposed) return;
    _started = true;
    await _notificationService.initialize();
    if (_disposed) return;
    await _taskRepository.ensureRollingHorizon();
    if (_disposed) return;
    await _taskRepository.recalculateScheduledRemindersForTimezone();
    if (_disposed) return;
    final initial = await _taskRepository.getAllScheduledReminders();
    if (_disposed) return;
    await _notificationService.syncScheduledReminders(initial);
    if (_disposed) return;

    _subscription = _taskRepository.watchAllScheduledReminders().listen(
      (rows) {
        if (!_disposed) {
          unawaited(_notificationService.syncScheduledReminders(rows));
        }
      },
    );
  }

  /// Re-evaluates timezone & rolling reminder horizon on app resume or locale change.
  Future<void> handleAppResumedOrTimezoneChanged({String? timezoneOverride}) async {
    if (_disposed) return;
    await _notificationService.initialize(timezoneOverride: timezoneOverride);
    if (_disposed) return;
    final tzChanged = await _notificationService.refreshTimezone(
      timezoneOverride: timezoneOverride,
    );
    if (_disposed) return;
    await _taskRepository.ensureRollingHorizon();
    if (_disposed) return;
    if (tzChanged) {
      await _taskRepository.recalculateScheduledRemindersForTimezone();
      if (_disposed) return;
    }
    final latest = await _taskRepository.getAllScheduledReminders();
    if (_disposed) return;
    await _notificationService.syncScheduledReminders(latest);
  }

  Future<void> syncNow() async {
    if (_disposed) return;
    final latest = await _taskRepository.getAllScheduledReminders();
    if (_disposed) return;
    await _notificationService.syncScheduledReminders(latest);
  }

  Future<void> dispose() async {
    _disposed = true;
    await _subscription?.cancel();
    _subscription = null;
  }
}

final reminderSyncCoordinatorProvider =
    Provider<ReminderSyncCoordinator>((ref) {
  final coordinator = ReminderSyncCoordinator(
    taskRepository: ref.watch(taskRepositoryProvider),
    notificationService: ref.watch(notificationServiceProvider),
  );
  ref.onDispose(coordinator.dispose);
  return coordinator;
});
