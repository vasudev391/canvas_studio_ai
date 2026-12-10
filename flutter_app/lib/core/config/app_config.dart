/// App settings read at build time with --dart-define, e.g.
///
///   flutter run -d linux \
///     --dart-define=USE_MOCK=false \
///     --dart-define=API_BASE_URL=http://10.0.0.5:8000
///
/// With no flags the app runs on mock data, so the UI works before the
/// backend exists.
class AppConfig {
  const AppConfig({required this.apiBaseUrl, required this.useMock, this.timeout = const Duration(seconds: 120)});

  final String apiBaseUrl;
  final bool useMock;

  /// Generation on a local 27B model can be slow, so the default is generous.
  final Duration timeout;

  factory AppConfig.fromEnvironment() => const AppConfig(
        apiBaseUrl: String.fromEnvironment('API_BASE_URL', defaultValue: 'http://localhost:8000'),
        useMock: bool.fromEnvironment('USE_MOCK', defaultValue: true),
      );
}
