/// Build-time configuration for native Google Sign-In on Android.
///
/// Provide an override via `--dart-define=GOOGLE_SERVER_CLIENT_ID=...` if
/// building against a different Google Cloud Web OAuth 2.0 Client ID.
abstract final class GoogleAuthConfig {
  static const String serverClientId = String.fromEnvironment(
    'GOOGLE_SERVER_CLIENT_ID',
    defaultValue:
        '179385218330-u6l81d1gk379i8ib7qe56g8rl5qft85c.apps.googleusercontent.com',
  );

  static bool get isConfigured =>
      serverClientId.isNotEmpty && !serverClientId.startsWith('YOUR_');
}
