import 'dart:async';

import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../core/monitoring/error_reporter.dart';
import '../../../core/network/api_client.dart';
import '../../../data/models/models.dart';
import '../../../services/document_reader.dart';
import '../../../services/file_analyst.dart';
import '../../../services/intake.dart';
import '../../../services/preview_bridge.dart';
import '../../ai_model/view_model/ai_model_view_model.dart';
import '../../auth/view_model/session_view_model.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../../chat/view_model/file_box.dart';
import '../../collab/view_model/collab_view_models.dart';
import 'notices_view_model.dart';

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
  const PreviewSettings({this.device = PreviewDevice.mobile, this.zoom = 1, this.chatPanelOpen = true, this.sizes = const {}});
  final PreviewDevice device;
  final double zoom;
  final bool chatPanelOpen;
  final Map<PreviewDevice, Size> sizes; // changed by dragging
  Size get size => sizes[device] ?? device.size;
  PreviewSettings copyWith({PreviewDevice? device, double? zoom, bool? chatPanelOpen, Map<PreviewDevice, Size>? sizes}) =>
      PreviewSettings(device: device ?? this.device, zoom: zoom ?? this.zoom, chatPanelOpen: chatPanelOpen ?? this.chatPanelOpen, sizes: sizes ?? this.sizes);
}

/// Device, its size, zoom and chat panel: kept when you switch chats.
class PreviewSettingsViewModel extends Notifier<PreviewSettings> {
  @override
  PreviewSettings build() => const PreviewSettings();
  void setDevice(PreviewDevice d) => state = state.copyWith(device: d);

  /// Of the device on screen, in whole pixels; null = its normal size.
  void setSize(Size? s) => state = state.copyWith(sizes: {
        for (final e in state.sizes.entries)
          if (e.key != state.device) e.key: e.value,
        if (s != null) state.device: Size(s.width.clamp(240, 2560).roundToDouble(), s.height.clamp(320, 2560).roundToDouble()),
      });
  void setZoom(double z) => state = state.copyWith(zoom: z.clamp(0.5, 1.5).toDouble());
  void toggleChatPanel() => state = state.copyWith(chatPanelOpen: !state.chatPanelOpen);
}

final previewSettingsProvider = NotifierProvider<PreviewSettingsViewModel, PreviewSettings>(PreviewSettingsViewModel.new);

// ------------------------------------------------------- Workspace (chat)

class WorkspaceState {
  const WorkspaceState({this.viewingRevisionId, this.generating = false, this.received = 0, this.attachments = const [], this.stopping = false, this.editing = false, this.error, this.picking = false, this.part, this.view = '', this.typeHere = 0});
  final bool picking; // the next tap on the screen picks a part of it
  final PickedPart? part; // what the next message is about; null = the whole screen
  final String view; // empty, error or loading; '' = normal
  final String? viewingRevisionId; // null = latest
  final bool generating;
  final int received; // characters streamed in so far
  final List<Attachment> attachments; // waiting to be sent with the next message
  final bool stopping; // Stop was pressed, the work hasn't ended yet
  final bool editing; // what is sent next takes the place of my last message
  final String? error;
  final int typeHere; // goes up when the cursor should go to the chat box

  WorkspaceState copyWith({int? typeHere, Object? viewingRevisionId = _keep, bool? generating, int? received, List<Attachment>? attachments, bool? stopping, bool? editing, Object? error = _keep, bool? picking, Object? part = _keep, String? view}) => WorkspaceState(
        typeHere: typeHere ?? this.typeHere,
        picking: picking ?? this.picking,
        part: part == _keep ? this.part : part as PickedPart?,
        view: view ?? this.view,
        viewingRevisionId: viewingRevisionId == _keep ? this.viewingRevisionId : viewingRevisionId as String?,
        generating: generating ?? this.generating,
        received: received ?? this.received,
        attachments: attachments ?? this.attachments,
        stopping: stopping ?? this.stopping,
        editing: editing ?? this.editing,
        error: error == _keep ? this.error : error as String?,
      );
  static const _keep = Object();
}

