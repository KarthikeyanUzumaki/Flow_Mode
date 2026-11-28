import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'floating_surface_style.dart';

/// Root 4-tab floating bottom navigation shell for Flow Mode.
class FlowShellScaffold extends StatelessWidget {
  const FlowShellScaffold({
    super.key,
    required this.navigationShell,
  });

  final StatefulNavigationShell navigationShell;

  void _onDestinationSelected(int index) {
    navigationShell.goBranch(
      index,
      initialLocation: index == navigationShell.currentIndex,
    );
  }

  @override
  Widget build(BuildContext context) {
    const pillRadius = FloatingSurfaceStyle.borderRadius;

    return Scaffold(
      body: navigationShell,
      bottomNavigationBar: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: FloatingSurfaceStyle.bottomMargin),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            FloatingSurfaceStyle.horizontalMargin,
            0,
            FloatingSurfaceStyle.horizontalMargin,
            FloatingSurfaceStyle.bottomMargin,
          ),
          child: RepaintBoundary(
            child: DecoratedBox(
              decoration: FloatingSurfaceStyle.pillDecoration(context),
              child: ClipRRect(
                borderRadius: pillRadius,
                child: NavigationBar(
                  selectedIndex: navigationShell.currentIndex,
                  onDestinationSelected: _onDestinationSelected,
                  destinations: const <NavigationDestination>[
                    NavigationDestination(
                      icon: Icon(Icons.wb_sunny_outlined),
                      selectedIcon: Icon(Icons.wb_sunny_rounded),
                      label: 'Today',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.check_circle_outline_rounded),
                      selectedIcon: Icon(Icons.check_circle_rounded),
                      label: 'Tasks',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.insights_outlined),
                      selectedIcon: Icon(Icons.insights_rounded),
                      label: 'Progress',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.tune_outlined),
                      selectedIcon: Icon(Icons.tune_rounded),
                      label: 'Settings',
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
