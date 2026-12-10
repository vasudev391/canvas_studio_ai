import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../data/models/models.dart';

/// All chats of the signed-in user. Shared by the sidebar, history,
/// welcome and workspace screens so they always agree.
class ChatsViewModel extends AsyncNotifier<List<Chat>> {
  @override
  Future<List<Chat>> build() => ref.read(chatRepositoryProvider).chats();

  Chat? byId(String id) {
    for (final c in state.value ?? const <Chat>[]) {
      if (c.id == id) return c;
    }
    return null;
  }

  Future<Chat> create({required String prompt, required String projectId, required InputKind input}) async {
    final chat = await ref.read(chatRepositoryProvider).create(prompt: prompt, projectId: projectId, input: input);
    state = AsyncData([chat, ...?state.value]);
    return chat;
  }

  /// Replaces one chat in memory (used while a generation streams in).
  void modify(String id, Chat Function(Chat) change) {
    final list = state.value;
    if (list == null) return;
    state = AsyncData([for (final c in list) c.id == id ? change(c) : c]);
  }

  Future<void> rename(String id, String title) async {
    if (title.trim().isEmpty) return;
    modify(id, (c) => c.copyWith(title: title.trim()));
    await ref.read(chatRepositoryProvider).rename(id, title.trim());
  }

  Future<void> toggleArchived(String id) async {
    final c = byId(id);
    if (c == null) return;
    modify(id, (c) => c.copyWith(archived: !c.archived));
    await ref.read(chatRepositoryProvider).setArchived(id, !c.archived);
  }

  Future<void> delete(String id) async {
    state = AsyncData([for (final c in state.value ?? const <Chat>[]) if (c.id != id) c]);
    await ref.read(chatRepositoryProvider).delete(id);
  }
}

final chatsViewModelProvider = AsyncNotifierProvider<ChatsViewModel, List<Chat>>(ChatsViewModel.new);

/// One chat by id, or null if it isn't loaded / doesn't exist.
final chatByIdProvider = Provider.family<Chat?, String>((ref, id) {
  for (final c in ref.watch(chatsViewModelProvider).value ?? const <Chat>[]) {
    if (c.id == id) return c;
  }
  return null;
});
