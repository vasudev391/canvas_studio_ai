import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/di/providers.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'features/settings/view_model/settings_view_model.dart';

class StudioApp extends ConsumerStatefulWidget {
  const StudioApp({super.key});

  @override
  ConsumerState<StudioApp> createState() => _StudioAppState();
}

class _StudioAppState extends ConsumerState<StudioApp> {
  @override
  void initState() {
    super.initState();
    ref.read(fileDropsProvider); // from the start: a file dropped on any page must not replace the app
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
