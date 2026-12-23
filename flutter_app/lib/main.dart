import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/di/providers.dart';
import 'core/monitoring/error_reporter.dart';

/// Entry point for every platform (Android, iOS, web, Windows, macOS, Linux).
///
/// The ProviderContainer is the dependency-injection container: every service
/// and ViewModel lives in it. Tests and other builds can pass `overrides:` to
/// swap a service (for example a fake data source).
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final container = ProviderContainer(observers: const [ErrorObserver()]);
  final config = container.read(appConfigProvider);
  if (!config.localMode) {
    errorReporter = ErrorReporter(client: container.read(httpClientProvider), config: config, tokens: container.read(tokenStoreProvider))..install();
  }
  runApp(UncontrolledProviderScope(container: container, child: const StudioApp()));
}
