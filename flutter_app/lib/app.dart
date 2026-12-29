import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/di/providers.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/view_model/session_view_model.dart';
import 'features/settings/view_model/settings_view_model.dart';

class StudioApp extends ConsumerStatefulWidget {
  const StudioApp({super.key});

  @override
  ConsumerState<StudioApp> createState() => _StudioAppState();
}

class _StudioAppState extends ConsumerState<StudioApp> {
  Timer? _clock;

  /// Signs out when the hour is over. It looks at the clock again and again
  /// instead of waiting once, because a sleeping computer stops timers.
  void _watch(DateTime? ends) {
    _clock?.cancel();
    if (ends == null) return;
    final left = ends.difference(DateTime.now());
    if (left <= Duration.zero) {
      ref.read(sessionViewModelProvider.notifier).end();
      return;
    }
    const often = Duration(seconds: 20);
    _clock = Timer(left < often ? left : often, () => _watch(ends));
  }

  @override
  void initState() {
    super.initState();
    ref.read(fileDropsProvider); // from the start: a file dropped on any page must not replace the app
    ref.listenManual(sessionViewModelProvider.select((s) => s.signedIn ? s.ends : null), (_, ends) => _watch(ends), fireImmediately: true);
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(settingsViewModelProvider.select((s) => s.themeMode));
    return MaterialApp.router(
      title: 'NJGroup AI UI Studio',
      debugShowCheckedModeBanner: false,
      theme: buildStudioTheme(Brightness.light),
      darkTheme: buildStudioTheme(Brightness.dark),
      themeMode: themeMode,
      themeAnimationDuration: const Duration(milliseconds: 250),
      routerConfig: ref.watch(routerProvider),
    );
  }
}
