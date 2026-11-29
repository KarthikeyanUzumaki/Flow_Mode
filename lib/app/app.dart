import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/database/database_providers.dart';
import '../core/services/app_preferences_service.dart';
import '../core/services/focus_bridge_service.dart';
import '../core/services/google_auth_service.dart';
import '../core/services/notification_service.dart';
import '../core/services/reminder_sync_coordinator.dart';
import '../core/services/scoreboard_sync_service.dart';
import '../core/utils/clock_provider.dart';
import '../features/auth/presentation/google_sign_in_gate_screen.dart';
import '../features/calendar/presentation/calendar_providers.dart';
import '../features/focus/presentation/focus_providers.dart';
import '../features/scoreboard/presentation/scoreboard_providers.dart';
import '../features/settings/presentation/settings_screen.dart';
import '../features/settings/presentation/theme_controller.dart';
import '../features/tasks/data/task_repository.dart';
import '../features/tasks/presentation/widgets/task_detail_sheet.dart';
import '../features/today/presentation/today_providers.dart';
import 'constants/app_constants.dart';
import 'router.dart';
import 'theme/app_theme.dart';

/// Root application widget wiring Riverpod state, GoRouter, reminders, and themes.
class FlowModeApp extends ConsumerStatefulWidget {
  const FlowModeApp({super.key});

  @override
  ConsumerState<FlowModeApp> createState() => _FlowModeAppState();
}

