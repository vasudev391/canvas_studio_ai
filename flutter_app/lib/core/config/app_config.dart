/// App settings read at build time with --dart-define.
///
/// Local mode (default): chats, projects and model settings are kept on
/// this device and the app calls your model server directly. Good for
/// testing before the backend exists.
///
/// Server mode: everything goes through the Studio backend:
///   flutter run -d chrome --dart-define=LOCAL_MODE=false \
///     --dart-define=API_BASE_URL=http://10.0.0.5:8000
class AppConfig {
  const AppConfig({required this.apiBaseUrl, required this.localMode, this.timeout = const Duration(seconds: 180)});

  final String apiBaseUrl;
  final bool localMode;

  /// Generation on a local 27B model can be slow, so the default is generous.
  final Duration timeout;

  /// Kept for older code paths: same as [localMode].
  bool get useMock => localMode;

  factory AppConfig.fromEnvironment() => const AppConfig(
        apiBaseUrl: String.fromEnvironment('API_BASE_URL', defaultValue: 'http://localhost:8000'),
        localMode: bool.fromEnvironment('LOCAL_MODE', defaultValue: bool.fromEnvironment('USE_MOCK', defaultValue: true)),
      );
}
