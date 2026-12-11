import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';

/// Entry point for every platform (Android, iOS, web, Windows, macOS, Linux).
///
/// ProviderScope is the dependency-injection container: every service and
/// ViewModel lives in it. Tests and other builds can pass `overrides:` to
/// swap a service (for example a fake data source).
void main() {
  runApp(const ProviderScope(child: StudioApp()));
}
