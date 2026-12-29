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
import '../../collab/view_model/collab_view_models.dart';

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
  List<String>? draftedAnswers(int index) => _drafts[index];

  /// The message being typed: kept while the chat box is off the screen.
  String draft = '';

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

  bool _starting = false;

  /// One request at a time, also while the models are still loading. Whatever
  /// goes wrong before the model is called is shown like any other error.
  Future<bool> _once(Future<bool> Function() request) async {
    if (_starting || state.generating) return false;
    _starting = true;
    state = state.copyWith(error: null);
    try {
      return await request();
    } catch (e, st) {
      reportError(e, st);
      if (ref.mounted) state = state.copyWith(error: e is ApiException ? e.message : e.toString());
      return false;
    } finally {
      _starting = false;
    }
  }

  /// Returns whether a new screen came of it. [accepted] is called once the
  /// message is in the chat; until then it must stay in the chat box.
  Future<bool> send(String prompt, {void Function()? accepted}) => _once(() => _send(prompt, () {
        if (draft == prompt) draft = '';
        accepted?.call();
      }));

  /// Approves the plan in message [index] and builds the screen from it.
  /// [answers] follow the plan's questions ('' = not answered).
  Future<bool> approve(int index, List<String> answers) => _once(() => _approve(index, answers));

  /// Asks again for the last answer when it failed: the same message, files
  /// and answers. The new answer takes the place of the error.
  Future<bool> retry() => _once(_retry);

  Future<bool> _retry() async {
    if (_chats.savingReference(chatId) case final saving?) await saving;
    if (!ref.mounted) return false;
    final now = _chat;
    if (now == null || !canRetry(now.messages)) return false;
    final before = _withoutFailure(now.messages);
    final asked = now.messages[before.length];
    if (asked.text.startsWith(approvedText)) {
      final plan = planToConfirm(before);
      return plan >= 0 && await _approve(plan, _drafts[plan] ?? before[plan].plan!.answers, retry: true);
    }

    final read = _read;
    final files = read?.files ?? asked.attachments.where((a) => a.bytes != null).toList();
    if (ref.read(authRepositoryProvider).isLocal && files.length < asked.attachments.length) {
      // The server keeps the files; without one they are gone after a refresh.
      final lost = asked.attachments.where((a) => !files.contains(a)).map((a) => a.name).join(', ');
      state = state.copyWith(error: 'Attach $lost again: files aren’t kept after a refresh.');
      return false;
    }
    final llm = await _llm();
    if (llm == null) return false;
    final chat = now.copyWith(messages: before);
    _asked = asked;
    _chats.modify(chatId, (c) => c.copyWith(messages: [..._withoutFailure(c.messages), asked, _pending]));
    state = state.copyWith(generating: true, received: 0);
    if (_needsPlan(chat, asked.attachments)) {
      await _plan(chat, asked.text, files, llm, retry: true);
      return false;
    }
    return _build(ref.read(chatRepositoryProvider).generate(chat: chat, prompt: asked.text, attachments: files, provider: llm, retry: true));
  }

  /// Without the last question and the error it got.
  static List<ChatMessage> _withoutFailure(List<ChatMessage> messages) => canRetry(messages) ? messages.sublist(0, messages.length - 2) : messages;

  /// The files of the last message as the model read them, so that Retry
  /// needn't read them again: a long document takes minutes.
  ({List<Attachment> files, List<Finding> findings})? _read;

  /// Sends open comments as one request. They are done once a screen came of it.
  Future<void> sendComments(String text, List<String> ids, {required bool resolve}) async {
    if (!await send(text) || !resolve || !ref.mounted) return;
    final comments = ref.listen(commentsViewModelProvider(chatId), (_, __) {}); // the panel may be closed by now
    try {
      await ref.read(commentsViewModelProvider(chatId).future);
      final error = await ref.read(commentsViewModelProvider(chatId).notifier).resolveAll(ids);
      if (error != null && ref.mounted) state = state.copyWith(error: error);
    } catch (e, st) {
      reportError(e, st);
    } finally {
      comments.close();
    }
  }

  Future<bool> _send(String prompt, void Function() accepted) async {
    if (_chats.savingReference(chatId) case final saving?) await saving;
    if (!ref.mounted) return false;
    var text = prompt.trim();
    final files = state.attachments.where((a) => a.bytes != null).toList();
    final chat = _chat;
    if ((text.isEmpty && files.isEmpty) || chat == null) return false;
    if (text.isEmpty) text = files.any((f) => f.kind == AttachmentKind.image) ? 'Recreate this screen' : 'Read this file, explain it, and plan the screens in it';

    final plan = planToConfirm(chat.messages, saying: text);
    if (files.isEmpty && plan >= 0 && isYes(text)) return _approve(plan, _drafts[plan] ?? chat.messages[plan].plan!.answers, accepted: accepted);

    final llm = await _llm();
    if (llm == null) return false;
    final planFirst = _needsPlan(chat, files);
    if (planFirst && !(files.isEmpty && isSmallTalk(text))) text += _newAnswers(chat.messages);

    _read = null;
    _asked = ChatMessage(sender: Sender.user, text: text, attachments: files);
    _chats.modify(chatId, (c) => c.copyWith(messages: [...c.messages, _asked!, _pending]));
    state = state.copyWith(generating: true, received: 0, attachments: [for (final a in state.attachments) if (!files.contains(a) && a.bytes != null) a]);
    accepted();

    if (planFirst) {
      await _plan(chat, text, files, llm);
      return false;
    } else {
      return _build(ref.read(chatRepositoryProvider).generate(chat: chat, prompt: text, attachments: files, provider: llm));
    }
  }

  Future<bool> _approve(int index, List<String> answers, {void Function()? accepted, bool retry = false}) async {
    if (_chats.savingReference(chatId) case final saving?) await saving;
    if (!ref.mounted) return false;
    final chat = _chat;
    if (chat == null || index >= chat.messages.length) return false;
    final msg = chat.messages[index];
    final plan = msg.plan;
    if (plan == null || !plan.waiting) return false;
    final llm = await _llm();
    if (llm == null) return false;
    _drafts[index] = answers;
    // Everything I asked for since the last screen, and the files.
    final asked = openRequest(chat.messages.take(index)).asked;
    final agreed = plan.approved(answers);
    final summary = [approvedText, ..._answerLines(plan, answers)].join('\n');

    _asked = ChatMessage(sender: Sender.user, text: summary);
    _chats.modify(chatId, (c) => c.copyWith(messages: [
          for (final (i, m) in (retry ? _withoutFailure(c.messages) : c.messages).indexed) i == index ? m.copyWith(plan: agreed) : m,
          _asked!,
          _pending,
        ]));
    state = state.copyWith(generating: true, received: 0);
    accepted?.call();
    final built = await _build(ref.read(chatRepositoryProvider).generate(
          chat: chat,
          prompt: '',
          provider: llm,
          retry: retry,
          approval: PlanApproval(messageId: msg.id, plan: agreed, originalPrompt: asked.map((m) => m.text).join('\n\n'), originalAttachments: [for (final m in asked) ...m.attachments.where((a) => a.bytes != null || a.text != null)]),
        ));
    if (!built && ref.mounted) {
      // It failed, or the model asked something: let them approve again.
      _chats.modify(chatId, (c) => c.copyWith(messages: [for (final (i, m) in c.messages.indexed) i == index ? m.copyWith(plan: plan.reopened()) : m]));
      await _chats.persist(chatId);
    }
    return built;
  }

  static const _pending = ChatMessage(sender: Sender.ai, text: '', pending: true);

  Future<LlmProvider?> _llm() async {
    final llm = (await ref.read(aiModelsViewModelProvider.future)).active;
    if (!ref.mounted) return null;
    if (llm == null) state = state.copyWith(error: 'No AI model is set up. Add one in Settings → AI model.');
    return llm;
  }

  ChatMessage? _asked; // the message being answered

  /// Changes the answer being written. If the chats were loaded again
  /// meanwhile, my message and the answer are put back first.
  void _setLast(ChatMessage Function(ChatMessage) f) => _chats.modify(chatId, (c) {
        var all = c.messages;
        if (!all.any((m) => m.pending)) {
          final there = all.lastWhere((m) => m.sender == Sender.user, orElse: () => _pending).text == _asked?.text;
          all = [...all, if (!there && _asked != null) _asked!, _pending];
        }
        final at = all.lastIndexWhere((m) => m.pending);
        return c.copyWith(messages: [for (final (i, m) in all.indexed) i == at ? f(m) : m]);
      });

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

  Future<void> _plan(Chat chat, String text, List<Attachment> files, LlmProvider llm, {bool retry = false}) async {
    try {
      final (files: read, :findings) = _read ??= await _readFiles(chat, files, llm);
      if (!ref.mounted) return;
      if (files.any((f) => f.kind == AttachmentKind.image) && !llm.vision) _step('Images skipped: ${llm.name} is not set to read images');
      _step('${llm.name} is checking your request');
      final (:id, :plan, text: reply) = await ref.read(chatRepositoryProvider).plan(chat: chat, prompt: text, attachments: read, provider: llm, findings: findings, retry: retry);
      if (!ref.mounted) return;
      _setLast((m) => m.copyWith(id: id, text: reply, plan: plan, pending: false, steps: m.steps.map((s) => s.finished()).toList()));
    } catch (e, st) {
      reportError(e, st);
      if (ref.mounted) _failed(e);
    } finally {
      await _finish();
    }
  }

  /// Opens the files and has the model read them part by part.
  Future<({List<Attachment> files, List<Finding> findings})> _readFiles(Chat chat, List<Attachment> files, LlmProvider llm) async {
    if (files.isEmpty) return (files: files, findings: const <Finding>[]);
    _step('Opening ${files.length} file${files.length == 1 ? '' : 's'}');
    final repo = ref.read(chatRepositoryProvider);
    final opened = <Attachment>[];
    for (final f in files) {
      final pages = f.extension == 'pdf' ? await repo.pdfPages(f) : null;
      opened.add(pages == null || pages.join().trim().isEmpty ? f : DocumentReader.withDocumentText(f, [for (final (i, p) in pages.indexed) 'Page ${i + 1}:\n$p'].join('\n\n')));
    }
    final result = await FileAnalyst(
      vision: llm.vision,
      read: (title, text, pictures) => repo.readPart(chat: chat, title: title, text: text, pictures: pictures, provider: llm),
      onStep: (s) => ref.mounted ? _step(s) : null,
    ).analyse(opened);
    if (ref.mounted) {
      // Keep the notes with my message, so later questions and the build have them.
      _asked = ChatMessage(sender: Sender.user, text: _asked!.text, attachments: result.files);
      _chats.modify(chatId, (c) {
        final at = c.messages.lastIndexWhere((m) => m.sender == Sender.user);
        return c.copyWith(messages: [for (final (i, m) in c.messages.indexed) i == at ? ChatMessage(id: m.id, sender: m.sender, text: m.text, attachments: result.files) : m]);
      });
    }
    return result;
  }

  /// Streams a build into the pending message. Returns whether a screen came.
  Future<bool> _build(Stream<GenerationEvent> stream) async {
    var built = false;
    try {
      await for (final e in stream) {
        if (!ref.mounted) return false;
        if (e.received != null) {
          state = state.copyWith(received: e.received);
        } else if (!e.isDone) {
          _step(e.step!);
        } else {
          final rev = e.revision;
          built = rev != null;
          _setLast((m) => m.copyWith(text: e.reply, revision: rev?.id, steps: m.steps.map((s) => s.finished()).toList(), pending: false));
          _chats.modify(chatId, (c) => c.copyWith(
                revisions: rev == null || c.revisions.any((r) => r.id == rev.id) ? c.revisions : [...c.revisions, rev],
                updated: DateTime.now(),
              ));
          state = state.copyWith(viewingRevisionId: null);
        }
      }
      return built;
    } catch (e, st) {
      reportError(e, st);
      if (ref.mounted) _failed(e);
      return false;
    } finally {
      await _finish();
    }
  }

  /// Restoring never overwrites: it adds a new revision copied from the old
  /// one. Returns false when it has to wait for a build.
  Future<bool> restore(String revisionId) async => await _restore(revisionId) != null;

  Future<Revision?> _restore(String revisionId) async {
    final c = _chat;
    if (c == null || state.generating || _starting || _restoring) return null;
    _restoring = true;
    try {
      final rev = await ref.read(chatRepositoryProvider).restore(c, revisionId);
      if (!ref.mounted) return null;
      _chats.modify(chatId, (c) => c.copyWith(revisions: [...c.revisions, rev], updated: DateTime.now()));
      state = state.copyWith(viewingRevisionId: null);
      return rev;
    } catch (e, st) {
      reportError(e, st);
      if (ref.mounted) state = state.copyWith(error: e is ApiException ? e.message : e.toString());
      rethrow;
    } finally {
      _restoring = false;
    }
  }

  bool _restoring = false;

  /// Revisions made by Undo, and the one each is a copy of: the next Undo goes
  /// on from there instead of back to the screen just undone.
  final _undone = <String, String>{};

  Future<void> undo() async {
    final main = [for (final r in _chat?.revisions ?? const <Revision>[]) if (!r.alternative) r.id];
    if (main.isEmpty) return;
    var at = main.last;
    while (_undone.containsKey(at)) {
      at = _undone[at]!;
    }
    final before = main.indexOf(at) - 1;
    if (before < 0) {
      state = state.copyWith(error: null);
      state = state.copyWith(error: 'This is the first screen; there is nothing before it.');
      return;
    }
    try {
      final made = await _restore(main[before]);
      if (made != null) _undone[made.id] = main[before];
    } catch (_) {} // the message is already on screen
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
