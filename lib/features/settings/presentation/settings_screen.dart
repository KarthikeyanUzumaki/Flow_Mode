import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../app/constants/app_constants.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/database/database_providers.dart';
import '../../../core/services/app_preferences_service.dart';
import '../../../core/services/google_auth_service.dart';
import '../../../core/services/google_tasks_sync_service.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/services/reminder_sync_coordinator.dart';
import '../../../core/services/scoreboard_sync_service.dart';
import '../../../core/utils/clock_provider.dart';
import '../../../core/utils/date_time_utils.dart';
import '../../../core/utils/format_utils.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../../calendar/data/calendar_preferences_repository.dart';
import '../../calendar/domain/calendar_models.dart';
import '../../calendar/presentation/calendar_providers.dart';
import '../../tasks/data/task_repository.dart';
import '../../today/data/goal_repository.dart';
import 'theme_controller.dart';
import 'widgets/backup_data_card.dart';
import 'widgets/gemini_task_guide_sheet.dart';

enum SettingsCategory {
  account('Account', Icons.person_outline_rounded),
  appearance('Appearance', Icons.palette_outlined),
  tasksAndFocus('Tasks & Focus', Icons.tune_rounded),
  backupAndData('Backup & Data', Icons.cloud_sync_outlined),
  about('About', Icons.info_outline_rounded);

  const SettingsCategory(this.label, this.icon);
  final String label;
  final IconData icon;
}

final notificationStatusSnapshotProvider =
    StreamProvider<NotificationStatusSnapshot>((ref) async* {
  final service = ref.watch(notificationServiceProvider);
  yield service.currentStatus;
  yield* service.statusStream;
});

final localDatabaseStatsProvider = FutureProvider.autoDispose<
    ({int totalTasks, int completedTasks, int focusSessions})>(
  (ref) async {
    final db = ref.watch(appDatabaseProvider);
    final oneOffs = await db.taskDao.getActiveOneOffTasks();
    final sessions = await db.focusDao.getNonDiscardedFocusSessions();
    final completed =
        oneOffs.where((row) => row.task.status == 'completed').length;
    return (
      totalTasks: oneOffs.length,
      completedTasks: completed,
      focusSessions: sessions.length,
    );
  },
);

