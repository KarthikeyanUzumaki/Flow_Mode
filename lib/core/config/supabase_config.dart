/// Compile-time Supabase configuration injected via `--dart-define`.
///
/// Provide values at build/run time with:
/// `--dart-define=SUPABASE_URL=https://your-project.supabase.co`
/// `--dart-define=SUPABASE_ANON_KEY=your-anon-key`
///
/// Placeholder defaults ensure offline builds and tests succeed even when
/// `--dart-define` values are not supplied.
abstract final class SupabaseConfig {
  static const String _placeholderUrl = 'https://YOUR_PROJECT_ID.supabase.co';
  static const String _placeholderAnonKey = 'YOUR_SUPABASE_ANON_KEY';

  static const String url = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: _placeholderUrl,
  );

  static const String anonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue: _placeholderAnonKey,
  );

  /// Returns `true` only when real Supabase credentials have been provided.
  static bool get isConfigured {
    final trimmedUrl = url.trim();
    final trimmedKey = anonKey.trim();
    return trimmedUrl.isNotEmpty &&
        trimmedKey.isNotEmpty &&
        trimmedUrl != _placeholderUrl &&
        trimmedKey != _placeholderAnonKey &&
        (trimmedUrl.startsWith('https://') || trimmedUrl.startsWith('http://'));
  }
}
