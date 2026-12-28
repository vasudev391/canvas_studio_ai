import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../data/models/models.dart';

/// All chats of the signed-in user. Shared by the sidebar, history,
/// welcome, prototypes and workspace screens so they always agree.
class ChatsViewModel extends AsyncNotifier<List<Chat>> {
  @override
  Future<List<Chat>> build() => ref.read(chatRepositoryProvider).chats();

  /// Empties the list when the person signs out (see forgetAccountData).
  void forget() => state = const AsyncData([]);

  Chat? byId(String id) {
    for (final c in state.value ?? const <Chat>[]) {
      if (c.id == id) return c;
    }
    return null;
  }

  Future<Chat> create({required String prompt, String? projectId, String? styleId, required InputKind input}) async {
    try {
      await future; // still loading: the list that arrives would replace the new chat
    } catch (_) {
      // The list can't be loaded; a new chat still works.
    }
    final chat = await ref.read(chatRepositoryProvider).create(prompt: prompt, projectId: projectId, styleId: styleId, input: input);
    state = AsyncData([chat, ...?state.value]);
    return chat;
  }

  /// Replaces one chat in memory (used while a generation streams in).
  void modify(String id, Chat Function(Chat) change) {
    final list = state.value;
    if (list == null) return;
    state = AsyncData([for (final c in list) c.id == id ? change(c) : c]);
  }

  /// Saves one chat (after a generation, rename, archive…).
  Future<void> persist(String id) async {
    final c = byId(id);
    if (c != null) await ref.read(chatRepositoryProvider).save(c);
  }

  Future<void> rename(String id, String title) async {
    if (title.trim().isEmpty) return;
    modify(id, (c) => c.copyWith(title: title.trim()));
    await persist(id);
  }

  Future<void> toggleArchived(String id) async {
    modify(id, (c) => c.copyWith(archived: !c.archived));
    await persist(id);
  }

  final _saving = <String, Future<void>>{};

  /// The reference being saved for this chat, if any: a message sent now must
  /// wait for it, or the AI would still follow the old one.
  Future<void>? savingReference(String id) => _saving[id];

  /// What this chat follows from the next message on: a project, a shared
  /// style, or nothing. Throws, with the old one back, when it can't be saved.
  Future<void> setReference(String id, {String? projectId, String? styleId, String styleName = ''}) async {
    final old = byId(id);
    if (old == null) return;
    modify(id, (c) => c.withReference(projectId: projectId, styleId: styleId, styleName: styleName));
    final save = ref.read(chatRepositoryProvider).setReference(byId(id)!, projectId: projectId, styleId: styleId);
    final settled = save.then<void>((_) {}, onError: (_) {});
    _saving[id] = settled;
    try {
      await save;
    } catch (_) {
      if (ref.mounted) modify(id, (c) => c.withReference(projectId: old.projectId, styleId: old.styleId, styleName: old.styleName));
      rethrow;
    } finally {
      if (_saving[id] == settled) _saving.remove(id);
    }
  }

  /// Adds a chat made elsewhere (a fork) to the list.
  void add(Chat chat) => state = AsyncData([chat, ...?state.value]);

  Future<void> delete(String id) async {
    state = AsyncData([for (final c in state.value ?? const <Chat>[]) if (c.id != id) c]);
    await ref.read(chatRepositoryProvider).delete(id);
  }
}

final chatsViewModelProvider = AsyncNotifierProvider<ChatsViewModel, List<Chat>>(ChatsViewModel.new);

final chatByIdProvider = Provider.family<Chat?, String>((ref, id) {
  for (final c in ref.watch(chatsViewModelProvider).value ?? const <Chat>[]) {
    if (c.id == id) return c;
  }
  return null;
});

/// Chats that have a generated screen: these are the prototypes.
final prototypesProvider = Provider<AsyncValue<List<Chat>>>((ref) => ref
    .watch(chatsViewModelProvider)
    .whenData((list) => [for (final c in list) if (c.revisions.isNotEmpty && !c.archived) c]..sort((a, b) => b.updated.compareTo(a.updated))));