/// Everything the workspace does for one chat: attach files, send prompts,
/// stream the model's answer in, view/restore revisions.
class WorkspaceViewModel extends Notifier<WorkspaceState> with FileBox<WorkspaceState> {
  WorkspaceViewModel(this.chatId);
  final String chatId;

  /// How often the server is asked how far it is.
  static Duration pollEvery = const Duration(seconds: 2);

  @override
  WorkspaceState build() {
    final guard = ref.read(leaveGuardProvider);
    listenSelf((old, s) {
      guard.set(chatId, s.generating);
      if ((old?.generating ?? false) != s.generating) ref.read(noticesProvider.notifier).working(chatId, s.generating);
    });
    ref.onDispose(() => guard.set(chatId, false));
    return const WorkspaceState();
  }

  ChatsViewModel get _chats => ref.read(chatsViewModelProvider.notifier);
  Chat? get _chat => _chats.byId(chatId);

  void viewRevision(String? id) => state = state.copyWith(viewingRevisionId: id, picking: false);

  /// The next tap on the newest screen picks the part to change.
  void startPicking() {
    final viewing = state.viewingRevisionId;
    if (viewing == null || viewing == _chat?.current?.id) state = state.copyWith(picking: true, part: null);
  }

  void pick(PickedPart? part) => state = state.copyWith(picking: false, part: part);
  void showView(String view) => state = state.copyWith(view: view);
  void clearError() => state = state.copyWith(error: null);

  @override
  List<Attachment> get waiting => state.attachments;
  @override
  set waiting(List<Attachment> files) => state = state.copyWith(attachments: files);

  @override
  Future<String> follow(ReferenceProject project) async {
    await _chats.setReference(chatId, projectId: project.id);
    return 'Added ${project.name}. This chat follows it from your next message.';
  }

  /// A new screen, or anything with files, is checked and planned first and
  /// built only after a yes. A change to an existing screen builds at once.
  bool _needsPlan(Chat chat, List<Attachment> files) => chat.revisions.isEmpty || files.isNotEmpty;

  /// Answers picked on a plan card so far, so a typed "yes" sends them too.
  final _drafts = <int, List<String>>{};
  void draftAnswers(int index, List<String> answers) => _drafts[index] = answers;
  List<String>? draftedAnswers(int index) => _drafts[index];

  /// The message being typed: kept while the chat box is off the screen.
  String draft = '';

  /// Puts the cursor in the chat box, with [start] when nothing is typed there.
  void writeNext([String start = '']) {
    if (draft.trim().isEmpty) draft = start;
    state = state.copyWith(typeHere: state.typeHere + 1);
  }

  String _draftBefore = ''; // what I was typing when I started to edit

  /// Puts my last message back in the chat box, to change it and send it again.
  void startEdit() {
    final messages = _chat?.messages ?? const <ChatMessage>[];
    final at = lastEditable(messages);
    if (at < 0 || state.generating || state.editing) return;
    _draftBefore = draft;
    draft = messages[at].text.split(_answersSoFar).first;
    state = state.copyWith(editing: true);
  }

  void cancelEdit() {
    draft = _draftBefore;
    _draftBefore = '';
    state = state.copyWith(editing: false);
  }

  final _sentAnswers = <int, String>{};
  static const _answersSoFar = '\n\nMy answers so far:\n';

