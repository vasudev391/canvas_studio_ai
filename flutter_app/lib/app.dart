import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/di/providers.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/studio_colors.dart';
import 'core/widgets/common.dart' show Breakpoints;
import 'core/router/routes.dart';
import 'features/settings/view_model/settings_view_model.dart';
import 'features/workspace/view_model/notices_view_model.dart';

class StudioApp extends ConsumerStatefulWidget {
  const StudioApp({super.key});

  @override
  ConsumerState<StudioApp> createState() => _StudioAppState();
}

class _StudioAppState extends ConsumerState<StudioApp> {
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  late final _places = ref.read(routerProvider).routerDelegate;

  void _moved() {
    final path = _places.currentConfiguration.uri.path;
    // Not now: the pages may be building.
    Future.microtask(() => mounted ? ref.read(noticesProvider.notifier).opened(Routes.chatIn(path)) : null);
  }

  void _tell(ChatNotice n) {
    final at = _messenger.currentContext;
    if (at == null) return;
    final width = MediaQuery.sizeOf(at).width;
    _messenger.currentState!
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        // In the corner, beside the chat box and its Send button.
        margin: width < Breakpoints.phone ? null : EdgeInsets.fromLTRB(12, 0, width - 332, 12),
        behavior: SnackBarBehavior.floating,
        content: Text(n.text, maxLines: 2, overflow: TextOverflow.ellipsis),
        duration: const Duration(seconds: 8),
        persist: false,
        action: SnackBarAction(label: 'Open', onPressed: () => ref.read(routerProvider).go(Routes.chat(n.chatId))),
      ));
  }

  @override
  void dispose() {
    _places.removeListener(_moved);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    ref.read(fileDropsProvider); // from the start: a file dropped on any page must not replace the app
    _places.addListener(_moved);
  }

  @override
  Widget build(BuildContext context) {
    final appearance = ref.watch(settingsViewModelProvider.select((s) => s.appearance));
    ref.listen(noticesProvider.select((s) => s.latest), (_, n) => n == null ? null : _tell(n));
    return MaterialApp.router(
      scaffoldMessengerKey: _messenger,
      title: 'NJGroup AI UI Studio',
      debugShowCheckedModeBanner: false,
      theme: buildStudioTheme(Brightness.light, colors: appearance == Appearance.nj ? StudioColors.nj : null),
      darkTheme: buildStudioTheme(Brightness.dark),
      themeMode: appearance.themeMode,
      themeAnimationDuration: const Duration(milliseconds: 250),
      routerConfig: ref.watch(routerProvider),
    );
  }
}