/// Settings hub displaying stacked category tabs that transition smoothly into
/// dedicated sub-section views with PopScope back handling.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  SettingsCategory? _selectedCategory;

  void _openCategory(SettingsCategory category) {
    setState(() => _selectedCategory = category);
  }

  void _closeCategory() {
    setState(() => _selectedCategory = null);
  }

  @override
  Widget build(BuildContext context) {
    final activeCategory = _selectedCategory;

    return PopScope(
      canPop: activeCategory == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selectedCategory != null) {
          _closeCategory();
        }
      },
      child: Scaffold(
        body: SafeArea(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeOutCubic,
            child: activeCategory == null
                ? _buildHub(context)
                : _buildSectionView(context, activeCategory),
          ),
        ),
      ),
    );
  }

  Widget _buildHub(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colors = context.flowColors;
    final brightness = Theme.of(context).brightness;
    final authUser = ref.watch(
      googleAuthProvider.select((s) => s.currentUser),
    );
    final prefs = ref.watch(appPreferencesProvider);
    final legacyTheme = ref.watch(themeControllerProvider);
    final effectiveThemeMode =
        prefs.themeMode != ThemeMode.system ? prefs.themeMode : legacyTheme;
    final notifEnabled = ref
            .watch(notificationStatusSnapshotProvider)
            .value
            ?.notificationsEnabled ??
        true;
    final dbStatsAsync = ref.watch(localDatabaseStatsProvider);

    final accountSubtitle = authUser != null
        ? '${authUser.email} \u2022 Synced'
        : 'Offline mode \u2022 Tap to sign in';
    final appearanceSubtitle =
        '${_themeModeLabel(effectiveThemeMode)} \u2022 ${prefs.accentPreset.label} accent';
    final tasksSubtitle =
        '${_formatPresetLabel(prefs.dailyFocusGoalMinutes)} daily goal \u2022 ${notifEnabled ? 'Reminders on' : 'Reminders off'}';
    final backupSubtitle = dbStatsAsync.when(
      data: (s) => '${s.totalTasks} tasks \u2022 ${s.focusSessions} sessions',
      loading: () => 'Local stats, backup & exports',
      error: (_, _) => 'Local stats, backup & exports',
    );
    const aboutSubtitle =
        'Flow Mode v${AppConstants.appVersion} \u2022 Offline-first';

    final displayName = (authUser?.displayName?.trim().isNotEmpty ?? false)
        ? authUser!.displayName!.trim()
        : (authUser?.email ?? 'FM');

    return ListView(
      key: const ValueKey('settings_hub_list'),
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
          'Account sync, appearance, tasks & focus, and offline backups.',
          style: textTheme.bodySmall,
        ),
        const SizedBox(height: AppSpacing.xl),
        _SettingsCategoryTab(
          key: const ValueKey('settings_tab_account'),
          icon: SettingsCategory.account.icon,
          title: SettingsCategory.account.label,
          subtitle: accountSubtitle,
          trailing: authUser != null
              ? UserAvatar(
                  displayName: displayName,
                  photoUrl: authUser.photoUrl,
                  size: 28,
                )
              : null,
          onTap: () => _openCategory(SettingsCategory.account),
        ),
        const SizedBox(height: 12),
        _SettingsCategoryTab(
          key: const ValueKey('settings_tab_appearance'),
          icon: SettingsCategory.appearance.icon,
          title: SettingsCategory.appearance.label,
          subtitle: appearanceSubtitle,
          trailing: Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: prefs.accentPreset.accentFor(brightness),
              border: Border.all(color: colors.divider, width: 0.75),
            ),
          ),
          onTap: () => _openCategory(SettingsCategory.appearance),
        ),
        const SizedBox(height: 12),
        _SettingsCategoryTab(
          key: const ValueKey('settings_tab_tasks_focus'),
          icon: SettingsCategory.tasksAndFocus.icon,
          title: SettingsCategory.tasksAndFocus.label,
          subtitle: tasksSubtitle,
          onTap: () => _openCategory(SettingsCategory.tasksAndFocus),
        ),
        const SizedBox(height: 12),
        _SettingsCategoryTab(
          key: const ValueKey('settings_tab_backup'),
          icon: SettingsCategory.backupAndData.icon,
          title: SettingsCategory.backupAndData.label,
          subtitle: backupSubtitle,
          onTap: () => _openCategory(SettingsCategory.backupAndData),
        ),
        const SizedBox(height: 12),
        _SettingsCategoryTab(
          key: const ValueKey('settings_tab_about'),
          icon: SettingsCategory.about.icon,
          title: SettingsCategory.about.label,
          subtitle: aboutSubtitle,
          onTap: () => _openCategory(SettingsCategory.about),
        ),
      ],
    );
  }

  Widget _buildSectionView(BuildContext context, SettingsCategory category) {
    final textTheme = Theme.of(context).textTheme;
    final colors = context.flowColors;

    return Column(
      key: ValueKey('settings_section_${category.name}'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.pageHorizontal,
            AppSpacing.md,
            AppSpacing.pageHorizontal,
            AppSpacing.sm,
          ),
          child: Row(
            children: [
              Material(
                color: colors.surface,
                shape: CircleBorder(
                  side: BorderSide(color: colors.divider),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: const ValueKey('settings_back_button'),
                  onTap: _closeCategory,
                  customBorder: const CircleBorder(),
                  child: const Tooltip(
                    message: 'Back to Settings',
                    child: SizedBox(
                      width: 40,
                      height: 40,
                      child: Icon(Icons.arrow_back_rounded, size: 20),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Text(
                  category.label,
                  style: textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.pageHorizontal,
              AppSpacing.md,
              AppSpacing.pageHorizontal,
              AppSpacing.xxl,
            ),
            children: switch (category) {
              SettingsCategory.account => const <Widget>[
                  _AccountSettingsCard(),
                ],
              SettingsCategory.appearance => const <Widget>[
                  _AppearanceSectionBody(),
                ],
              SettingsCategory.tasksAndFocus => const <Widget>[
                  _TasksAndFocusSectionBody(),
                ],
              SettingsCategory.backupAndData => const <Widget>[
                  _BackupAndDataSectionBody(),
                ],
              SettingsCategory.about => const <Widget>[
                  _AboutSectionBody(),
                ],
            },
          ),
        ),
      ],
    );
  }

  static String _themeModeLabel(ThemeMode mode) => switch (mode) {
        ThemeMode.system => 'System',
        ThemeMode.light => 'Light',
        ThemeMode.dark => 'Dark',
      };

  static String _formatPresetLabel(int minutes) {
    if (minutes % 60 == 0) {
      return '${minutes ~/ 60}h';
    }
    final hours = minutes / 60.0;
    return '${hours.toStringAsFixed(1)}h';
  }
}

class _SettingsCategoryTab extends StatelessWidget {
  const _SettingsCategoryTab({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: colors.divider),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: colors.surfaceSubtle,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: colors.divider),
                ),
                child: Icon(icon, size: 20, color: colors.textPrimary),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: AppSpacing.sm),
                trailing!,
              ],
              const SizedBox(width: AppSpacing.xs),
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