  /// Answers picked on the waiting plan that the AI hasn't seen yet.
  String _newAnswers(List<ChatMessage> messages) {
    final at = messages.lastIndexWhere((m) => m.plan != null);
    final plan = at < 0 ? null : messages[at].plan!;
    if (plan == null || !plan.waiting) return '';
    final picked = _answerLines(plan, _drafts[at] ?? const []).join('\n');
    if (picked.isEmpty || _sentAnswers[at] == picked) return '';
    _sentAnswers[at] = picked;
    return '$_answersSoFar$picked';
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
  /// [added]: a new message, also while my last one is being edited.
  Future<bool> send(String prompt, {void Function()? accepted, bool added = false}) => _once(() => _send(prompt, () {
        if (draft == prompt) {
          draft = _draftBefore;
          _draftBefore = '';
        }
        accepted?.call();
      }, editing: state.editing && !added, part: added ? null : state.part));

  Completer<void> _stopped = Completer(); // Stop, for work done here and not at the server
  bool _reading = false; // the files are being read
  bool _arrived = true; // the last request got to the server
  String? _edit; // what the message said that the last request replaces

  void _begin() {
    _stopped = Completer();
    _stepsBefore = null;
    state = state.copyWith(generating: true, stopping: false, received: 0);
  }

  static const _youStopped = ApiException('You stopped this.', statusCode: 409);

  Future<T> _orStop<T>(Future<T> work) => Future.any([work, _stopped.future.then((_) => throw _youStopped)]);

  bool get _local => ref.read(authRepositoryProvider).isLocal;

  /// Ends the work in this chat. What is finished stays.
  Future<void> stop() async {
    if (!state.generating || state.stopping) return;
    state = state.copyWith(stopping: true);
    if (_local || _reading) return _stopped.complete();
    try {
      // The server may only just be getting the request.
      for (var i = 0; i < 5; i++) {
        final found = await ref.read(chatRepositoryProvider).stop(chatId);
        if (!ref.mounted || found) return;
        await Future<void>.delayed(pollEvery);
        if (!ref.mounted || !state.generating) return;
      }
    } catch (e, st) {
      reportError(e, st);
      if (ref.mounted) state = state.copyWith(error: e is ApiException ? e.message : '$e');
    }
    if (ref.mounted) state = state.copyWith(stopping: false);
  }

  int _following = 0;
  List<GenStep>? _stepsBefore; // the steps above the list of screens

  /// Shows what the server has finished. Returns when it isn't working on this
  /// chat any more, or can't be reached; [asking]: when the request is over.
  Future<void> _follow(int seen, {bool asking = false}) async {
    final mine = ++_following;
    for (var missed = 0; missed < 5;) {
      await Future<void>.delayed(pollEvery);
      if (!ref.mounted || mine != _following) return;
      final WorkProgress? now;
      try {
        now = await ref.read(chatRepositoryProvider).progress(chatId, seen: seen);
        missed = 0;
      } catch (_) {
        missed++;
        continue;
      }
      if (!ref.mounted || mine != _following) return;
      if (now == null && !asking) return;
      if (now != null) seen = _showProgress(now, seen);
    }
  }

  /// Returns how many finished screens are here now.
  int _showProgress(WorkProgress now, int seen) {
    if (now.screens.isNotEmpty) {
      _setLast((m) => m.copyWith(steps: [
            ..._stepsBefore ??= [for (final s in m.steps) s.finished()],
            for (final s in now.screens) GenStep(s.name, done: s.state == 'done', waiting: s.state == 'waiting'),
          ]));
    }
    if (now.revision == null) return seen;
    _putRevision(now.revision!);
    return now.screens.where((s) => s.state == 'done').length;
  }

  void _putRevision(Revision rev) {
    _chats.modify(chatId, (c) => c.copyWith(
          revisions: c.revisions.any((r) => r.id == rev.id) ? [for (final r in c.revisions) r.id == rev.id ? rev : r] : [...c.revisions, rev],
          updated: DateTime.now(),
        ));
    state = state.copyWith(viewingRevisionId: null);
    ref.invalidate(approvalsViewModelProvider(chatId)); // a revision that grew isn't what was approved
  }

  /// Takes the chat from the server if it has the answer to my message there.
  Future<bool> _takeAnswer() async {
    final mine = _asked?.text ?? '', length = _chat?.messages.length ?? 0;
    try {
      return await _chats.reload(chatId, (c) {
        final all = c.messages;
        if (all.length < 2 || all.length < length || all.last.sender != Sender.ai) return false;
        final asked = all[all.length - 2];
        return asked.sender == Sender.user && (asked.text == mine || asked.text.startsWith(approvedText) && mine.startsWith(approvedText));
      });
    } catch (e, st) {
      reportError(e, st);
      return false;
    }
  }

  /// The connection broke or took too long, not the work: the server goes on.
  /// Waits for it and returns whether the answer is here.
  Future<bool> _recovered(Object e, {int seen = 0}) async {
    if (e is! ApiException || e.statusCode != null || _local) return false;
    await _follow(seen);
    if (ref.mounted && await _takeAnswer()) return true;
    _arrived = false;
    return false;
  }

  bool _resumed = false;

  /// After a refresh: goes on showing the work on my last message.
  Future<void> resume() async {
    final asked = _chat?.messages.lastOrNull;
    if (_resumed || asked == null || asked.sender != Sender.user || state.generating || _starting || _local) return;
    _resumed = true;
    final WorkProgress? now;
    try {
      now = await ref.read(chatRepositoryProvider).progress(chatId);
    } catch (e, st) {
      reportError(e, st);
      _resumed = false;
      return;
    }
    if (!ref.mounted || state.generating || _starting) return;
    _asked = asked;
    if (now == null) {
      await _takeAnswer(); // it was finished just now
      return;
    }
    _chats.modify(chatId, (c) => c.copyWith(messages: [...c.messages, _pending]));
    _begin();
    _step(now.building ? 'Building your screen${now.screens.length > 1 ? 's' : ''}' : 'Checking your request');
    await _follow(_showProgress(now, 0));
    if (!ref.mounted) return;
    if (!await _takeAnswer() && ref.mounted) _failed(const ApiException('Can’t reach the Studio server. Refresh the page to see how far it is.'));
    await _finish();
  }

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
    if (files.length < asked.attachments.length && _filesGone(asked.attachments.where((a) => !files.contains(a)))) return false;
    final llm = await _llm();
    if (llm == null) return false;
    final chat = now.copyWith(messages: before);
    _asked = asked;
    _chats.modify(chatId, (c) => c.copyWith(messages: [..._withoutFailure(c.messages), asked, _pending]));
    _begin();
    final edit = _arrived ? null : _edit;
    if (_needsPlan(chat, asked.attachments)) {
      await _plan(chat, asked.text, files, llm, retry: true, edit: edit);
      return false;
    }
    _arrived = true;
    return _build(ref.read(chatRepositoryProvider).generate(chat: chat, prompt: asked.text, attachments: files, provider: llm, retry: true, edit: edit));
  }

