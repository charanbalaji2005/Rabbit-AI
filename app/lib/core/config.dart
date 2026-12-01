/// Build-time configuration. Override with --dart-define, e.g.
/// flutter run --dart-define=API_BASE_URL=http://localhost:8787
class AppConfig {
  /// Installed version: keep in sync with `version:` in pubspec.yaml.
  static const appVersion = '1.1.0';

  /// GitHub repo whose releases carry the APK (used for update checks).
  static const releasesRepo = 'charanbalaji2005/Rabbit-AI';

  static const apiBaseUrl = String.fromEnvironment('API_BASE_URL', defaultValue: 'https://rabbit-ai-api.onrender.com');

  /// Google OAuth *Web* client ID. Android/iOS use it so the ID token's audience
  /// matches the client ID the backend verifies against.
  static const googleServerClientId = String.fromEnvironment('GOOGLE_SERVER_CLIENT_ID',
      defaultValue: '644632951361-lrjmck8mkvqt8ekiveju75pletd8b9g8.apps.googleusercontent.com');

  /// Google OAuth iOS client ID (also add its reversed form as a URL scheme in Info.plist).
  static const googleIosClientId = String.fromEnvironment('GOOGLE_IOS_CLIENT_ID');

  static String get publicApiBase => '$apiBaseUrl/api/v1';
}
