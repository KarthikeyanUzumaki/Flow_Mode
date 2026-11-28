import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flow_mode/app/app.dart';
import 'package:flow_mode/app/theme/app_colors.dart';
import 'package:flow_mode/core/database/app_database.dart';
import 'package:flow_mode/core/database/database_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app_helpers.dart';

void main() {
  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    await skipSplashForTesting();
  });

  Future<void> pumpApp(
    WidgetTester tester, {
    Size size = const Size(412, 915),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final db = AppDatabase.forTesting(NativeDatabase.memory());

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWith((ref) {
            ref.onDispose(db.close);
            return db;
          }),
        ],
        child: const FlowModeApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> disposeTree(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  }

  testWidgets('navigates across all 4 tabs and Focus Mode route', (tester) async {
    await pumpApp(tester);

    // Starts on Today dashboard with the top-left account avatar in the header.
    expect(find.bySemanticsLabel('Account avatar'), findsOneWidget);
    expect(find.text('FM'), findsNothing);
    expect(find.text('Daily progress'), findsOneWidget);
    expect(find.text('Tasks today'), findsOneWidget);

    // Open Focus Mode from Today Focus button and return.
    await tester.tap(find.text('Focus'));
    await tester.pumpAndSettle();
    expect(find.text('Focus Mode'), findsOneWidget);
    expect(find.text('Start Focus'), findsOneWidget);

    await tester.tap(find.byTooltip('Close Focus Mode'));
    await tester.pumpAndSettle();
    expect(find.text('Daily progress'), findsOneWidget);

    // Switch to Tasks tab.
    await tester.tap(find.text('Tasks'));
    await tester.pumpAndSettle();
    expect(find.text('Categories'), findsOneWidget);

    // Switch to Progress tab.
    await tester.tap(find.text('Progress'));
    await tester.pumpAndSettle();
    expect(find.text('Contribution Heatmap'), findsOneWidget);

    // Switch to Settings tab, open Appearance section, and toggle Dark & Light themes.
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Appearance'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('settings_tab_appearance')));
    await tester.pumpAndSettle();

    final darkChip = find.byKey(const ValueKey('theme_option_dark'));
    await tester.ensureVisible(darkChip);
    await tester.pumpAndSettle();
    await tester.tap(darkChip);
    await tester.pumpAndSettle();
    final darkScaffold = tester.widget<Scaffold>(find.byType(Scaffold).last);
    expect(
      Theme.of(tester.element(find.byWidget(darkScaffold))).brightness,
      Brightness.dark,
    );
    expect(
      Theme.of(tester.element(find.byWidget(darkScaffold)))
          .scaffoldBackgroundColor,
      AppColors.dark.background,
    );

    final lightChip = find.byKey(const ValueKey('theme_option_light'));
    await tester.ensureVisible(lightChip);
    await tester.pumpAndSettle();
    await tester.tap(lightChip);
    await tester.pumpAndSettle();
    final lightScaffold = tester.widget<Scaffold>(find.byType(Scaffold).last);
    expect(
      Theme.of(tester.element(find.byWidget(lightScaffold))).brightness,
      Brightness.light,
    );
    expect(
      Theme.of(tester.element(find.byWidget(lightScaffold)))
          .scaffoldBackgroundColor,
      AppColors.light.background,
    );

    await disposeTree(tester);
  });

  testWidgets('renders cleanly on compact 320px width without overflow',
      (tester) async {
    await pumpApp(tester, size: const Size(320, 640));

    for (final tabLabel in ['Today', 'Tasks', 'Progress', 'Settings']) {
      await tester.tap(find.text(tabLabel));
      await tester.pumpAndSettle();
      expect(
        tester.takeException(),
        isNull,
        reason: 'Overflow on tab $tabLabel',
      );
    }

    await disposeTree(tester);
  });
}
