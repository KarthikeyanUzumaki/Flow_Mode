import 'package:flow_mode/app/presentation/animated_splash_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

GoRouter _makeRouter() {
  return GoRouter(
    initialLocation: '/splash',
    routes: [
      GoRoute(
        path: '/splash',
        builder: (context, state) => const AnimatedSplashScreen(),
      ),
      GoRoute(
        path: '/today',
        builder: (context, state) =>
            const Scaffold(body: Center(child: Text('Today'))),
      ),
    ],
  );
}

Widget _buildApp({
  bool disableAnimations = false,
  Brightness brightness = Brightness.light,
}) {
  final router = _makeRouter();
  return ProviderScope(
    child: MediaQuery(
      data: MediaQueryData(disableAnimations: disableAnimations),
      child: MaterialApp.router(
        theme: ThemeData(brightness: brightness),
        routerConfig: router,
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AnimatedSplashScreen.skipInTests = false;
  });

  group('AnimatedSplashScreen Logo Construction', () {
    testWidgets('uses exact light and dark theme background colors', (
      tester,
    ) async {
      await tester.pumpWidget(_buildApp(brightness: Brightness.light));
      await tester.pump();
      final lightScaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(lightScaffold.backgroundColor, const Color(0xFFF5F5F3));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      await tester.pumpWidget(_buildApp(brightness: Brightness.dark));
      await tester.pump();
      final darkScaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(darkScaffold.backgroundColor, const Color(0xFF151515));
    });

    testWidgets('renders CustomPaint logo construction and reveals Flow Mode after settling', (
      tester,
    ) async {
      await tester.pumpWidget(_buildApp());
      await tester.pump();
      expect(find.byType(CustomPaint), findsWidgets);

      // Wordmark remains hidden prior to settling (0.70 of 2100ms = 1470ms).
      await tester.pump(const Duration(milliseconds: 1200));
      final earlyOpacity = tester.widget<Opacity>(find.byType(Opacity));
      expect(earlyOpacity.opacity, 0.0);

      // Wordmark reveals smoothly after the logo settles (0.70 - 0.87 of 2100ms).
      await tester.pump(const Duration(milliseconds: 650));
      final revealedOpacity = tester.widget<Opacity>(find.byType(Opacity));
      expect(revealedOpacity.opacity, greaterThan(0.9));
      expect(find.text('Flow Mode'), findsOneWidget);
    });

    testWidgets('navigates to Today after 2.1-second animation completes', (
      tester,
    ) async {
      await tester.pumpWidget(_buildApp());
      await tester.pumpAndSettle(const Duration(milliseconds: 2600));
      expect(find.text('Today'), findsOneWidget);
    });

    testWidgets('skips animation when reduced-motion is enabled', (
      tester,
    ) async {
      await tester.pumpWidget(_buildApp(disableAnimations: true));
      await tester.pumpAndSettle();
      expect(find.text('Today'), findsOneWidget);
    });
  });
}