class _AppearanceSectionBody extends ConsumerWidget {
  const _AppearanceSectionBody();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(appPreferencesProvider);
    final legacyTheme = ref.watch(themeControllerProvider);
    final effectiveThemeMode =
        prefs.themeMode != ThemeMode.system ? prefs.themeMode : legacyTheme;
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    return _GroupedSettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Theme Mode', style: textTheme.titleMedium),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              for (int i = 0; i < AppThemeOption.values.length; i++) ...[
                Expanded(
                  child: _SegmentedChoiceButton(
                    key: ValueKey(
                      'theme_option_${AppThemeOption.values[i].themeMode.name}',
                    ),
                    icon: switch (AppThemeOption.values[i]) {
                      AppThemeOption.system => Icons.brightness_auto_outlined,
                      AppThemeOption.light => Icons.light_mode_outlined,
                      AppThemeOption.dark => Icons.dark_mode_outlined,
                    },
                    label: AppThemeOption.values[i].label,
                    selected:
                        effectiveThemeMode == AppThemeOption.values[i].themeMode,
                    onTap: () {
                      final mode = AppThemeOption.values[i].themeMode;
                      unawaited(
                        ref
                            .read(appPreferencesProvider.notifier)
                            .setThemeMode(mode),
                      );
                      ref
                          .read(themeControllerProvider.notifier)
                          .setThemeMode(mode);
                    },
                  ),
                ),
                if (i < AppThemeOption.values.length - 1)
                  const SizedBox(width: AppSpacing.sm),
              ],
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          Divider(height: 1, color: colors.divider),
          const SizedBox(height: AppSpacing.lg),
          Row(
            children: [
              Expanded(
                child: Text('Accent Color', style: textTheme.titleMedium),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                prefs.accentPreset.label,
                style: textTheme.bodySmall?.copyWith(
                  color: colors.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.sm,
            children: [
              for (final preset in AppAccentPreset.values)
                _AccentColorSwatch(
                  preset: preset,
                  selected: prefs.accentPreset == preset,
                  onTap: () {
                    if (prefs.hapticsEnabled) {
                      unawaited(HapticFeedback.selectionClick());
                    }
                    unawaited(
                      ref
                          .read(appPreferencesProvider.notifier)
                          .setAccentPreset(preset),
                    );
                  },
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          Divider(height: 1, color: colors.divider),
          SwitchListTile.adaptive(
            key: const ValueKey('settings_haptics_toggle'),
            value: prefs.hapticsEnabled,
            onChanged: (value) => ref
                .read(appPreferencesProvider.notifier)
                .setHapticsEnabled(value),
            title: Text(
              'Haptic Feedback',
              style: textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w500,
              ),
            ),
            subtitle: Text(
              'Subtle tactile feedback when completing tasks or switching tabs.',
              style: textTheme.bodySmall,
            ),
            contentPadding: EdgeInsets.zero,
          ),
        ],
      ),
    );
  }
}