class _FlowModeAppState extends ConsumerState<FlowModeApp>
    with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> _navigatorKey =
      GlobalKey<NavigatorState>(debugLabel: 'flow_root');
  late final GoRouter _router;
  StreamSubscription<NotificationTapTarget>? _tapSub;
  StreamSubscription<FocusBridgeEvent>? _focusBridgeSub;
  Timer? _midnightRolloverTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _router = createAppRouter(navigatorKey: _navigatorKey);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Start silent Google auth/offline check after first frame paints.
      ref.read(googleAuthProvider);
      _scheduleMidnightRollover();
      unawaited(_bootstrapPlatformIntegrations());
    });
  }

  void _scheduleMidnightRollover() {
    _midnightRolloverTimer?.cancel();
    final now = ref.read(nowProvider)();
    final nextMidnight = DateTime(now.year, now.month, now.day + 1, 0, 0, 1);
    final delay = nextMidnight.difference(now);
    final safeDelay =
        delay.isNegative ? const Duration(seconds: 1) : delay;
    _midnightRolloverTimer = Timer(safeDelay, () {
      if (!mounted) return;
      ref.read(currentDateKeyProvider.notifier).syncWithClock();
      _scheduleMidnightRollover();
    });
  }

  Future<void> _bootstrapPlatformIntegrations() async {
    if (!mounted) return;
    final coordinator = ref.read(reminderSyncCoordinatorProvider);
    final notifications = ref.read(notificationServiceProvider);
    final focusBridge = ref.read(focusBridgeClientProvider);

    _tapSub = notifications.onTapStream.listen((target) {
      unawaited(_navigateToNotificationTarget(target));
    });

    _focusBridgeSub = focusBridge.events.listen((event) {
      if (!mounted) return;
      if (event is FocusNavigateEvent && event.route == '/focus') {
        _openFocusRouteIfNeeded();
      }
    });

    await coordinator.start();
    if (!mounted) return;
    // Start silent Google Sign-In session restoration without blocking boot.
    ref.read(googleAuthProvider);
    // Initialize & reconcile Focus controller early so native widget actions
    // performed while the app was terminated reflect immediately in Today totals.
    await ref.read(focusControllerProvider.future);
    if (!mounted) return;

    final initialFocusRoute = await focusBridge.consumeInitialRoute();
    if (mounted && initialFocusRoute == '/focus') {
      _openFocusRouteIfNeeded();
    }

    final launchTarget = notifications.consumePendingInitialTarget();
    if (launchTarget != null) {
      await _navigateToNotificationTarget(launchTarget);
    }
  }

  void _openFocusRouteIfNeeded() {
    final location = _router.routeInformationProvider.value.uri.path;
    if (location != '/focus') {
      _router.push('/focus');
    }
  }

  Future<void> _navigateToNotificationTarget(
    NotificationTapTarget target,
  ) async {
    if (!mounted) return;
    if (target.scheduledDate != null) {
      try {
        ref
            .read(selectedCalendarDateProvider.notifier)
            .selectDate(target.scheduledDate!);
      } catch (_) {}
    }

    _router.go('/tasks');
    final item = await ref.read(taskRepositoryProvider).getTaskItemByTarget(
          taskId: target.taskId,
          occurrenceId: target.occurrenceId,
        );
    if (!mounted || item == null) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final navContext = _navigatorKey.currentContext;
      if (navContext != null && navContext.mounted) {
        unawaited(showTaskDetailSheet(navContext, item));
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    if (state == AppLifecycleState.resumed) {
      ref.read(currentDateKeyProvider.notifier).syncWithClock();
      _scheduleMidnightRollover();
      unawaited(
        ref
            .read(reminderSyncCoordinatorProvider)
            .handleAppResumedOrTimezoneChanged(),
      );
      unawaited(
        ref.read(focusControllerProvider.notifier).reconcileFromNative(),
      );
      unawaited(
        ref.read(scoreboardSyncServiceProvider).syncStatsToAllJoinedSquads(),
      );
    }
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    if (mounted) {
      ref.read(currentDateKeyProvider.notifier).syncWithClock();
      _scheduleMidnightRollover();
      unawaited(
        ref
            .read(reminderSyncCoordinatorProvider)
            .handleAppResumedOrTimezoneChanged(),
      );
    }
  }

  @override
  void dispose() {
    _midnightRolloverTimer?.cancel();
    _midnightRolloverTimer = null;
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_tapSub?.cancel());
    unawaited(_focusBridgeSub?.cancel());
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final prefsSlice = ref.watch(
      appPreferencesProvider.select(
        (p) => (
          themeMode: p.themeMode,
          accentPreset: p.accentPreset,
        ),
      ),
    );
    final legacyThemeMode = ref.watch(themeControllerProvider);
    final effectiveThemeMode = prefsSlice.themeMode != ThemeMode.system
        ? prefsSlice.themeMode
        : legacyThemeMode;
    final authSlice = ref.watch(
      googleAuthProvider.select(
        (s) => (
          isInitializing: s.isInitializing,
          isSignedIn: s.isSignedIn,
          isOfflineAcknowledged: s.isOfflineAcknowledged,
        ),
      ),
    );

    ref.listen<String>(
      activeAccountKeyProvider,
      (previous, next) {
        if (previous == null || previous == next) return;
        unawaited(
          ref
              .read(scoreboardSyncServiceProvider)
              .clearCachedSquadStateAndCancelStreams(),
        );
        _router.go('/');
        unawaited(ref.read(reminderSyncCoordinatorProvider).start());
        unawaited(ref.read(focusControllerProvider.future));
        ref.invalidate(todayGoalProvider);
        ref.invalidate(todayFocusSecondsProvider);
        ref.invalidate(todayRemindersProvider);
        ref.invalidate(scoreboardDashboardProvider);
        ref.invalidate(localDatabaseStatsProvider);
      },
    );

    final showGate = GoogleSignInGateScreen.shouldShowGateForFlags(
      isInitializing: authSlice.isInitializing,
      isSignedIn: authSlice.isSignedIn,
      isOfflineAcknowledged: authSlice.isOfflineAcknowledged,
    );

    return MaterialApp.router(
      title: AppConstants.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(prefsSlice.accentPreset),
      darkTheme: AppTheme.dark(prefsSlice.accentPreset),
      themeMode: effectiveThemeMode,
      routerConfig: _router,
      builder: (context, child) {
        return ListenableBuilder(
          listenable: _router.routeInformationProvider,
          builder: (context, _) {
            final currentPath =
                _router.routeInformationProvider.value.uri.path;
            if (currentPath == '/splash') {
              return child ?? const SizedBox.shrink();
            }
            return AnimatedSwitcher(
              duration: const Duration(milliseconds: 450),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeOutCubic,
              child: showGate
                  ? const GoogleSignInGateScreen(
                      key: ValueKey('google_sign_in_gate'),
                    )
                  : KeyedSubtree(
                      key: const ValueKey('flow_mode_shell'),
                      child: child ?? const SizedBox.shrink(),
                    ),
            );
          },
        );
      },
    );
  }
}
