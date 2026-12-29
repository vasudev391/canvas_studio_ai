import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../view_model/chats_view_model.dart';

/// Instead of a chat's page while the list loads, when it can't be loaded, or
/// when the chat is gone.
class NoChat extends ConsumerWidget {
  const NoChat({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chats = ref.watch(chatsViewModelProvider);
    if (chats.isLoading) return const Center(child: SizedBox(width: 280, child: SkeletonLines(count: 6)));
    if (chats.hasError) return ErrorPanel(error: chats.error!, onRetry: () => ref.invalidate(chatsViewModelProvider));
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('This chat doesn’t exist any more.', style: TextStyle(color: StudioColors.of(context).text2)),
        const SizedBox(height: 12),
        StudioButton(label: 'Start a new chat', onPressed: () => context.go(Routes.newChat)),
      ]),
    );
  }
}

/// Shows [child] once the chat's screens are here, and fetches them if needed.
class ScreensLoader extends ConsumerWidget {
  const ScreensLoader({super.key, required this.chatId, required this.child});
  final String chatId;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(chatByIdProvider(chatId).select((c) => c?.partial ?? false))) return child;
    final loading = ref.watch(chatScreensProvider(chatId));
    if (loading.hasError && !loading.isLoading) {
      return Center(child: SingleChildScrollView(child: ErrorPanel(error: loading.error!, onRetry: () => ref.invalidate(chatScreensProvider(chatId)))));
    }
    return const Center(child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2)));
  }
}
