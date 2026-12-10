import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../core/network/api_client.dart';
import '../../../data/models/models.dart';
import '../../../services/file_service.dart';
import '../../ai_model/view_model/ai_model_view_model.dart';
import '../../auth/view_model/session_view_model.dart';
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
  const WorkspaceState({this.viewingRevisionId, this.generating = false, this.received = 0, this.attachments = const [], this.picking = false, this.error});
  final String? viewingRevisionId; // null = latest
  final bool generating;
  final int received; // characters streamed in so far
  final List<Attachment> attachments; // waiting to be sent with the next message
  final bool picking;
  final String? error;

  WorkspaceState copyWith({Object? viewingRevisionId = _keep, bool? generating, int? received, List<Attachment>? attachments, bool? picking, Object? error = _keep}) => WorkspaceState(
        viewingRevisionId: viewingRevisionId == _keep ? this.viewingRevisionId : viewingRevisionId as String?,
        generating: generating ?? this.generating,
        received: received ?? this.received,
        attachments: attachments ?? this.attachments,
        picking: picking ?? this.picking,
        error: error == _keep ? this.error : error as String?,
      );
  static const _keep = Object();
}

/// Everything the workspace does for one chat: attach files, send prompts,
/// stream the model's answer in, view/restore revisions.
class WorkspaceViewModel extends Notifier<WorkspaceState> {
  WorkspaceViewModel(this.chatId);
  final String chatId;

  @override
  WorkspaceState build() => const WorkspaceState();

  ChatsViewModel get _chats => ref.read(chatsViewModelProvider.notifier);
  Chat? get _chat => _chats.byId(chatId);

  void viewRevision(String? id) => state = state.copyWith(viewingRevisionId: id);
  void clearError() => state = state.copyWith(error: null);

  /// Opens the file chooser; picked files wait in the composer.
  Future<void> pickFiles({PickKind kind = PickKind.any}) async {
    if (state.picking) return;
    state = state.copyWith(picking: true);
    try {
      final files = await ref.read(fileServiceProvider).pick(kind: kind);
      if (ref.mounted) state = state.copyWith(attachments: [...state.attachments, ...files], picking: false);
    } catch (e) {
      if (ref.mounted) state = state.copyWith(picking: false, error: 'Couldn’t open the file: $e');
    }
  }

  void addAttachments(List<Attachment> files) => state = state.copyWith(attachments: [...state.attachments, ...files]);
  void removeAttachment(String id) => state = state.copyWith(attachments: [for (final a in state.attachments) if (a.id != id) a]);

  Future<void> send(String prompt) async {
    var text = prompt.trim();
    final files = state.attachments.where((a) => a.bytes != null).toList();
    final chat = _chat;
    if ((text.isEmpty && files.isEmpty) || state.generating || chat == null) return;
    if (text.isEmpty) text = files.any((f) => f.kind == AttachmentKind.image) ? 'Recreate this screen' : 'Build the screen described in the attached file';

    final llm = (await ref.read(aiModelsViewModelProvider.future)).active;
    if (!ref.mounted) return;
    if (llm == null) {
      state = state.copyWith(error: 'No AI model is set up. Add one in Settings → AI model.');
      return;
    }

    const pending = ChatMessage(sender: Sender.ai, text: '', pending: true);
    _chats.modify(chatId, (c) => c.copyWith(messages: [...c.messages, ChatMessage(sender: Sender.user, text: text, attachments: files), pending]));
    state = state.copyWith(generating: true, received: 0, attachments: const [], error: null);

    void setLast(ChatMessage Function(ChatMessage) f) =>
        _chats.modify(chatId, (c) => c.copyWith(messages: [...c.messages.take(c.messages.length - 1), f(c.messages.last)]));

    try {
      final stream = ref.read(chatRepositoryProvider).generate(chat: chat, prompt: text, attachments: files, provider: llm);
      await for (final e in stream) {
        if (!ref.mounted) return;
        if (e.received != null) {
          state = state.copyWith(received: e.received);
        } else if (!e.isDone) {
          setLast((m) => m.copyWith(steps: [...m.steps.map((s) => s.finished()), GenStep(e.step!)]));
        } else {
          final rev = e.revision;
          setLast((m) => m.copyWith(text: e.reply, revision: rev?.id, steps: m.steps.map((s) => s.finished()).toList(), pending: false));
          _chats.modify(chatId, (c) => c.copyWith(
                revisions: rev == null || c.revisions.any((r) => r.id == rev.id) ? c.revisions : [...c.revisions, rev],
                updated: DateTime.now(),
              ));
          state = state.copyWith(viewingRevisionId: null);
        }
      }
    } catch (e) {
      if (!ref.mounted) return;
      // Over a limit, the message already says what happened and what to do.
      final text = e is LimitReached ? e.message : 'That didn’t work: ${e is ApiException ? e.message : e}';
      setLast((m) => m.copyWith(text: text, pending: false, error: true, steps: m.steps.map((s) => s.finished()).toList()));
      state = state.copyWith(error: e is ApiException ? e.message : e.toString());
    } finally {
      if (ref.mounted) {
        state = state.copyWith(generating: false);
        ref.invalidate(myUsageProvider);
        await _chats.persist(chatId);
      }
    }
  }

  /// Restoring never overwrites: it adds a new revision copied from the old one.
  Future<void> restore(String revisionId) async {
    final c = _chat;
    if (c == null) return;
    final from = c.revisions.firstWhere((r) => r.id == revisionId);
    final used = c.revisions.where((r) => r.id.length == 1).map((r) => r.id.codeUnitAt(0));
    final last = used.isEmpty ? 64 : used.reduce((a, b) => a > b ? a : b);
    final id = last >= 90 ? 'R${c.revisions.length + 1}' : String.fromCharCode(last + 1);
    final rev = Revision(id: id, note: 'Restored REV ${from.id}', time: DateTime.now(), html: from.html, model: from.model);
    _chats.modify(chatId, (c) => c.copyWith(revisions: [...c.revisions, rev], updated: DateTime.now()));
    state = state.copyWith(viewingRevisionId: null);
    await _chats.persist(chatId);
  }

  Future<void> undo() async {
    final main = (_chat?.revisions ?? const <Revision>[]).where((r) => !r.alternative).toList();
    if (main.length < 2) return;
    await restore(main[main.length - 2].id);
  }

  Future<void> regenerate() => send('Make a different version of the last change');
}

final workspaceViewModelProvider = NotifierProvider.family<WorkspaceViewModel, WorkspaceState, String>(WorkspaceViewModel.new);

/// The revision on screen: the one being viewed, else the latest.
final shownRevisionProvider = Provider.family<Revision?, String>((ref, chatId) {
  final chat = ref.watch(chatByIdProvider(chatId));
  if (chat == null) return null;
  final viewing = ref.watch(workspaceViewModelProvider(chatId).select((s) => s.viewingRevisionId));
  return chat.revisions.where((r) => r.id == viewing).firstOrNull ?? chat.current;
});
