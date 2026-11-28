import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/backup_file_service.dart';
import '../../../core/services/focus_bridge_service.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/services/reminder_sync_coordinator.dart';
import '../../focus/presentation/focus_providers.dart';
import '../../progress/presentation/progress_providers.dart';
import '../../tasks/data/task_repository.dart';
import '../data/backup_repository.dart';
import '../domain/backup_models.dart';

enum ExportTransferResult {
  saved,
  shared,
  cancelled,
}

/// Orchestrates JSON backup exports, CSV exports, transactional restore, and
/// post-restore reconciliation with Android reminders & focus widget state.
class BackupCoordinator {
  BackupCoordinator(this._ref);

  final Ref _ref;

  Future<({ExportTransferResult outcome, String? fileName})> exportJsonBackup({
    required bool share,
  }) async {
    final repo = _ref.read(backupRepositoryProvider);
    final fileClient = _ref.read(backupFileClientProvider);
    final notifStatus = _ref.read(notificationServiceProvider).currentStatus;

    final fileName = repo.buildTimestampedFileName(
      prefix: 'flow_mode_backup',
      extension: 'json',
    );
    final jsonContent = await repo.exportBackupJson(reminderStatus: notifStatus);

    if (share) {
      final shared = await fileClient.shareFile(
        fileName: fileName,
        mimeType: 'application/json',
        content: jsonContent,
        subject: 'Flow Mode Backup',
      );
      if (shared) {
        await repo.markLastBackupNow();
      }
      return (
        outcome: shared
            ? ExportTransferResult.shared
            : ExportTransferResult.cancelled,
        fileName: fileName,
      );
    }

    final saved = await fileClient.saveDocument(
      fileName: fileName,
      mimeType: 'application/json',
      content: jsonContent,
    );
    if (saved.saved) {
      await repo.markLastBackupNow();
    }
    return (
      outcome: saved.saved
          ? ExportTransferResult.saved
          : ExportTransferResult.cancelled,
      fileName: saved.fileName ?? fileName,
    );
  }

  Future<({ExportTransferResult outcome, String? fileName})> exportCsvReport({
    required CsvExportKind kind,
    required bool share,
  }) async {
    final repo = _ref.read(backupRepositoryProvider);
    final fileClient = _ref.read(backupFileClientProvider);

    final fileName = repo.buildTimestampedFileName(
      prefix: 'flow_mode_${kind.filePrefix}',
      extension: 'csv',
    );
    final csvContent = await repo.exportCsv(kind);

    if (share) {
      final shared = await fileClient.shareFile(
        fileName: fileName,
        mimeType: 'text/csv',
        content: csvContent,
        subject: 'Flow Mode - ${kind.label}',
      );
      return (
        outcome: shared
            ? ExportTransferResult.shared
            : ExportTransferResult.cancelled,
        fileName: fileName,
      );
    }

    final saved = await fileClient.saveDocument(
      fileName: fileName,
      mimeType: 'text/csv',
      content: csvContent,
    );
    return (
      outcome: saved.saved
          ? ExportTransferResult.saved
          : ExportTransferResult.cancelled,
      fileName: saved.fileName ?? fileName,
    );
  }

  /// Opens the native Android picker and validates JSON before asking user confirmation.
  Future<({String? fileName, ValidatedBackupBundle bundle})?>
      pickAndValidateBackup() async {
    final fileClient = _ref.read(backupFileClientProvider);
    final picked = await fileClient.pickDocument();
    if (!picked.picked || picked.content == null) {
      return null;
    }
    final bundle =
        _ref.read(backupRepositoryProvider).validateBackupJson(picked.content!);
    return (fileName: picked.fileName, bundle: bundle);
  }

  /// Executes an atomic full-replacement restore and reconciles Android
  /// reminders, foreground focus state, and home-screen widget totals.
  Future<BackupRestoreResult> restoreAndReconcile(
    ValidatedBackupBundle bundle, {
    Future<void> Function()? beforeCommitHookForTest,
  }) async {
    final backupRepo = _ref.read(backupRepositoryProvider);
    final focusBridge = _ref.read(focusBridgeClientProvider);
    final taskRepo = _ref.read(taskRepositoryProvider);
    final reminderSync = _ref.read(reminderSyncCoordinatorProvider);
    final focusController = _ref.read(focusControllerProvider.notifier);

    // Execute the full SQLite replacement first so if validation/DB fails mid-way,
    // neither SQLite nor native reminder/widget state is corrupted.
    await backupRepo.restoreFromValidatedBackup(
      bundle,
      beforeCommitHookForTest: beforeCommitHookForTest,
    );

    // Clear any stale pre-restore native timer/widget session before reconciling
    // the restored DB state back into the native widget & focus controller.
    await focusBridge.discardSession();
    await focusController.reconcileFromNative();

    // Recalculate restored task reminders in device timezone, expand rolling
    // recurring reminders, and synchronize Android AlarmManager state.
    await reminderSync.handleAppResumedOrTimezoneChanged();
    final reconciledReminders = await taskRepo.getAllScheduledReminders();

    _ref.invalidate(progressDashboardProvider);
    _ref.invalidate(dayActivityDetailProvider);

    return BackupRestoreResult(
      summary: bundle.summary,
      reconciledRemindersCount: reconciledReminders.length,
    );
  }
}

final backupCoordinatorProvider = Provider<BackupCoordinator>((ref) {
  return BackupCoordinator(ref);
});

class BackupBusyNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void setBusy(bool busy) => state = busy;
}

final backupActionBusyProvider = NotifierProvider<BackupBusyNotifier, bool>(
  BackupBusyNotifier.new,
);
