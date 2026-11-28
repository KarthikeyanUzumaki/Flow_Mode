import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_tokens.dart';
import '../../../../shared/widgets/flow_card.dart';
import '../../data/backup_repository.dart';
import '../../domain/backup_models.dart';
import '../backup_controller.dart';

/// Backup, Restore, and UTF-8 CSV Export actions card in Settings.
class BackupDataCard extends ConsumerWidget {
  const BackupDataCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lastBackupAsync = ref.watch(lastBackupAtProvider);
    final isBusy = ref.watch(backupActionBusyProvider);
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    final lastBackupText = lastBackupAsync.maybeWhen(
      data: (dt) => dt == null
          ? 'Last backup: Not yet exported'
          : 'Last backup: ${DateFormat('EEE, d MMM yyyy · h:mm a').format(dt)}',
      orElse: () => 'Last backup: Checking…',
    );

    return FlowCard(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.md,
              AppSpacing.lg,
              AppSpacing.sm,
            ),
            child: Row(
              children: [
                Icon(
                  Icons.shield_outlined,
                  size: 18,
                  color: lastBackupAsync.value != null
                      ? colors.success
                      : colors.textSecondary,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    lastBackupText,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.textSecondary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                if (isBusy)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
          ),
          Divider(height: 1, color: colors.divider),
          _BackupActionTile(
            icon: Icons.backup_outlined,
            title: 'Export full backup',
            subtitle: 'Complete JSON snapshot of tasks, history, focus & goals',
            enabled: !isBusy,
            onTap: () => _handleExportJson(context, ref),
          ),
          Divider(height: 1, color: colors.divider),
          _BackupActionTile(
            icon: Icons.restore_page_outlined,
            title: 'Restore backup',
            subtitle: 'Replaces current device data after file validation',
            enabled: !isBusy,
            accentIcon: true,
            onTap: () => _handleRestoreJson(context, ref),
          ),
          Divider(height: 1, color: colors.divider),
          _BackupActionTile(
            icon: Icons.table_chart_outlined,
            title: 'Export task history CSV',
            subtitle: 'Tasks, recurring occurrences & completion timestamps',
            enabled: !isBusy,
            onTap: () => _handleExportCsv(
              context,
              ref,
              CsvExportKind.tasksHistory,
            ),
          ),
          Divider(height: 1, color: colors.divider),
          _BackupActionTile(
            icon: Icons.timer_outlined,
            title: 'Export focus history CSV',
            subtitle: 'Focus sessions, linked tasks, modes & pause durations',
            enabled: !isBusy,
            onTap: () => _handleExportCsv(
              context,
              ref,
              CsvExportKind.focusSessions,
            ),
          ),
          Divider(height: 1, color: colors.divider),
          _BackupActionTile(
            icon: Icons.analytics_outlined,
            title: 'Export productivity summary CSV',
            subtitle: 'Daily completed tasks, focus time & goal adherence',
            enabled: !isBusy,
            onTap: () => _handleExportCsv(
              context,
              ref,
              CsvExportKind.dailySummary,
            ),
          ),
        ],
      ),
    );
  }

  Future<bool?> _askSaveOrShare(
    BuildContext context, {
    required String title,
    required String description,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        final colors = ctx.flowColors;
        final textTheme = Theme.of(ctx).textTheme;
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.pageHorizontal,
              AppSpacing.lg,
              AppSpacing.pageHorizontal,
              AppSpacing.xl,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: textTheme.headlineMedium),
                const SizedBox(height: AppSpacing.xs),
                Text(description, style: textTheme.bodySmall),
                const SizedBox(height: AppSpacing.lg),
                FlowCard(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                  child: Column(
                    children: [
                      _BackupActionTile(
                        icon: Icons.save_alt_rounded,
                        title: 'Save to device',
                        subtitle: 'Choose folder via Android Files / Downloads',
                        enabled: true,
                        onTap: () => Navigator.of(ctx).pop(false),
                      ),
                      Divider(height: 1, color: colors.divider),
                      _BackupActionTile(
                        icon: Icons.share_outlined,
                        title: 'Share file',
                        subtitle: 'Send copy via Android Share Sheet',
                        enabled: true,
                        onTap: () => Navigator.of(ctx).pop(true),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _handleExportJson(BuildContext context, WidgetRef ref) async {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    final share = await _askSaveOrShare(
      context,
      title: 'Export Full Backup',
      description: 'Saves a UTF-8 JSON backup with schema metadata.',
    );
    if (share == null || !context.mounted) return;

    ref.read(backupActionBusyProvider.notifier).setBusy(true);
    try {
      final result = await ref
          .read(backupCoordinatorProvider)
          .exportJsonBackup(share: share);
      if (!context.mounted) return;
      _showExportFeedback(context, result.outcome, result.fileName);
    } on PlatformException catch (e) {
      if (context.mounted) {
        _showErrorDialog(
          context,
          title: 'Backup export failed',
          message: e.message ?? e.code,
        );
      }
    } catch (e) {
      if (context.mounted) {
        _showErrorDialog(
          context,
          title: 'Backup export failed',
          message: '$e',
        );
      }
    } finally {
      ref.read(backupActionBusyProvider.notifier).setBusy(false);
    }
  }

  Future<void> _handleExportCsv(
    BuildContext context,
    WidgetRef ref,
    CsvExportKind kind,
  ) async {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    final share = await _askSaveOrShare(
      context,
      title: 'Export ${kind.label}',
      description: 'Generates RFC 4180 UTF-8 CSV from local history.',
    );
    if (share == null || !context.mounted) return;

    ref.read(backupActionBusyProvider.notifier).setBusy(true);
    try {
      final result = await ref
          .read(backupCoordinatorProvider)
          .exportCsvReport(kind: kind, share: share);
      if (!context.mounted) return;
      _showExportFeedback(context, result.outcome, result.fileName);
    } on PlatformException catch (e) {
      if (context.mounted) {
        _showErrorDialog(
          context,
          title: 'CSV export failed',
          message: e.message ?? e.code,
        );
      }
    } catch (e) {
      if (context.mounted) {
        _showErrorDialog(
          context,
          title: 'CSV export failed',
          message: '$e',
        );
      }
    } finally {
      ref.read(backupActionBusyProvider.notifier).setBusy(false);
    }
  }

  Future<void> _handleRestoreJson(BuildContext context, WidgetRef ref) async {
    ref.read(backupActionBusyProvider.notifier).setBusy(true);
    ({String? fileName, ValidatedBackupBundle bundle})? picked;
    try {
      picked =
          await ref.read(backupCoordinatorProvider).pickAndValidateBackup();
    } on BackupValidationException catch (e) {
      ref.read(backupActionBusyProvider.notifier).setBusy(false);
      if (context.mounted) {
        await _showErrorDialog(
          context,
          title: 'Invalid backup file',
          message: e.message,
        );
      }
      return;
    } on PlatformException catch (e) {
      ref.read(backupActionBusyProvider.notifier).setBusy(false);
      if (context.mounted) {
        await _showErrorDialog(
          context,
          title: 'Unable to open backup',
          message: e.message ?? e.code,
        );
      }
      return;
    } catch (e) {
      ref.read(backupActionBusyProvider.notifier).setBusy(false);
      if (context.mounted) {
        await _showErrorDialog(
          context,
          title: 'Unable to open backup',
          message: '$e',
        );
      }
      return;
    }
    ref.read(backupActionBusyProvider.notifier).setBusy(false);

    if (picked == null || !context.mounted) return;

    final bundle = picked.bundle;
    final confirmed = await _confirmFullRestoreDialog(
      context,
      fileName: picked.fileName,
      summary: bundle.summary,
    );
    if (confirmed != true || !context.mounted) return;

    ref.read(backupActionBusyProvider.notifier).setBusy(true);
    try {
      final result = await ref
          .read(backupCoordinatorProvider)
          .restoreAndReconcile(bundle);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Restored ${result.summary.tasksCount} tasks, '
            '${result.summary.focusSessionsCount} focus sessions, and '
            '${result.reconciledRemindersCount} reminders.',
          ),
        ),
      );
    } catch (e) {
      if (context.mounted) {
        await _showErrorDialog(
          context,
          title: 'Restore failed',
          message:
              'Database changes were rolled back so existing data was preserved.\n\nDetails: $e',
        );
      }
    } finally {
      ref.read(backupActionBusyProvider.notifier).setBusy(false);
    }
  }

  void _showExportFeedback(
    BuildContext context,
    ExportTransferResult outcome,
    String? fileName,
  ) {
    final msg = switch (outcome) {
      ExportTransferResult.saved =>
        'Saved ${fileName ?? 'export'} to device storage.',
      ExportTransferResult.shared =>
        'Prepared ${fileName ?? 'export'} for sharing.',
      ExportTransferResult.cancelled => null,
    };
    if (msg != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  Future<bool?> _confirmFullRestoreDialog(
    BuildContext context, {
    required String? fileName,
    required BackupSummary summary,
  }) {
    final exportedLocal = DateTime.fromMillisecondsSinceEpoch(
      summary.exportedAtUtcMs,
      isUtc: true,
    ).toLocal();
    final formattedDate =
        DateFormat('EEE, d MMM yyyy · h:mm a').format(exportedLocal);

    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Replace data with backup?'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (fileName != null && fileName.isNotEmpty) ...[
                Text(
                  'File: $fileName',
                  style: Theme.of(ctx)
                      .textTheme
                      .labelLarge
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: AppSpacing.xs),
              ],
              Text(
                'Exported: $formattedDate\n'
                'Backup v${summary.backupVersion} · Schema v${summary.dbSchemaVersion}\n'
                'Contents: ${summary.tasksCount} tasks, '
                '${summary.occurrencesCount} recurring occurrences, '
                '${summary.focusSessionsCount} focus sessions, '
                '${summary.activityRecordsCount} activity records, '
                '${summary.categoriesCount} categories.',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                'Full replacement restore: all current tasks, completion history, '
                'focus sessions, daily goals, and preferences on this device will be '
                'permanently replaced with this backup. This cannot be undone.',
                style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                      color: ctx.flowColors.danger,
                      fontWeight: FontWeight.w500,
                    ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: ctx.flowColors.danger,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Restore & replace'),
          ),
        ],
      ),
    );
  }

  Future<void> _showErrorDialog(
    BuildContext context, {
    required String title,
    required String message,
  }) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Text(message),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }
}

class _BackupActionTile extends StatelessWidget {
  const _BackupActionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.enabled,
    required this.onTap,
    this.accentIcon = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool enabled;
  final bool accentIcon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    return InkWell(
      onTap: enabled ? onTap : null,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: AppSpacing.minTouchTarget),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.md,
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 20,
                color: accentIcon ? colors.accent : colors.textSecondary,
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: colors.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
