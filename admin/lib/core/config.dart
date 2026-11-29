/// Build-time configuration. Override with --dart-define, e.g.
/// flutter run -d chrome --dart-define=API_BASE_URL=http://localhost:8787
class AdminConfig {
  static const apiBaseUrl = String.fromEnvironment('API_BASE_URL', defaultValue: 'https://rabbit-ai-api.onrender.com');

  /// Sign out after this much time without any pointer or keyboard input.
  static const idleTimeout = Duration(minutes: 15);

  /// Warn this long before the idle sign-out.
  static const idleWarning = Duration(minutes: 1);
}