class _TasksAndFocusSectionBody extends ConsumerWidget {
  const _TasksAndFocusSectionBody();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(appPreferencesProvider);
    final weekStart =
        ref.watch(weekStartDayProvider).value ?? WeekStartDay.monday;
    final notifStatus = ref.watch(notificationStatusSnapshotProvider).value ??
        const NotificationStatusSnapshot.initial();
    final colors = context.flowColors;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return _GroupedSettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('Daily Focus Target', style: textTheme.titleMedium),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                FormatUtils.formatGoalMinutes(prefs.dailyFocusGoalMinutes),
                style: textTheme.labelLarge?.copyWith(
                  color: ThemeData.estimateBrightnessForColor(
                            colorScheme.primary,
                          ) ==
                          Brightness.light &&
                          Theme.of(context).brightness == Brightness.light
                      ? colors.textPrimary
                      : colorScheme.primary,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Default daily deep work target applied to Today.',
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final minutes in kDailyFocusGoalPresets)
                _SegmentedChoiceButton(
                  key: ValueKey('focus_goal_chip_$minutes'),
                  label: _SettingsScreenState._formatPresetLabel(minutes),
                  selected: prefs.dailyFocusGoalMinutes == minutes,
                  compact: true,
                  onTap: () async {
                    await ref
                        .read(appPreferencesProvider.notifier)
                        .setDailyFocusGoalMinutes(minutes);
                    try {
                      final todayKey = DateTimeUtils.toLocalDateKey(
                        ref.read(nowProvider)(),
                      );
                      await ref.read(goalRepositoryProvider).setDailyGoal(
                            dateKey: todayKey,
                            focusGoalMinutes: minutes,
                          );
                    } catch (_) {}
                  },
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          Divider(height: 1, color: colors.divider),
          const SizedBox(height: AppSpacing.lg),
          Text('Week starts on', style: textTheme.titleMedium),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Applies to the monthly calendar grid and weekly timeline.',
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            children: [
              for (final day in WeekStartDay.values)
                _SegmentedChoiceButton(
                  label: day.label,
                  selected: weekStart == day,
                  compact: true,
                  onTap: () => ref
                      .read(calendarPreferencesRepositoryProvider)
                      .setWeekStartDay(day),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          Divider(height: 1, color: colors.divider),
          const SizedBox(height: AppSpacing.lg),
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
                      ? 'Reminders & Notifications active'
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
          const SizedBox(height: AppSpacing.xs),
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
    );
  }
}

class _BackupAndDataSectionBody extends ConsumerWidget {
  const _BackupAndDataSectionBody();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dbStatsAsync = ref.watch(localDatabaseStatsProvider);
    final colors = context.flowColors;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _GroupedSettingsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: _StatMiniTile(
                      label: 'Total Tasks',
                      value: dbStatsAsync.when(
                        data: (s) => '${s.totalTasks}',
                        loading: () => '–',
                        error: (_, _) => '0',
                      ),
                    ),
                  ),
                  Container(width: 1, height: 32, color: colors.divider),
                  Expanded(
                    child: _StatMiniTile(
                      label: 'Completed',
                      value: dbStatsAsync.when(
                        data: (s) => '${s.completedTasks}',
                        loading: () => '–',
                        error: (_, _) => '0',
                      ),
                    ),
                  ),
                  Container(width: 1, height: 32, color: colors.divider),
                  Expanded(
                    child: _StatMiniTile(
                      label: 'Focus Sessions',
                      value: dbStatsAsync.when(
                        data: (s) => '${s.focusSessions}',
                        loading: () => '–',
                        error: (_, _) => '0',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              Divider(height: 1, color: colors.divider),
              const SizedBox(height: AppSpacing.sm),
              _ClearCompletedTasksRow(
                completedCount: dbStatsAsync.value?.completedTasks ?? 0,
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        const BackupDataCard(),
      ],
    );
  }
}

class _AboutSectionBody extends StatelessWidget {
  const _AboutSectionBody();

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return _GroupedSettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Flow Mode v${AppConstants.appVersion}',
                  style: textTheme.titleMedium,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: colors.surfaceSubtle,
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                  border: Border.all(color: colors.divider),
                ),
                child: Text(
                  'Offline-First',
                  style: textTheme.labelSmall?.copyWith(
                    color: colors.success,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            AppConstants.appTagline,
            style: textTheme.labelSmall?.copyWith(
              color: ThemeData.estimateBrightnessForColor(colorScheme.primary) ==
                          Brightness.light &&
                      Theme.of(context).brightness == Brightness.light
                  ? colors.textPrimary
                  : colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Divider(height: 1, color: colors.divider),
          const SizedBox(height: AppSpacing.md),
          Text('Architecture', style: textTheme.titleSmall),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'All tasks, focus sessions, and analytics live locally in SQLite so Flow Mode stays instant offline. Optional Google Tasks & Squad sync runs quietly in the background.',
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: AppSpacing.md),
          Divider(height: 1, color: colors.divider),
          const SizedBox(height: AppSpacing.md),
          Text('Credits', style: textTheme.titleSmall),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Built with Flutter, Riverpod, Drift, and native Android Chronometer focus services.',
            style: textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _GroupedSettingsCard extends StatelessWidget {
  const _GroupedSettingsCard({
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: colors.divider),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: padding,
        child: child,
      ),
    );
  }
}

class _SegmentedChoiceButton extends StatelessWidget {
  const _SegmentedChoiceButton({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
    this.compact = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isLightPrimary =
        ThemeData.estimateBrightnessForColor(colorScheme.primary) ==
            Brightness.light;

    final bgColor = selected ? colorScheme.primary : colors.surfaceSubtle;
    final fgColor = selected ? colorScheme.onPrimary : colors.textPrimary;
    final borderColor = selected
        ? (isLightPrimary
            ? colors.textPrimary.withValues(alpha: 0.28)
            : colorScheme.primary)
        : colors.divider;

    return Material(
      color: bgColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: borderColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 14 : 10,
            vertical: 10,
          ),
          child: Row(
            mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 15, color: fgColor),
                const SizedBox(width: 5),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelMedium?.copyWith(
                    color: fgColor,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AccentColorSwatch extends StatelessWidget {
  const _AccentColorSwatch({
    required this.preset,
    required this.selected,
    required this.onTap,
  });

  final AppAccentPreset preset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final colors = context.flowColors;
    final swatch = preset.accentFor(brightness);
    final checkColor = preset.onAccentFor(brightness);

    return Semantics(
      label: '${preset.label} accent color',
      selected: selected,
      button: true,
      child: Tooltip(
        message: preset.label,
        child: InkResponse(
          key: ValueKey('accent_swatch_${preset.name}'),
          onTap: onTap,
          radius: 24,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 38,
            height: 38,
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? colors.textPrimary : colors.divider,
                width: selected ? 2 : 1,
              ),
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: swatch,
                border: Border.all(
                  color: colors.divider,
                  width: 0.75,
                ),
              ),
              child: selected
                  ? Icon(Icons.check_rounded, size: 18, color: checkColor)
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

class _StatMiniTile extends StatelessWidget {
  const _StatMiniTile({
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colors = context.flowColors;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          textAlign: TextAlign.center,
          style: textTheme.labelSmall?.copyWith(color: colors.textSecondary),
        ),
      ],
    );
  }
}

class _ClearCompletedTasksRow extends ConsumerStatefulWidget {
  const _ClearCompletedTasksRow({required this.completedCount});

  final int completedCount;

  @override
  ConsumerState<_ClearCompletedTasksRow> createState() =>
      _ClearCompletedTasksRowState();
}

class _ClearCompletedTasksRowState
    extends ConsumerState<_ClearCompletedTasksRow> {
  bool _clearing = false;

  Future<void> _handleClearCompleted() async {
    if (_clearing) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final colors = dialogContext.flowColors;
        return AlertDialog(
          title: const Text('Clear completed tasks?'),
          content: Text(
            widget.completedCount > 0
                ? 'Deletes ${widget.completedCount} completed one-off task(s) from your local list while keeping historical focus logs intact.'
                : 'Removes any completed one-off tasks from your local list.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: colors.danger,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Clear'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;

    setState(() => _clearing = true);
    try {
      final cleared =
          await ref.read(taskRepositoryProvider).clearCompletedTasks();
      await ref.read(reminderSyncCoordinatorProvider).syncNow();
      unawaited(
        ref.read(scoreboardSyncServiceProvider).publishLocalMetricsSilently(),
      );
      ref.invalidate(localDatabaseStatsProvider);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            cleared == 0
                ? 'No completed tasks to clear.'
                : 'Cleared $cleared completed task(s).',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _clearing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    return InkWell(
      key: const ValueKey('clear_completed_tasks_button'),
      onTap: _clearing ? null : _handleClearCompleted,
      borderRadius: BorderRadius.circular(14),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: AppSpacing.minTouchTarget),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
          child: Row(
            children: [
              Icon(
                Icons.delete_sweep_outlined,
                size: 20,
                color: widget.completedCount > 0
                    ? colors.danger
                    : colors.textSecondary,
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Clear Completed Tasks',
                      style: textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.completedCount > 0
                          ? '${widget.completedCount} completed task(s) ready to remove'
                          : 'No completed tasks waiting',
                      style: textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              if (_clearing)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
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

class _AccountSettingsCard extends ConsumerStatefulWidget {
  const _AccountSettingsCard();

  @override
  ConsumerState<_AccountSettingsCard> createState() =>
      _AccountSettingsCardState();
}

class _AccountSettingsCardState extends ConsumerState<_AccountSettingsCard> {
  bool _syncing = false;
  DateTime? _lastSyncedAt;

  Future<void> _handleSignIn() async {
    await ref.read(googleAuthProvider.notifier).signIn();
  }

  Future<void> _confirmAndLogOut() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final colors = dialogContext.flowColors;
        return AlertDialog(
          title: const Text('Log out of Flow Mode?'),
          content: const Text(
            'You will return to the sign-in screen. Your local tasks and focus history remain safely stored on this device.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: colors.danger,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Log Out'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;
    await ref.read(googleAuthProvider.notifier).signOut();
  }

  Future<void> _handleSync() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      final count = await ref
          .read(googleTasksSyncProvider)
          .pullFromGoogleTasks(interactive: true);
      if (!mounted) return;
      setState(() => _lastSyncedAt = ref.read(nowProvider)());
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Synced $count task(s) from Google Tasks')),
      );
    } on GoogleTasksSyncException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not sync Google Tasks right now.'),
        ),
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
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final authState = ref.watch(googleAuthProvider);
    final markCompleted = ref.watch(googleTasksMarkCompletedProvider);
    final user = authState.currentUser;

    if (user == null) {
      return _GroupedSettingsCard(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.account_circle_outlined,
                        size: 24,
                        color: colors.textSecondary,
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Not signed in',
                              style: textTheme.bodyLarge?.copyWith(
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Sign in to pull pending tasks from Google Tasks while keeping Flow Mode offline-first.',
                              style: textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (authState.errorMessage != null) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      authState.errorMessage!,
                      style: textTheme.bodySmall?.copyWith(color: colors.danger),
                    ),
                  ],
                  const SizedBox(height: AppSpacing.md),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: authState.isBusy ? null : _handleSignIn,
                      icon: authState.isBusy
                          ? SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: colorScheme.onPrimary,
                              ),
                            )
                          : const Icon(Icons.login_rounded, size: 18),
                      label: Text(
                        authState.isBusy
                            ? 'Signing in...'
                            : 'Sign in with Google',
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: colors.divider),
            const _GeminiGuideActionTile(),
          ],
        ),
      );
    }

    final displayName = (user.displayName?.trim().isNotEmpty ?? false)
        ? user.displayName!.trim()
        : 'Google Account';
    final syncStatusText = _syncing
        ? 'Syncing with Google Tasks...'
        : _lastSyncedAt != null
            ? 'Last synced ${DateFormat('h:mm a').format(_lastSyncedAt!)}'
            : 'Import tasks added manually or via Gemini';

    return _GroupedSettingsCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                UserAvatar(
                  displayName: displayName,
                  photoUrl: user.photoUrl,
                  size: 44,
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        displayName,
                        style: textTheme.bodyLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        user.email,
                        style: textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (authState.errorMessage != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text(
                authState.errorMessage!,
                style: textTheme.bodySmall?.copyWith(color: colors.danger),
              ),
            ),
          Divider(height: 1, color: colors.divider),
          InkWell(
            onTap: (_syncing || authState.isBusy) ? null : _handleSync,
            child: ConstrainedBox(
              constraints:
                  const BoxConstraints(minHeight: AppSpacing.minTouchTarget),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.sync_rounded,
                      size: 20,
                      color: colors.textPrimary,
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _syncing ? 'Syncing...' : 'Sync Google Tasks Now',
                            style: textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(syncStatusText, style: textTheme.bodySmall),
                        ],
                      ),
                    ),
                    if (_syncing)
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                        color: colors.textSecondary,
                      ),
                  ],
                ),
              ),
            ),
          ),
          Divider(height: 1, color: colors.divider),
          SwitchListTile.adaptive(
            value: markCompleted,
            onChanged: (value) {
              ref
                  .read(googleTasksMarkCompletedProvider.notifier)
                  .setEnabled(value);
            },
            title: Text(
              'Mark synced tasks completed',
              style: textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w500,
              ),
            ),
            subtitle: Text(
              'Clear imported items from Google Tasks after saving locally.',
              style: textTheme.bodySmall,
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 4,
            ),
          ),
          Divider(height: 1, color: colors.divider),
          const _GeminiGuideActionTile(),
          Divider(height: 1, color: colors.divider),
          Padding(
            padding: const EdgeInsets.all(16),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const ValueKey('settings_logout_button'),
                onPressed: authState.isBusy ? null : _confirmAndLogOut,
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.danger,
                  side: BorderSide(
                    color: colors.danger.withValues(alpha: 0.45),
                  ),
                ),
                icon: const Icon(Icons.logout_rounded, size: 18),
                label: const Text('Log Out'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GeminiGuideActionTile extends StatelessWidget {
  const _GeminiGuideActionTile();

  @override
  Widget build(BuildContext context) {
    final colors = context.flowColors;
    final textTheme = Theme.of(context).textTheme;

    return InkWell(
      onTap: () => showGeminiTaskGuideSheet(context),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: AppSpacing.minTouchTarget),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 12,
          ),
          child: Row(
            children: [
              Icon(
                Icons.auto_awesome_outlined,
                size: 20,
                color: colors.textPrimary,
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Gemini AI Task Logging Guide',
                      style: textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Copy Saved Info instruction & view supported tags',
                      style: textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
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
