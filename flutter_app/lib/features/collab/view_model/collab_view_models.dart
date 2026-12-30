import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../core/monitoring/error_reporter.dart';
import '../../../core/network/api_client.dart';
import '../../../data/models/models.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../../projects/view_model/projects_view_model.dart';

/// Turns an error into the sentence to show (null = no error).
String _message(Object e) => e is ApiException ? e.message : '$e';

/// Runs [action]; returns null when it worked or the error to show.
Future<String?> _run(Future<void> Function() action) async {
  try {
    await action();
    return null;
  } catch (e, st) {
    reportError(e, st);
    return _message(e);
  }
}

// ------------------------------------------------------------------ Styles

/// Styles I can use: mine and everyone's, official ones first.
class StylesViewModel extends AsyncNotifier<List<DesignStyle>> {
  @override
  Future<List<DesignStyle>> build() => ref.read(collabRepositoryProvider).styles();

  /// Empties the list when the person signs out (see forgetAccountData).
  void forget() => state = const AsyncData([]);

  void _replace(DesignStyle s) => state = AsyncData([for (final x in state.value ?? const <DesignStyle>[]) x.id == s.id ? s : x]);

  Future<String?> publish({required String projectId, required String name, String description = '', required StyleVisibility visibility}) => _run(() async {
        await ref.read(collabRepositoryProvider).publish(projectId: projectId, name: name, description: description, visibility: visibility);
        ref.invalidateSelf();
      });

  Future<String?> setVisibility(String id, StyleVisibility v) => _run(() async => _replace(await ref.read(collabRepositoryProvider).update(id, visibility: v)));

  Future<String?> edit(String id, {required String name, required String description}) =>
      _run(() async => _replace(await ref.read(collabRepositoryProvider).update(id, name: name, description: description)));

  Future<String?> setOfficial(String id, bool official) => _run(() async {
        await ref.read(collabRepositoryProvider).setOfficial(id, official);
        ref.invalidateSelf(); // order changes: official first
      });

  Future<String?> delete(String id) => _run(() async {
        await ref.read(collabRepositoryProvider).deleteStyle(id);
        state = AsyncData([for (final x in state.value ?? const <DesignStyle>[]) if (x.id != id) x]);
        if (ref.read(activeStyleIdProvider) == id) ref.read(activeStyleIdProvider.notifier).clear();
        if (ref.read(chatsViewModelProvider.exists)) ref.read(chatsViewModelProvider.notifier).styleGone(id); // they now say "style removed"
      });
}

final stylesViewModelProvider = AsyncNotifierProvider<StylesViewModel, List<DesignStyle>>(StylesViewModel.new);

/// The style chosen for new chats, if it still exists.
final activeStyleProvider = Provider<DesignStyle?>((ref) {
  final id = ref.watch(activeStyleIdProvider);
  if (id == null) return null;
  return (ref.watch(stylesViewModelProvider).value ?? const <DesignStyle>[]).where((s) => s.id == id).firstOrNull;
});

// ---------------------------------------------------------- Shared with me

final sharedWithMeProvider = FutureProvider.autoDispose<List<SharedChat>>((ref) => ref.read(collabRepositoryProvider).sharedWithMe());

/// One chat someone shared with me (or my own, seen as its owner).
final sharedChatProvider = FutureProvider.autoDispose.family<SharedChat, String>((ref, id) => ref.read(collabRepositoryProvider).sharedChat(id));

/// Copies a revision into a new chat of mine and adds it to my chat list.
/// Returns the new chat, or the error to show.
Future<(Chat?, String?)> forkChat(WidgetRef ref, String chatId, {String? revision}) async {
  try {
    final chat = await ref.read(collabRepositoryProvider).fork(chatId, revision: revision);
    ref.read(chatsViewModelProvider.notifier).add(chat);
    return (chat, null);
  } catch (e, st) {
    reportError(e, st);
    return (null, _message(e));
  }
}

// ------------------------------------------------------------------ Shares

/// Who one of my chats is shared with.
class SharesViewModel extends AsyncNotifier<List<ChatShare>> {
  SharesViewModel(this.chatId);
  final String chatId;

  @override
  Future<List<ChatShare>> build() => ref.read(collabRepositoryProvider).shares(chatId);

  Future<String?> share(String email, SharePermission permission) => _run(() async {
        final s = await ref.read(collabRepositoryProvider).share(chatId, email, permission);
        final rest = [for (final x in state.value ?? const <ChatShare>[]) if (x.id != s.id) x];
        state = AsyncData([...rest, s]);
      });

  Future<String?> unshare(String shareId) => _run(() async {
        await ref.read(collabRepositoryProvider).unshare(shareId);
        state = AsyncData([for (final x in state.value ?? const <ChatShare>[]) if (x.id != shareId) x]);
      });
}

final sharesViewModelProvider = AsyncNotifierProvider.autoDispose.family<SharesViewModel, List<ChatShare>, String>(SharesViewModel.new);

// --------------------------------------------------------------- Approvals

/// Who approved which version of one chat's screens.
class ApprovalsViewModel extends AsyncNotifier<List<Approval>> {
  ApprovalsViewModel(this.chatId);
  final String chatId;

  @override
  Future<List<Approval>> build() => ref.read(collabRepositoryProvider).approvals(chatId);

  Future<String?> approve(String revision, {required bool approved}) => _run(() async {
        final all = await ref.read(collabRepositoryProvider).approve(chatId, revision, approved: approved);
        if (ref.mounted) state = AsyncData(all);
      });
}

final approvalsViewModelProvider = AsyncNotifierProvider.autoDispose.family<ApprovalsViewModel, List<Approval>, String>(ApprovalsViewModel.new);

// ---------------------------------------------------------------- Comments

/// Comments on one chat, oldest first. Replies point at their parent.
class CommentsViewModel extends AsyncNotifier<List<ChatComment>> {
  CommentsViewModel(this.chatId);
  final String chatId;

  @override
  Future<List<ChatComment>> build() => ref.read(collabRepositoryProvider).comments(chatId);

  List<ChatComment> get _list => state.value ?? const <ChatComment>[];
  void _replace(ChatComment c) => state = AsyncData([for (final x in _list) x.id == c.id ? c : x]);

  Future<String?> add(String body, {String? revision, String? parentId, double? x, double? y}) => _run(() async {
        final c = await ref.read(collabRepositoryProvider).comment(chatId, body, revision: revision, parentId: parentId, x: x, y: y);
        state = AsyncData([..._list, c]);
      });

  Future<String?> setResolved(String id, bool resolved) => _run(() async => _replace(await ref.read(collabRepositoryProvider).setResolved(id, resolved)));

  /// Resolves several at once (after they became a prompt).
  Future<String?> resolveAll(Iterable<String> ids) => _run(() async {
        for (final id in ids) {
          _replace(await ref.read(collabRepositoryProvider).setResolved(id, true));
        }
      });

  Future<String?> delete(String id) => _run(() async {
        await ref.read(collabRepositoryProvider).deleteComment(id);
        state = AsyncData([for (final x in _list) if (x.id != id && x.parentId != id) x]);
      });
}

final commentsViewModelProvider = AsyncNotifierProvider.autoDispose.family<CommentsViewModel, List<ChatComment>, String>(CommentsViewModel.new);

/// Open top-level comments: what "Turn into a prompt" sends.
final openCommentsProvider = Provider.autoDispose.family<List<ChatComment>, String>((ref, chatId) => [
      for (final c in ref.watch(commentsViewModelProvider(chatId)).value ?? const <ChatComment>[])
        if (!c.resolved && c.parentId == null) c,
    ]);
