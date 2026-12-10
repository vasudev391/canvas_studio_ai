import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../data/models/models.dart';
import '../../ai_model/view_model/ai_model_view_model.dart';
import '../../chat/view_model/chats_view_model.dart';

// ------------------------------------------------------- Preview settings

enum PreviewDevice { mobile, tablet, desktop }

extension PreviewDeviceX on PreviewDevice {
  String get label => switch (this) {
        PreviewDevice.mobile => 'Mobile',
        PreviewDevice.tablet => 'Tablet',
        PreviewDevice.desktop => 'Desktop',
      };
  Size get size => switch (this) {
        PreviewDevice.mobile => const Size(360, 760),
        PreviewDevice.tablet => const Size(800, 600),
        PreviewDevice.desktop => const Size(1180, 720),
      };
}

class PreviewSettings {
  const PreviewSettings({this.device = PreviewDevice.mobile, this.zoom = 1, this.chatPanelOpen = true});
  final PreviewDevice device;
  final double zoom;
  final bool chatPanelOpen;
  PreviewSettings copyWith({PreviewDevice? device, double? zoom, bool? chatPanelOpen}) =>
      PreviewSettings(device: device ?? this.device, zoom: zoom ?? this.zoom, chatPanelOpen: chatPanelOpen ?? this.chatPanelOpen);
}

/// Device size, zoom and chat panel: kept when you switch chats.
class PreviewSettingsViewModel extends Notifier<PreviewSettings> {
  @override
  PreviewSettings build() => const PreviewSettings();
  void setDevice(PreviewDevice d) => state = state.copyWith(device: d);
  void setZoom(double z) => state = state.copyWith(zoom: z.clamp(0.5, 1.5).toDouble());
  void toggleChatPanel() => state = state.copyWith(chatPanelOpen: !state.chatPanelOpen);
}

final previewSettingsProvider = NotifierProvider<PreviewSettingsViewModel, PreviewSettings>(PreviewSettingsViewModel.new);

// ------------------------------------------------------- Workspace (chat)

class WorkspaceState {
  const WorkspaceState({this.selected, this.viewingRevisionId, this.generating = false, this.error});
  final String? selected; // component picked in the preview
  final String? viewingRevisionId; // null = latest
  final bool generating;
  final String? error;

  WorkspaceState copyWith({Object? selected = _keep, Object? viewingRevisionId = _keep, bool? generating, Object? error = _keep}) => WorkspaceState(
        selected: selected == _keep ? this.selected : selected as String?,
        viewingRevisionId: viewingRevisionId == _keep ? this.viewingRevisionId : viewingRevisionId as String?,
        generating: generating ?? this.generating,
        error: error == _keep ? this.error : error as String?,
      );
  static const _keep = Object();
}

/// Everything the workspace does for one chat: send prompts, stream the
/// generation in, pick components, view/restore revisions.
class WorkspaceViewModel extends Notifier<WorkspaceState> {
  WorkspaceViewModel(this.chatId);
  final String chatId;

  @override
  WorkspaceState build() => const WorkspaceState();

  ChatsViewModel get _chats => ref.read(chatsViewModelProvider.notifier);
  Chat? get _chat => _chats.byId(chatId);

  void select(String? component) => state = state.copyWith(selected: component);
  void viewRevision(String? id) => state = state.copyWith(viewingRevisionId: id);
  void clearError() => state = state.copyWith(error: null);

  Future<void> send(String prompt) async {
    final text = prompt.trim();
    final chat = _chat;
    if (text.isEmpty || state.generating || chat == null) return;
    // Make sure the provider list has loaded, then use the active model.
    final llm = (await ref.read(aiModelsViewModelProvider.future)).active;
    if (!ref.mounted) return;
    if (llm == null) {
      state = state.copyWith(error: 'No AI model is set up. Add one in Settings → AI model.');
      return;
    }
    final target = state.selected;
    const pending = ChatMessage(sender: Sender.ai, text: '', pending: true);
    _chats.modify(chatId, (c) => c.copyWith(messages: [...c.messages, ChatMessage(sender: Sender.user, text: text), pending]));
    state = state.copyWith(generating: true, error: null);

    void setLast(ChatMessage Function(ChatMessage) f) =>
        _chats.modify(chatId, (c) => c.copyWith(messages: [...c.messages.take(c.messages.length - 1), f(c.messages.last)]));

    try {
      final stream = ref.read(chatRepositoryProvider).generate(
            chatId: chatId,
            prompt: text,
            selectedComponent: target,
            currentLayout: chat.current?.layout,
            providerId: llm.id,
          );
      await for (final e in stream) {
        if (!ref.mounted) return;
        if (!e.isDone) {
          setLast((m) => m.copyWith(steps: [...m.steps.map((s) => s.finished()), GenStep(e.step!)]));
        } else {
          setLast((m) => m.copyWith(
                text: e.reply,
                revision: e.revision!.id,
                reused: e.reused,
                steps: m.steps.map((s) => s.finished()).toList(),
                pending: false,
              ));
          _chats.modify(chatId, (c) => c.copyWith(
                revisions: c.revisions.any((r) => r.id == e.revision!.id) ? c.revisions : [...c.revisions, e.revision!],
                updated: DateTime.now(),
              ));
          state = state.copyWith(viewingRevisionId: null);
        }
      }
    } catch (e) {
      if (!ref.mounted) return;
      setLast((m) => m.copyWith(text: 'That didn’t work: $e', pending: false));
      state = state.copyWith(error: e.toString());
    } finally {
      if (ref.mounted) state = state.copyWith(generating: false);
    }
  }

  /// Restoring never overwrites: the server adds a new revision.
  Future<void> restore(String revisionId) async {
    final rev = await ref.read(chatRepositoryProvider).restore(chatId, revisionId);
    if (!ref.mounted) return;
    _chats.modify(chatId, (c) => c.copyWith(revisions: c.revisions.any((r) => r.id == rev.id) ? c.revisions : [...c.revisions, rev]));
    state = state.copyWith(viewingRevisionId: null);
  }

  Future<void> undo() async {
    final main = (_chat?.revisions ?? const <Revision>[]).where((r) => !r.alternative).toList();
    if (main.length < 2) return;
    await restore(main[main.length - 2].id);
  }

  Future<void> regenerate() => send('Regenerate the last change with a different layout');
}

final workspaceViewModelProvider = NotifierProvider.family<WorkspaceViewModel, WorkspaceState, String>(WorkspaceViewModel.new);

/// The revision on screen: the one being viewed, else the latest.
final shownRevisionProvider = Provider.family<Revision?, String>((ref, chatId) {
  final chat = ref.watch(chatByIdProvider(chatId));
  if (chat == null) return null;
  final viewing = ref.watch(workspaceViewModelProvider(chatId).select((s) => s.viewingRevisionId));
  return chat.revisions.where((r) => r.id == viewing).firstOrNull ?? chat.current;
});
