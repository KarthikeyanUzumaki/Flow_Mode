import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/services/focus_bridge_service.dart';
import '../core/services/notification_service.dart';
import '../core/services/reminder_sync_coordinator.dart';
import '../core/services/supabase_sync_service.dart';
import '../features/calendar/presentation/calendar_providers.dart';
import '../features/focus/presentation/focus_providers.dart';
import '../features/settings/presentation/theme_controller.dart';
import '../features/tasks/data/task_repository.dart';
import '../features/tasks/presentation/widgets/task_detail_sheet.dart';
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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _router = createAppRouter(navigatorKey: _navigatorKey);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_bootstrapPlatformIntegrations());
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
    if (state == AppLifecycleState.resumed && mounted) {
      unawaited(
        ref
            .read(reminderSyncCoordinatorProvider)
            .handleAppResumedOrTimezoneChanged(),
      );
      unawaited(
        ref.read(focusControllerProvider.notifier).reconcileFromNative(),
      );
      unawaited(
        ref
            .read(supabaseSyncServiceProvider)
            .pullIncomingTasks(respectCooldown: true),
      );
    }
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    if (mounted) {
      unawaited(
        ref
            .read(reminderSyncCoordinatorProvider)
            .handleAppResumedOrTimezoneChanged(),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_tapSub?.cancel());
    unawaited(_focusBridgeSub?.cancel());
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeControllerProvider);

    return MaterialApp.router(
      title: AppConstants.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: themeMode,
      routerConfig: _router,
    );
  }
}
