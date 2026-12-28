import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../core/monitoring/error_reporter.dart';
import '../../../core/network/api_client.dart';
import '../../../data/models/models.dart';
import '../../../services/file_service.dart';
import '../../../services/document_reader.dart';
import '../../../services/file_analyst.dart';
import '../../../services/intake.dart';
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
    } catch (e, st) {
      reportError(e, st);
      if (ref.mounted) state = state.copyWith(picking: false, error: 'Couldn’t open the file: $e');
    }
  }

  void addAttachments(List<Attachment> files) => state = state.copyWith(attachments: [...state.attachments, ...files]);
  void removeAttachment(String id) => state = state.copyWith(attachments: [for (final a in state.attachments) if (a.id != id) a]);

  /// A new screen, or anything with files, is checked and planned first and
  /// built only after a yes. A change to an existing screen builds at once.
  bool _needsPlan(Chat chat, List<Attachment> files) => chat.revisions.isEmpty || files.isNotEmpty;

  /// Answers picked on a plan card so far, so a typed "yes" sends them too.
  final _drafts = <int, List<String>>{};
  void draftAnswers(int index, List<String> answers) => _drafts[index] = answers;

  final _sentAnswers = <int, String>{};

  /// Answers picked on the waiting plan that the AI hasn't seen yet.
  String _newAnswers(List<ChatMessage> messages) {
    final at = messages.lastIndexWhere((m) => m.plan != null);
    final plan = at < 0 ? null : messages[at].plan!;
    if (plan == null || !plan.waiting) return '';
    final picked = _answerLines(plan, _drafts[at] ?? const []).join('\n');
    if (picked.isEmpty || _sentAnswers[at] == picked) return '';
    _sentAnswers[at] = picked;
    return '\n\nMy answers so far:\n$picked';
  }

  static List<String> _answerLines(DesignPlan plan, List<String> answers) => [
        for (final (i, q) in plan.questions.indexed)
          if (i < answers.length && answers[i].trim().isNotEmpty) '• ${q.question} ${answers[i].trim()}',
      ];

  Future<void> send(String prompt) async {
    if (_chats.savingReference(chatId) case final saving?) await saving;
    if (!ref.mounted) return;
    var text = prompt.trim();
    final files = state.attachments.where((a) => a.bytes != null).toList();
    final chat = _chat;
    if ((text.isEmpty && files.isEmpty) || state.generating || chat == null) return;
    if (text.isEmpty) text = files.any((f) => f.kind == AttachmentKind.image) ? 'Recreate this screen' : 'Read this file, explain it, and plan the screens in it';

    final plan = planToConfirm(chat.messages, saying: text);
    if (files.isEmpty && plan >= 0 && isYes(text)) return approve(plan, _drafts[plan] ?? const []);

    final llm = await _llm();
    if (llm == null) return;
    final planFirst = _needsPlan(chat, files);
    if (planFirst && !(files.isEmpty && isSmallTalk(text))) text += _newAnswers(chat.messages);

    _chats.modify(chatId, (c) => c.copyWith(messages: [...c.messages, ChatMessage(sender: Sender.user, text: text, attachments: files), _pending]));
    state = state.copyWith(generating: true, received: 0, attachments: const [], error: null);

    if (planFirst) {
      await _plan(chat, text, files, llm);
    } else {
      await _build(ref.read(chatRepositoryProvider).generate(chat: chat, prompt: text, attachments: files, provider: llm));
    }
  }

  /// Approves the plan in message [index] and builds the screen from it.
  /// [answers] follow the plan's questions ('' = not answered).
  Future<void> approve(int index, List<String> answers) async {
    if (_chats.savingReference(chatId) case final saving?) await saving;
    if (!ref.mounted) return;
    final chat = _chat;
    if (chat == null || state.generating || index >= chat.messages.length) return;
    final msg = chat.messages[index];
    final plan = msg.plan;
    if (plan == null || !plan.waiting) return;
    final llm = await _llm();
    if (llm == null) return;
    // Everything I asked for since the last screen, and the files.
    final asked = openRequest(chat.messages.take(index)).asked;
    final agreed = plan.approved(answers);
    final summary = [approvedText, ..._answerLines(plan, answers)].join('\n');

    _chats.modify(chatId, (c) => c.copyWith(messages: [
          for (final (i, m) in c.messages.indexed) i == index ? m.copyWith(plan: agreed) : m,
          ChatMessage(sender: Sender.user, text: summary),
          _pending,
        ]));
    state = state.copyWith(generating: true, received: 0, error: null);
    final ok = await _build(ref.read(chatRepositoryProvider).generate(
          chat: chat,
          prompt: '',
          provider: llm,
          approval: PlanApproval(messageId: msg.id, plan: agreed, originalPrompt: asked.map((m) => m.text).join('\n\n'), originalAttachments: [for (final m in asked) ...m.attachments.where((a) => a.bytes != null || a.text != null)]),
        ));
    if (!ok && ref.mounted) {
      // Let them approve again.
      _chats.modify(chatId, (c) => c.copyWith(messages: [for (final (i, m) in c.messages.indexed) i == index ? m.copyWith(plan: plan.reopened()) : m]));
      await _chats.persist(chatId);
    }
  }

  static const _pending = ChatMessage(sender: Sender.ai, text: '', pending: true);

  Future<LlmProvider?> _llm() async {
    final llm = (await ref.read(aiModelsViewModelProvider.future)).active;
    if (!ref.mounted) return null;
    if (llm == null) state = state.copyWith(error: 'No AI model is set up. Add one in Settings → AI model.');
    return llm;
  }

  void _setLast(ChatMessage Function(ChatMessage) f) =>
      _chats.modify(chatId, (c) => c.copyWith(messages: [...c.messages.take(c.messages.length - 1), f(c.messages.last)]));

  void _step(String label) => _setLast((m) => m.copyWith(steps: [...m.steps.map((s) => s.finished()), GenStep(label)]));

  void _failed(Object e) {
    // Over a limit, the message already says what happened and what to do.
    final text = e is LimitReached ? e.message : 'That didn’t work: ${e is ApiException ? e.message : e}';
    _setLast((m) => m.copyWith(text: text, pending: false, error: true, steps: m.steps.map((s) => s.finished()).toList()));
    state = state.copyWith(error: e is ApiException ? e.message : e.toString());
  }

  Future<void> _finish() async {
    if (!ref.mounted) return;
    state = state.copyWith(generating: false);
    ref.invalidate(myUsageProvider);
    await _chats.persist(chatId);
  }

  Future<void> _plan(Chat chat, String text, List<Attachment> files, LlmProvider llm) async {
    try {
      if (files.isNotEmpty) _step('Opening ${files.length} file${files.length == 1 ? '' : 's'}');
      final repo = ref.read(chatRepositoryProvider);
      final opened = <Attachment>[];
      for (final f in files) {
        final pages = f.extension == 'pdf' ? await repo.pdfPages(f) : null;
        opened.add(pages == null || pages.join().trim().isEmpty ? f : DocumentReader.withDocumentText(f, [for (final (i, p) in pages.indexed) 'Page ${i + 1}:\n$p'].join('\n\n')));
      }
      if (!ref.mounted) return;
      final (files: read, :findings) = await FileAnalyst(
        vision: llm.vision,
        read: (title, text, pictures) => repo.readPart(chat: chat, title: title, text: text, pictures: pictures, provider: llm),
        onStep: (s) => ref.mounted ? _step(s) : null,
      ).analyse(opened);
      if (!ref.mounted) return;
      if (files.isNotEmpty) {
        // Keep the notes with my message, so later questions and the build have them.
        final at = _chat!.messages.length - 2;
        _chats.modify(chatId, (c) => c.copyWith(messages: [for (final (i, m) in c.messages.indexed) i == at ? ChatMessage(id: m.id, sender: m.sender, text: m.text, attachments: read) : m]));
      }
      if (files.any((f) => f.kind == AttachmentKind.image) && !llm.vision) _step('Images skipped: ${llm.name} is not set to read images');
      _step('${llm.name} is checking your request');
      final (:id, :plan, text: reply) = await repo.plan(chat: chat, prompt: text, attachments: read, provider: llm, findings: findings);
      if (!ref.mounted) return;
      _setLast((m) => m.copyWith(id: id, text: reply, plan: plan, pending: false, steps: m.steps.map((s) => s.finished()).toList()));
    } catch (e, st) {
      reportError(e, st);
      if (ref.mounted) _failed(e);
    } finally {
      await _finish();
    }
  }

  /// Streams a build into the last (pending) message. Returns whether it worked.
  Future<bool> _build(Stream<GenerationEvent> stream) async {
    try {
      await for (final e in stream) {
        if (!ref.mounted) return false;
        if (e.received != null) {
          state = state.copyWith(received: e.received);
        } else if (!e.isDone) {
          _step(e.step!);
        } else {
          final rev = e.revision;
          _setLast((m) => m.copyWith(text: e.reply, revision: rev?.id, steps: m.steps.map((s) => s.finished()).toList(), pending: false));
          _chats.modify(chatId, (c) => c.copyWith(
                revisions: rev == null || c.revisions.any((r) => r.id == rev.id) ? c.revisions : [...c.revisions, rev],
                updated: DateTime.now(),
              ));
          state = state.copyWith(viewingRevisionId: null);
        }
      }
      return true;
    } catch (e, st) {
      reportError(e, st);
      if (ref.mounted) _failed(e);
      return false;
    } finally {
      await _finish();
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