  /// The server keeps the files; without one they are gone after a refresh.
  bool _filesGone(Iterable<Attachment> files) {
    final lost = files.where((a) => a.bytes == null).map((a) => a.name);
    if (!_local || lost.isEmpty) return false;
    state = state.copyWith(error: 'Attach ${lost.join(', ')} again: files aren’t kept after a refresh.');
    return true;
  }

  /// Without the last question and the error it got.
  static List<ChatMessage> _withoutFailure(List<ChatMessage> messages) => canRetry(messages) ? messages.sublist(0, messages.length - 2) : messages;

  /// The files of the last message as the model read them, so that Retry
  /// needn't read them again: a long document takes minutes.
  ({List<Attachment> files, List<Finding> findings})? _read;

  /// Sends open comments as one request. They are done once a screen came of it.
  Future<void> sendComments(String text, List<String> ids, {required bool resolve}) async {
    if (!await send(text, added: true) || !resolve || !ref.mounted) return;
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

  Future<bool> _send(String prompt, void Function() accepted, {required bool editing, PickedPart? part}) async {
    if (_chats.savingReference(chatId) case final saving?) await saving;
    if (!ref.mounted) return false;
    var text = prompt.trim();
    final files = state.attachments.where((a) => a.bytes != null).toList();
    var chat = _chat;
    if (chat == null || readingFiles) return false;
    final at = editing ? lastEditable(chat.messages) : -1;
    final old = at < 0 ? null : chat.messages[at];
    final all = [...?old?.attachments, ...files];
    if (text.isEmpty && all.isEmpty) return false;
    if (old != null) {
      if (_filesGone(old.attachments)) return false;
      final gone = {for (final m in chat.messages.skip(at)) m.revision};
      chat = chat.copyWith(messages: chat.messages.sublist(0, at), revisions: [for (final r in chat.revisions) gone.contains(r.id) ? r.replaced() : r]);
    }
    if (text.isEmpty) text = all.any((f) => f.kind == AttachmentKind.image) ? 'Recreate this screen' : 'Read this file, explain it, and plan the screens in it';

    final plan = planToConfirm(chat.messages, saying: text);
    if (old == null && files.isEmpty && plan >= 0 && isYes(text)) return _approve(plan, _drafts[plan] ?? chat.messages[plan].plan!.answers, accepted: accepted);

    final llm = await _llm();
    if (llm == null) return false;
    final planFirst = _needsPlan(chat, all);
    if (old != null) {
      // The plans that came of it are gone, and so are my answers to them.
      _drafts.removeWhere((i, _) => i >= at);
      _sentAnswers.clear();
    }
    if (planFirst && !(all.isEmpty && isSmallTalk(text))) text += _newAnswers(chat.messages);

    if (part != null) text = part.request(text);

    // The files of the old message are at the server, unless it never got there.
    final sent = [if (_local || !_arrived) ...?old?.attachments.where((a) => a.bytes != null), ...files];
    _read = null;
    _edit = old?.text;
    _arrived = false;
    _asked = ChatMessage(sender: Sender.user, text: text, attachments: all);
    final before = chat;
    _chats.modify(chatId, (c) => c.copyWith(messages: [...(old == null ? c : before).messages, _asked!, _pending], revisions: old == null ? null : before.revisions));
    accepted();
    state = state.copyWith(attachments: [for (final a in state.attachments) if (!files.contains(a) && a.bytes != null) a], editing: editing ? false : null, part: part == null ? WorkspaceState._keep : null, viewingRevisionId: old == null ? state.viewingRevisionId : null);
    _begin();

    if (planFirst) {
      await _plan(chat, text, sent, llm, edit: old?.text);
      return false;
    } else {
      _arrived = true;
      return _build(ref.read(chatRepositoryProvider).generate(chat: chat, prompt: text, attachments: sent, provider: llm, edit: old?.text));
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
    _begin();
    _arrived = true;
    _edit = null;
    accepted?.call();
    final built = await _build(ref.read(chatRepositoryProvider).generate(
          chat: chat,
          prompt: '',
          provider: llm,
          retry: retry,
          approval: PlanApproval(messageId: msg.id, plan: agreed, originalPrompt: asked.map((m) => m.text).join('\n\n'), originalAttachments: [for (final m in asked) ...m.attachments.where((a) => a.bytes != null || a.text != null)]),
        ), madeBefore: plan.screens.length > 1 && !_local ? plan.built.length : null);
    if (!built && ref.mounted) {
      // It failed, or the model asked something: let them approve again.
      _chats.modify(chatId, (c) => c.copyWith(messages: [for (final (i, m) in c.messages.indexed) i == index && !(m.plan?.waiting ?? true) ? m.copyWith(plan: m.plan!.reopened()) : m]));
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
    // Over a limit, stopped or busy: the message already says what happened.
    final text = e is LimitReached || e is ApiException && e.statusCode == 409 ? (e as ApiException).message : 'That didn’t work: ${e is ApiException ? e.message : e}';
    _setLast((m) => m.copyWith(text: text, pending: false, error: true, steps: [for (final s in m.steps) if (!s.waiting) s.finished()]));
    _say(e);
  }

  void _say(Object e) {
    final text = e is ApiException ? e.message : '$e';
    if (!wasStopped(text)) state = state.copyWith(error: text);
  }

  Future<void> _finish() async {
    if (!ref.mounted) return;
    _following++; // nobody needs to hear how far it is now
    state = state.copyWith(generating: false, stopping: false);
    ref.invalidate(myUsageProvider);
    ref.read(noticesProvider.notifier).finished(chatId);
    await _chats.persist(chatId);
  }

  Future<void> _plan(Chat chat, String text, List<Attachment> files, LlmProvider llm, {bool retry = false, String? edit}) async {
    try {
      _reading = true;
      final (files: read, :findings) = _read ??= await _orStop(_readFiles(chat, files, llm)).whenComplete(() => _reading = false);
      _reading = false;
      if (!ref.mounted) return;
      if (files.any((f) => f.kind == AttachmentKind.image) && !llm.vision) _step('Images skipped: ${llm.name} is not set to read images');
      _step('${llm.name} is checking your request');
      _arrived = true;
      final (:id, :plan, text: reply) = await _orStop(ref.read(chatRepositoryProvider).plan(chat: chat, prompt: text, attachments: read, provider: llm, findings: findings, retry: retry, edit: edit));
      if (!ref.mounted) return;
      _setLast((m) => m.copyWith(id: id, text: reply, plan: plan, pending: false, steps: m.steps.map((s) => s.finished()).toList()));
    } catch (e, st) {
      if (!ref.mounted || _arrived && await _recovered(e)) return;
      if (e != _youStopped) reportError(e, st);
      if (ref.mounted) _failed(e);
    } finally {
      await _finish();
    }
  }

  /// Opens the files and has the model read them part by part.
  Future<({List<Attachment> files, List<Finding> findings})> _readFiles(Chat chat, List<Attachment> files, LlmProvider llm) async {
    if (files.isEmpty) return (files: files, findings: const <Finding>[]);
    final stopped = _stopped; // this request's, not that of a later one
    void check() => stopped.isCompleted ? throw _youStopped : null;
    _step('Opening ${files.length} file${files.length == 1 ? '' : 's'}');
    final repo = ref.read(chatRepositoryProvider);
    final opened = <Attachment>[];
    for (final f in files) {
      check();
      final pages = f.extension == 'pdf' ? await repo.pdfPages(f) : null;
      opened.add(pages == null || pages.join().trim().isEmpty ? f : DocumentReader.withDocumentText(f, [for (final (i, p) in pages.indexed) 'Page ${i + 1}:\n$p'].join('\n\n')));
    }
    final result = await FileAnalyst(
      vision: llm.vision,
      read: (title, text, pictures) async {
        check();
        return repo.readPart(chat: chat, title: title, text: text, pictures: pictures, provider: llm);
      },
      onStep: (s) => ref.mounted && !stopped.isCompleted ? _step(s) : null,
    ).analyse(opened);
    check();
    if (ref.mounted) {
      // Keep the notes with my message, so later questions and the build have them.
      final kept = [for (final a in _asked!.attachments) if (!files.contains(a)) a];
      _asked = _asked!.withFiles([...kept, ...result.files]);
      _chats.modify(chatId, (c) {
        final at = c.messages.lastIndexWhere((m) => m.sender == Sender.user);
        return c.copyWith(messages: [for (final (i, m) in c.messages.indexed) i == at ? m.withFiles(_asked!.attachments) : m]);
      });
    }
    return result;
  }

  /// Streams a build into the pending message. Returns whether a screen came.
  /// [madeBefore]: it makes several screens, and so many are there already.
  Future<bool> _build(Stream<GenerationEvent> stream, {int? madeBefore}) async {
    var built = false;
    if (madeBefore != null) unawaited(_follow(madeBefore, asking: true));
    final events = StreamIterator(stream);
    try {
      while (await _orStop(events.moveNext())) {
        final e = events.current;
        if (!ref.mounted) return false;
        if (e.received != null) {
          state = state.copyWith(received: e.received);
        } else if (!e.isDone) {
          _step(e.step!);
        } else {
          final rev = e.revision;
          built = rev != null;
          _setLast((m) => m.copyWith(text: e.reply, revision: rev?.id, steps: m.steps.map((s) => s.finished()).toList(), pending: false));
          _following++;
          if (rev != null) _putRevision(rev);
        }
      }
      return built;
    } catch (e, st) {
      events.cancel().ignore();
      if (!ref.mounted) return false;
      if (await _recovered(e, seen: madeBefore ?? 0)) return _chat?.messages.last.revision != null;
      if (e != _youStopped) reportError(e, st);
      if (!ref.mounted) return false;
      // The screens made before it failed, and why it did, are at the server.
      if (madeBefore != null && await _takeAnswer()) {
        if (ref.mounted) _say(e);
      } else if (ref.mounted) {
        _failed(e);
      }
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

  /// Replaces what the design check found by the design's nearest values, as a
  /// new revision with its own message.
  Future<bool> fixDesign() => _once(() async {
        if (_restoring) return false;
        final (:reply, :revision) = await ref.read(chatRepositoryProvider).fixDesign(chatId);
        if (!ref.mounted) return false;
        _chats.modify(chatId, (c) => c.copyWith(messages: [...c.messages, ChatMessage(sender: Sender.ai, text: reply, revision: revision.id)]));
        _putRevision(revision);
        return true;
      });

  /// Whether there are screens, and files that say what should be in them.
  static bool canCheck(Chat c) =>
      c.current != null && c.messages.any((m) => m.attachments.any((a) => a.kind != AttachmentKind.image && !const {'html', 'htm'}.contains(a.extension)));

  /// Compares the newest screens with the files of this chat. When that doesn't
  /// work, nothing is left in the chat.
  Future<void> checkRequirements() => _once(() async {
        final chat = _chat;
        if (_restoring || chat == null || !canCheck(chat)) return false;
        final llm = await _llm();
        if (llm == null) return false;
        _chats.modify(chatId, (c) => c.copyWith(messages: [...c.messages, _pending]));
        _begin();
        _step('Comparing REV ${chat.current!.id} with your files');
        try {
          final (:id, :reply) = await ref.read(chatRepositoryProvider).checkRequirements(chatId, llm);
          if (ref.mounted) {
            _setLast((m) => ChatMessage(id: id, sender: Sender.ai, text: reply));
            ref.read(noticesProvider.notifier).finished(chatId);
          }
          return true;
        } catch (e, st) {
          if (!ref.mounted) return false;
          _chats.modify(chatId, (c) => c.copyWith(messages: [for (final m in c.messages) if (!m.pending) m]));
          if (!wasStopped(e is ApiException ? e.message : '')) reportError(e, st);
          _say(e);
          return false;
        } finally {
          if (ref.mounted) state = state.copyWith(generating: false, stopping: false);
        }
      });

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

  Future<void> regenerate() => send('Make a different version of the last change', added: true);
}

final workspaceViewModelProvider = NotifierProvider.family<WorkspaceViewModel, WorkspaceState, String>(WorkspaceViewModel.new);

/// The revision on screen: the one being viewed, else the latest.
final shownRevisionProvider = Provider.family<Revision?, String>((ref, chatId) {
  final chat = ref.watch(chatByIdProvider(chatId));
  if (chat == null) return null;
  final viewing = ref.watch(workspaceViewModelProvider(chatId).select((s) => s.viewingRevisionId));
  return chat.revisions.where((r) => r.id == viewing).firstOrNull ?? chat.current;
});
