import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'features/settings/view_model/settings_view_model.dart';

class StudioApp extends ConsumerWidget {
  const StudioApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
