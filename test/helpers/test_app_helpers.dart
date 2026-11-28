// test/helpers/test_app_helpers.dart
//
// Utilities shared across widget/integration tests.
// Sets AnimatedSplashScreen.skipInTests so existing app-level tests jump
// straight to /today without waiting for the 2-second splash animation.

import 'package:flow_mode/app/presentation/animated_splash_screen.dart';
import 'package:flow_mode/features/auth/presentation/google_sign_in_gate_screen.dart';

/// Call this in [setUpAll] or [setUp] in any test that pumps [FlowModeApp].
Future<void> skipSplashForTesting() async {
  AnimatedSplashScreen.skipInTests = true;
  GoogleSignInGateScreen.skipInTests = true;
}
