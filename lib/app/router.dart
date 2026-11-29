import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../features/calendar/presentation/calendar_screen.dart';
import '../features/calendar/presentation/timeline_screen.dart';
import '../features/focus/presentation/focus_screen.dart';
import '../features/leaderboard/leaderboard_screen.dart';
import '../features/progress/presentation/progress_screen.dart';
import '../features/settings/presentation/settings_screen.dart';
import '../features/tasks/presentation/tasks_screen.dart';
import '../features/today/presentation/today_screen.dart';
import '../shared/widgets/flow_shell_scaffold.dart';
import 'presentation/animated_splash_screen.dart';

/// Application route configuration with 4 persistent bottom-navigation branches.
GoRouter createAppRouter({
  String initialLocation = '/splash',
  GlobalKey<NavigatorState>? navigatorKey,
}) {
  final rootKey = navigatorKey ?? GlobalKey<NavigatorState>(debugLabel: 'root');

  return GoRouter(
    navigatorKey: rootKey,
    initialLocation: initialLocation,
    routes: [
      GoRoute(
        path: '/',
        redirect: (_, _) => '/today',
      ),
      // Splash screen – top‑level so it cannot be part of the shell back‑stack.
      GoRoute(
        path: '/splash',
        builder: (context, state) => const AnimatedSplashScreen(),
      ),
      // Main app shell with bottom navigation.
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return FlowShellScaffold(navigationShell: navigationShell);
        },
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/today',
                builder: (context, state) => const TodayScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/tasks',
                builder: (context, state) => const TasksScreen(),
                routes: [
                  GoRoute(
                    path: 'calendar',
                    builder: (context, state) => const CalendarScreen(),
                  ),
                  GoRoute(
                    path: 'timeline',
                    builder: (context, state) => const TimelineScreen(),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/progress',
                builder: (context, state) => const ProgressScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/settings',
                builder: (context, state) => const SettingsScreen(),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        parentNavigatorKey: rootKey,
        path: '/focus',
        builder: (context, state) => FocusScreen(
          initialTaskId: state.uri.queryParameters['taskId'],
        ),
      ),
      GoRoute(
        parentNavigatorKey: rootKey,
        path: '/scoreboard',
        builder: (context, state) => const LeaderboardScreen(),
      ),
      GoRoute(
        parentNavigatorKey: rootKey,
        path: '/leaderboard',
        builder: (context, state) => const LeaderboardScreen(),
      ),
    ],
  );
}
