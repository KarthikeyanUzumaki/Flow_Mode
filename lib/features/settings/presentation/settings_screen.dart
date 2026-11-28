import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/constants/app_constants.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/config/supabase_config.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/services/reminder_sync_coordinator.dart';
import '../../../core/services/supabase_sync_service.dart';
import '../../../shared/widgets/flow_card.dart';
import '../../../shared/widgets/section_header.dart';
import '../../calendar/data/calendar_preferences_repository.dart';
import '../../calendar/domain/calendar_models.dart';
import '../../calendar/presentation/calendar_providers.dart';
import 'theme_controller.dart';
import 'widgets/backup_data_card.dart';

final notificationStatusSnapshotProvider =
    StreamProvider<NotificationStatusSnapshot>((ref) async* {
  final service = ref.watch(notificationServiceProvider);
  yield service.currentStatus;
  yield* service.statusStream;
});

/// Settings tab managing Appearance, Calendar preferences, and Reminders.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentTheme = ref.watch(themeControllerProvider);
    final weekStart =
        ref.watch(weekStartDayProvider).value ?? WeekStartDay.monday;
    final notifStatus = ref.watch(notificationStatusSnapshotProvider).value ??
        const NotificationStatusSnapshot.initial();
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.pageHorizontal,
            AppSpacing.xl,
            AppSpacing.pageHorizontal,
            AppSpacing.xxl,
          ),
          children: [
            Text('Settings', style: textTheme.headlineLarge),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Customize appearance, calendar layout, and reminder delivery.',
              style: textTheme.bodySmall,
            ),
            const SizedBox(height: AppSpacing.xxl),
            const SectionHeader(title: 'Appearance'),
            const SizedBox(height: AppSpacing.md),
            FlowCard(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
              child: Column(
                children: [
                  for (int i = 0; i < AppThemeOption.values.length; i++) ...[
                    _ThemeOptionTile(
                      option: AppThemeOption.values[i],
                      selected:
                          currentTheme == AppThemeOption.values[i].themeMode,
                      onTap: () => ref
                          .read(themeControllerProvider.notifier)
                          .setThemeMode(AppThemeOption.values[i].themeMode),
                    ),
                    if (i < AppThemeOption.values.length - 1)
                      Divider(height: 1, color: colors.divider),
                  ],
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.xxl),
            const SectionHeader(title: 'Calendar & Timeline'),
            const SizedBox(height: AppSpacing.md),
            FlowCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Week starts on', style: textTheme.titleMedium),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    'Applies to the monthly calendar grid and weekly timeline.',
                    style: textTheme.bodySmall,
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Wrap(
                    spacing: AppSpacing.sm,
                    children: [
                      for (final day in WeekStartDay.values)
                        ChoiceChip(
                          label: Text(day.label),
                          selected: weekStart == day,
                          onSelected: (_) => ref
                              .read(calendarPreferencesRepositoryProvider)
                              .setWeekStartDay(day),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.xxl),
            const SectionHeader(title: 'Notifications & Reminders'),
            const SizedBox(height: AppSpacing.md),
            FlowCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        notifStatus.notificationsEnabled
                            ? Icons.notifications_active_outlined
                            : Icons.notifications_off_outlined,
                        size: 20,
                        color: notifStatus.notificationsEnabled
                            ? colors.success
                            : colors.warning,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          notifStatus.notificationsEnabled
                              ? 'Task reminders active'
                              : 'Notifications disabled',
                          style: textTheme.titleMedium,
                        ),
                      ),
                      if (!notifStatus.notificationsEnabled)
                        TextButton(
                          onPressed: () async {
                            final granted = await ref
                                .read(notificationServiceProvider)
                                .ensureNotificationPermission();
                            if (!granted) {
                              await ref
                                  .read(notificationServiceProvider)
                                  .openSystemNotificationSettings();
                            }
                            await ref
                                .read(reminderSyncCoordinatorProvider)
                                .syncNow();
                          },
                          child: const Text('Enable'),
                        ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    notifStatus.exactAlarmsAllowed
                        ? 'Exact alarm scheduling available (${notifStatus.scheduledCount} pending, ${notifStatus.timezoneName}).'
                        : 'Exact alarms unavailable; using Android inexact battery-safe fallback (${notifStatus.scheduledCount} pending, ${notifStatus.timezoneName}).',
                    style: textTheme.bodySmall,
                  ),
                  if (notifStatus.isSupportedPlatform &&
                      !notifStatus.exactAlarmsAllowed) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton(
                        onPressed: () async {
                          await ref
                              .read(notificationServiceProvider)
                              .requestExactAlarmsPermission();
                          await ref
                              .read(reminderSyncCoordinatorProvider)
                              .syncNow();
                        },
                        child: const Text('Allow exact alarm timing'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.xxl),
            const SectionHeader(title: 'Cloud Inbox'),
            const SizedBox(height: AppSpacing.md),
            const _CloudInboxSyncCard(),
            const SizedBox(height: AppSpacing.xxl),
            const SectionHeader(title: 'Backup & Data'),
            const SizedBox(height: AppSpacing.md),
            const BackupDataCard(),
            const SizedBox(height: AppSpacing.xxl),
            const SectionHeader(title: 'About Flow Mode'),
            const SizedBox(height: AppSpacing.md),
            FlowCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Version', style: textTheme.bodyMedium),
                      Text(
                        AppConstants.appVersion,
                        style: textTheme.labelLarge,
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Divider(height: 1, color: colors.divider),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    AppConstants.appTagline,
                    style: textTheme.labelSmall?.copyWith(
                      color: colors.accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    'Offline-first personal productivity app. No account or cloud sync required.',
                    style: textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CloudInboxSyncCard extends ConsumerStatefulWidget {
  const _CloudInboxSyncCard();

  @override
  ConsumerState<_CloudInboxSyncCard> createState() =>
      _CloudInboxSyncCardState();
}

class _CloudInboxSyncCardState extends ConsumerState<_CloudInboxSyncCard> {
  bool _syncing = false;

  Future<void> _handleSync() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      final count =
          await ref.read(supabaseSyncServiceProvider).pullIncomingTasks();
      if (!mounted) return;
      final message = count > 0
          ? 'Synced $count new ${count == 1 ? 'task' : 'tasks'}'
          : 'No new tasks to sync';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    } finally {
      if (mounted) {
        setState(() => _syncing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;
    final configured = SupabaseConfig.isConfigured;

    return FlowCard(
      padding: EdgeInsets.zero,
      onTap: _syncing ? null : _handleSync,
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
                Icons.cloud_sync_outlined,
                size: 22,
                color: configured ? colors.accent : colors.textSecondary,
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Sync Cloud Inbox',
                      style: textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      configured
                          ? 'Pull incoming tasks queued in Supabase into Today'
                          : 'Offline mode · pass SUPABASE_URL & SUPABASE_ANON_KEY to enable',
                      style: textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              if (_syncing)
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Icon(
                  Icons.sync_rounded,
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

class _ThemeOptionTile extends StatelessWidget {
  const _ThemeOptionTile({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final AppThemeOption option;
  final bool selected;
  final VoidCallback onTap;

  IconData get _icon => switch (option) {
        AppThemeOption.system => Icons.brightness_auto_outlined,
        AppThemeOption.light => Icons.light_mode_outlined,
        AppThemeOption.dark => Icons.dark_mode_outlined,
      };

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    return InkWell(
      onTap: onTap,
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
                _icon,
                size: 20,
                color: selected ? colors.accent : colors.textSecondary,
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Text(
                  '${option.label} theme',
                  style: textTheme.bodyLarge?.copyWith(
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                color: selected ? colors.accent : colors.textSecondary,
                size: 22,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
