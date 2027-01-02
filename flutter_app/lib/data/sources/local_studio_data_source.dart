import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../core/config/dev_accounts.dart';
import '../../core/network/api_client.dart' show ApiException;
import '../../core/storage/tab_storage.dart';
import '../../services/llm_client.dart';
import '../../services/flutter_code.dart';
import '../../services/project_scanner.dart';
import '../../services/intake.dart';
import '../../services/prompts.dart';
import '../models/models.dart';
import 'key_value_store.dart';
import 'local_admin_store.dart';
import 'local_collab_store.dart';
import 'llm_probe.dart';
import 'studio_data_source.dart';

/// Keeps everything on this device (shared_preferences: browser storage on
/// the web, a settings file on desktop/mobile) and calls the model server
/// directly. Starts empty: no sample data.
///
/// Uploaded files themselves are not saved (too large); their names are.
class LocalStudioDataSource implements StudioDataSource {
  LocalStudioDataSource({required this.llm, required this.probe, KeyValueStore? store, LocalAdminStore? accounts, DevModel? envModel})
      : _prefs = store ?? PrefsStore(),
        _envModel = envModel ?? DevModel.fromEnvironment() {
    this.accounts = accounts ?? LocalAdminStore(_prefs, tab: openTabStorage());
    collab = LocalCollabStore(_prefs, this.accounts);
  }

  final LlmClient llm;
  final LlmProbe probe;
  final KeyValueStore _prefs;

  /// The model from dev_accounts.env (LLM_* keys), if one is given.
  final DevModel _envModel;
  Future<void>? _envSynced;

  /// Demo accounts, usage limits and the audit log (same device storage).
  late final LocalAdminStore accounts;

  /// Shared styles, shares and comments between the demo accounts.
  late final LocalCollabStore collab;
  int _ids = 0;

  static const _kProjects = LocalAdminStore.kProjects, _kChats = LocalAdminStore.kChats;
  static const _kLlms = 'nj.llm.providers', _kActive = 'nj.llm.active', _kKeys = 'nj.llm.keys';
  static String _kProfile(String id) => 'nj.profile.$id';

  @override
  bool get isLocal => true;

  String _id(String prefix) => '$prefix${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}${_ids++}';

  Future<List<Map<String, dynamic>>> _readList(String key) async {
    final s = await _prefs.getString(key);
    if (s == null) return [];
    try {
      return [for (final e in jsonDecode(s) as List) e as Map<String, dynamic>];
    } on FormatException {
      return [];
    }
  }

  Future<void> _writeList(String key, List<Map<String, dynamic>> list) => _prefs.setString(key, jsonEncode(list));

  // --------------------------------------------------------------- Auth
  @override
  Future<UserProfile?> restoreSession() => accounts.currentUser();

  @override
  Future<(UserProfile, String)> signIn({required String email, required String password, required bool asAdmin}) async =>
      (await accounts.signIn(email: email, password: password, asAdmin: asAdmin), 'local');

  @override
  Future<bool> signupOpen() async => (await accounts.settings()).signupOpen;

  @override
  Future<bool> firstAccountFree() => accounts.firstAccountFree();

  @override
  Future<void> signUp({required String name, required String email, required String password, String department = '', String reason = ''}) =>
      accounts.signUp(name: name, email: email, password: password, department: department, reason: reason);

  @override
  Future<void> signOut() => accounts.signOut();

  @override
  Future<void> changePassword(String current, String next) => accounts.changePassword(current, next);

  @override
  Future<UsageSummary> myUsage() async => accounts.usage((await _me()).id);

  Future<UserProfile> _me() async => await accounts.currentUser() ?? (throw const ApiException('Please sign in.', statusCode: 401));

  bool _mine(Map<String, dynamic> j, UserProfile me) => j['owner_id'] == me.id;

  // ----------------------------------------------------------- Projects
  @override
  Future<List<ReferenceProject>> projects() async {
    final me = await _me();
    final chats = await this.chats();
    return [
      for (final j in await _readList(_kProjects))
        if (_mine(j, me))
          ReferenceProject.fromJson(j).copyWith(chatCount: chats.where((c) => c.projectId == j['id']).length),
    ];
  }

  @override
  Future<ReferenceProject> saveProject({String? id, required String name, required ProjectScan scan}) async {
    final me = await _me();
    final list = await _readList(_kProjects);
    final old = id == null ? null : list.where((j) => j['id'] == id && _mine(j, me)).firstOrNull;
    if (id != null && old == null) throw const ApiException('That project wasn’t found.', statusCode: 404);
    final chosen = id == null ? const <String, bool>{} : {for (final w in (await designProfile(id)).widgets) w.name: w.reuse};
    final profile = scan.profile.copyWith(widgets: [for (final w in scan.profile.widgets) w.copyWith(reuse: chosen[w.name])]);
    final project = ReferenceProject(
      id: id ?? _id('p'),
      name: old?['name'] as String? ?? name,
      path: '',
      flutterVersion: '—',
      stateManagement: scan.stateManagement,
      widgetCount: profile.widgets.length,
      chatCount: id == null ? 0 : (await chats()).where((c) => c.projectId == id).length,
    );
    await _prefs.setString(_kProfile(project.id), jsonEncode(profile.toJson()));
    final json = {...project.toJson(), 'owner_id': me.id};
    await _writeList(_kProjects, old == null ? [...list, json] : [for (final j in list) j['id'] == id ? json : j]);
    return project;
  }

  @override
  Future<({String name, List<ProjectFile> files})> cloneProject({required String url, required String branch, required String token}) async =>
      throw const ApiException('Adding a project from Git needs the Studio server. Choose its folder instead.');

  @override
  Future<DesignProfile> designProfile(String projectId) async {
    final s = await _prefs.getString(_kProfile(projectId));
    return s == null ? DesignProfile.empty : DesignProfile.fromJson(jsonDecode(s) as Map<String, dynamic>);
  }

  @override
  Future<void> setWidgetReuse(String projectId, String widget, bool reuse) async {
    final p = await designProfile(projectId);
    final next = p.copyWith(widgets: [for (final w in p.widgets) w.name == widget ? w.copyWith(reuse: reuse) : w]);
    await _prefs.setString(_kProfile(projectId), jsonEncode(next.toJson()));
  }

  @override
  Future<void> deleteProject(String id) async {
    await _writeList(_kProjects, [for (final j in await _readList(_kProjects)) if (j['id'] != id) j]);
    await _prefs.remove(_kProfile(id));
  }

  // -------------------------------------------------------------- Chats
  @override
  Future<List<Chat>> chats() async {
    final me = await _me();
    return [for (final j in await collab.decorate([for (final j in await _readList(_kChats)) if (_mine(j, me)) j])) Chat.fromJson(j)];
  }

  @override
  Future<Chat> chat(String id) async =>
      (await chats()).firstWhere((c) => c.id == id, orElse: () => throw const ApiException('That chat wasn’t found.', statusCode: 404));

  @override
  Future<Revision> restoreRevision(Chat chat, String revisionId) async {
    final from = chat.revisions.firstWhere((r) => r.id == revisionId);
    final rev = Revision(id: _nextRevisionId(chat), note: 'Restored REV ${from.id}', time: DateTime.now(), html: from.html, model: from.model);
    await saveChat(chat.copyWith(revisions: [...chat.revisions, rev], updated: rev.time));
    return rev;
  }

  @override
  Future<Chat> createChat({required String title, String? projectId, String? styleId, required InputKind input}) async {
    if (styleId != null) await collab.checkUsable(styleId);
    final c = Chat(id: _id('c'), title: title, projectId: styleId == null ? projectId : null, styleId: styleId, input: input, updated: DateTime.now(), messages: const [], revisions: const []);
    await saveChat(c);
    return (await chats()).firstWhere((x) => x.id == c.id, orElse: () => c);
  }

  @override
  Future<void> saveChat(Chat chat) async {
    final me = await _me();
    final list = await _readList(_kChats);
    final i = list.indexWhere((j) => j['id'] == chat.id);
    if (i >= 0 && !_mine(list[i], me)) throw const ApiException('That chat wasn’t found.', statusCode: 404);
    // Don't store half-written answers.
    final clean = {...chat.copyWith(messages: [for (final m in chat.messages) if (!m.pending) m]).toJson(), 'owner_id': me.id};
    if (i < 0) {
      list.insert(0, clean);
    } else {
      list[i] = clean;
    }
    await _writeList(_kChats, list);
  }

  @override
  Future<Chat> setReference(Chat chat, {String? projectId, String? styleId}) async {
    if (styleId != null) await collab.checkUsable(styleId);
    if (projectId != null && !(await projects()).any((p) => p.id == projectId)) throw const ApiException('That project wasn’t found.', statusCode: 404);
    final name = styleId == null ? '' : (await collab.profileFor(styleId))?.$2 ?? '';
    final next = chat.withReference(projectId: projectId, styleId: styleId, styleName: name);
    await saveChat(next);
    return next;
  }

  @override
  Future<void> deleteChat(String id) async {
    final me = await _me();
    await _writeList(_kChats, [for (final j in await _readList(_kChats)) if (j['id'] != id || !_mine(j, me)) j]);
  }

  /// Reference profile and its name: a shared style wins over a project; a
  /// deleted style means no reference.
  Future<(DesignProfile?, String?)> _reference(Chat chat) async {
    final style = chat.styleId == null ? null : await collab.profileFor(chat.styleId!);
    if (style != null) return (style.$1, '${style.$2} (shared style)');
    if (chat.styleId != null || chat.projectId == null) return (null, null);
    final project = (await projects()).where((p) => p.id == chat.projectId).firstOrNull;
    return project == null ? (null, null) : (await designProfile(project.id), project.name);
  }

  @override
  Future<PlanReply> plan({required Chat chat, required String prompt, List<Attachment> attachments = const [], required LlmProvider provider, List<Finding> findings = const [], bool retry = false, String? edit}) async {
    final (:asked, :waiting, :talk) = openRequest(chat.messages);
    if (attachments.isEmpty && isSmallTalk(prompt)) return (id: null, plan: null, text: smallTalkReply(prompt, waiting: waiting != null));
    final problem = cantRead(attachments, vision: provider.vision, text: prompt);
    if (problem != null) return (id: null, plan: null, text: problem);
    attachments = [for (final m in asked) ...m.attachments, ...attachments];
    final me = await _me();
    await accounts.checkLimit(me.id); // no point planning what can't be built
    final (profile, projectName) = await _reference(chat);
    final images = attachments.where((a) => a.kind == AttachmentKind.image && a.bytes != null).take(_maxImages).toList();
    // The latest message goes last: a small model follows best what it reads last.
    final text = StringBuffer(_documents(attachments, provider, images));
    if (asked.isNotEmpty) text.write('The conversation so far, oldest first:\n${talk.reversed.take(12).toList().reversed.join('\n')}');
    if (waiting != null) {
      text.write('\n\nYour last plan, which they have not approved. If the latest message changes it, update it:\n${waiting.toPrompt()}\nYou asked: ${waiting.questions.map((q) => q.question).join(' / ')}');
    }
    if (chat.revisions.isNotEmpty) text.write('\n\nThis chat already has a screen; the message may be a change to it.');
    final design = profile?.toPrompt() ?? '';
    if (design.isNotEmpty) text.write('\n\nThe screens must follow the reference "$projectName":\n$design');
    text.write('\n\n${asked.isEmpty ? 'Request' : 'Their latest message'}: $prompt');
    final started = DateTime.now();
    final String answer;
    try {
      answer = await llm.complete(
        provider: provider,
        apiKey: await _key(provider.id),
        temperature: provider.tempQuestions,
        json: true,
        messages: [
          {'role': 'system', 'content': Prompts.planSystem},
          {
            'role': 'user',
            'content': provider.vision && images.isNotEmpty
                ? [
                    {'type': 'text', 'text': text.toString()},
                    for (final img in images) {'type': 'image_url', 'image_url': {'url': img.dataUrl}},
                  ]
                : text.toString(),
          },
        ],
      );
    } catch (e) {
      await accounts.recordUsage(me.id, kind: 'plan', model: provider.model, success: false, error: e.toString(), chatId: chat.id);
      rethrow;
    }
    final seconds = DateTime.now().difference(started).inMilliseconds / 1000;
    final j = extractJson(stripThinking(answer));
    final reply = j != null && const {'unclear', 'other'}.contains(j['kind']?.toString().trim().toLowerCase());
    final ok = reply || j != null && ((j['summary']?.toString() ?? '').isNotEmpty || j['questions'] is List);
    await accounts.recordUsage(me.id, kind: 'plan', model: provider.model, success: ok, error: ok ? '' : 'No JSON plan', seconds: seconds, chatId: chat.id);
    if (!ok) throw const ApiException('The model didn’t send a plan. Try again, or describe the screen in other words.');
    if (reply) {
      final said = j['reply']?.toString().trim() ?? '';
      return (id: null, plan: null, text: [for (final f in findings) '**${f.title}**\n${f.text}', said.isEmpty ? unclearRequest : said, if (findings.isNotEmpty && said.isNotEmpty && !said.contains('?')) nextScreen].join('\n\n'));
    }
    // Only here: a plan saved earlier keeps all its questions.
    if (j['questions'] is List) j['questions'] = (j['questions'] as List).take(3).toList();
    if (attachments.where((a) => a.text != null).length < 2) j.remove('files'); // the summary says it all
    final plan = DesignPlan.fromJson(j).withFindings(findings);
    return (id: null, plan: plan, text: plan.summary);
  }

  static const _maxImages = 3; // in one request, like the backend

  /// The documents, cut to what fits next to the instructions and the answer.
  /// A short one goes whole, the long ones share the rest (same sums as
  /// doc_chars and _shares in the backend).
  String _documents(List<Attachment> files, LlmProvider provider, List<Attachment> images) {
    final answers = math.min(2 * provider.maxOutputTokens, provider.contextWindow ~/ 2);
    var left = math.max(6000, (provider.contextWindow - answers - 3000) * 3 - 4000 * images.length);
    final docs = files.where((a) => a.text != null).toList();
    final shares = <Attachment, int>{};
    for (final (i, d) in ([...docs]..sort((a, b) => a.text!.length.compareTo(b.text!.length))).indexed) {
      left -= shares[d] = math.min(d.text!.length, left ~/ (docs.length - i));
    }
    final out = StringBuffer();
    if (provider.vision && images.isNotEmpty) out.write('Pictures shown, in this order: ${images.map((i) => i.name).join('; ')}\n\n');
    for (final d in docs) {
      final t = d.text!, room = shares[d]!;
      out.write('--- Attached document: ${d.name} ---\n${t.length > room ? '${t.substring(0, room)}\n[The rest was too long to include. Say so in the summary.]' : t}\n--- end of ${d.name} ---\n\n');
    }
    return out.toString();
  }

  /// Here the app itself does the work, so there is nobody to ask or to stop.
  @override
  Future<WorkProgress?> progress(String chatId, {int seen = 0}) async => null;
  @override
  Future<({String reply, Revision revision})> fixDesign(String chatId) async => throw const ApiException('The design check needs the Studio server.');

  @override
  Future<({String id, String reply})> checkRequirements(String chatId, LlmProvider provider) async => throw const ApiException('The requirement check needs the Studio server.');

  @override
  Future<FlutterCode> flutterCode({required Chat chat, required Revision revision, required LlmProvider provider}) async {
    if (revision.html.isEmpty) throw ApiException('REV ${revision.id} has no HTML here to make Flutter code from.');
    final me = await _me();
    await accounts.checkLimit(me.id);
    final key = await _key(provider.id);
    final answers = math.min(2 * provider.maxOutputTokens, provider.contextWindow ~/ 2);
    final room = math.max(6000, (provider.contextWindow - answers - 3000) * 3);
    final messages = FlutterCodePrompt.messages(html: revision.html, revisionId: revision.id, room: room);
    final started = DateTime.now();
    double secs() => DateTime.now().difference(started).inMilliseconds / 1000;
    String answer;
    try {
      // Not complete(): it trims, and the next part may start with indentation.
      Future<String> ask(List<Map<String, dynamic>> m) async {
        final b = StringBuffer();
        await for (final p in llm.chat(provider: provider, apiKey: key, messages: m, temperature: provider.tempFlutter)) {
          b.write(p);
        }
        return b.toString().replaceAll(RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false), '').replaceAll(RegExp(r'^[\s\S]*?</think>', caseSensitive: false), '');
      }

      answer = await ask(messages);
      for (var i = 0; i < 4 && dartCutOff(answer); i++) {
        final more = await ask([
          ...messages,
          {'role': 'assistant', 'content': answer},
          {'role': 'user', 'content': FlutterCodePrompt.goOn},
        ]);
        if (more.trim().isEmpty) break;
        answer = joinParts(answer, more);
      }
    } catch (e) {
      await accounts.recordUsage(me.id, kind: 'flutter', model: provider.model, success: false, error: e.toString(), seconds: secs(), chatId: chat.id);
      rethrow;
    }
    final code = extractDart(answer);
    final why = code != null ? '' : (dartCutOff(answer) ? FlutterCodePrompt.tooLong : FlutterCodePrompt.noCode);
    await accounts.recordUsage(me.id, kind: 'flutter', model: provider.model, success: code != null, error: why, seconds: secs(), chatId: chat.id);
    if (code == null) throw ApiException(why);
    return FlutterCode(revisionId: revision.id, code: code, fileName: dartFileName(chat.title, revision.id), model: provider.model, seconds: secs(), htmlSize: revision.html.length, time: DateTime.now());
  }

  @override
  Future<bool> stop(String chatId) async => false;

  @override
  Future<List<String>?> pdfPages(Attachment pdf) async => null;

  @override
  Future<String> readPart({required Chat chat, required String title, required String text, required List<Uint8List> pictures, required LlmProvider provider}) async {
    final me = await _me();
    await accounts.checkLimit(me.id);
    final ask = 'This part: $title\n\n${text.trim().isEmpty ? 'It has no text, only pictures.' : text}';
    try {
      final answer = await llm.complete(provider: provider, apiKey: await _key(provider.id), temperature: 0.1, messages: [
        {'role': 'system', 'content': Prompts.readSystem},
        {
          'role': 'user',
          'content': pictures.isEmpty
              ? ask
              : [
                  {'type': 'text', 'text': ask},
                  for (final p in pictures) {'type': 'image_url', 'image_url': {'url': 'data:image/png;base64,${base64Encode(p)}'}},
                ],
        },
      ]);
      await accounts.recordUsage(me.id, kind: 'read', model: provider.model, success: true, chatId: chat.id);
      return answer;
    } catch (e) {
      await accounts.recordUsage(me.id, kind: 'read', model: provider.model, success: false, error: e.toString(), chatId: chat.id);
      rethrow;
    }
  }

  @override
  Stream<GenerationEvent> generate({required Chat chat, required String prompt, List<Attachment> attachments = const [], required LlmProvider provider, PlanApproval? approval, bool retry = false, String? edit}) async* {
    if (approval == null && attachments.isEmpty && isSmallTalk(prompt)) {
      yield GenerationEvent.done(reply: smallTalkReply(prompt));
      return;
    }
    final me = await _me();
    await accounts.checkLimit(me.id); // over the limit: no model call
    final key = await _key(provider.id);
    if (approval != null) {
      // Build from the agreed plan, with the files of the planned message.
      prompt = [approval.originalPrompt, approval.plan.toPrompt(), prompt].where((s) => s.trim().isNotEmpty).join('\n\n');
      attachments = approval.originalAttachments;
    }
    final (profile, projectName) = await _reference(chat);

    final images = attachments.where((a) => a.kind == AttachmentKind.image && a.bytes != null).take(_maxImages).toList();
    if (attachments.isNotEmpty) yield GenerationEvent.step('Read ${attachments.length} file${attachments.length == 1 ? '' : 's'}');
    if (images.isNotEmpty && !provider.vision) {
      yield const GenerationEvent.step('Images skipped: this model is not set to read images');
    }

    // Conversation so far: earlier requests, and the current HTML to edit.
    final current = chat.current;
    final earlier = chat.messages.where((m) => m.sender == Sender.user && !m.pending).map((m) => '- ${m.text}').toList();
    final userText = StringBuffer(_documents(attachments, provider, images))
      ..writeln(current == null ? 'Create this screen:' : 'Change the current screen as asked. Keep everything else the same.')
      ..writeln(prompt);
    if (earlier.length > 1) {
      userText
        ..writeln('\nEarlier requests in this chat (for context):')
        ..writeln(earlier.take(earlier.length - 1).toList().reversed.take(6).toList().reversed.join('\n'));
    }
    final messages = <Map<String, dynamic>>[
      {'role': 'system', 'content': Prompts.system(profile: profile, projectName: projectName, mobileFirst: true)},
      if (current != null) {'role': 'assistant', 'content': 'Current screen (REV ${current.id}):\n```html\n${current.html}\n```'},
      {
        'role': 'user',
        'content': provider.vision && images.isNotEmpty
            ? [
                {'type': 'text', 'text': userText.toString()},
                for (final img in images) {'type': 'image_url', 'image_url': {'url': img.dataUrl}},
              ]
            : userText.toString(),
      },
    ];

    yield GenerationEvent.step('Sent to ${provider.name} · ${provider.model}');
    final started = DateTime.now();
    final answer = StringBuffer();
    var lastReport = 0;
    try {
      await for (final piece in llm.chat(provider: provider, apiKey: key, messages: messages, temperature: provider.tempHtml)) {
        answer.write(piece);
        if (answer.length - lastReport > 400) {
          lastReport = answer.length;
          yield GenerationEvent.progress(answer.length);
        }
      }
      if (isCutOff(stripThinking(answer.toString()))) throw const ApiException(cutOffMessage);
    } catch (e) {
      final secs = DateTime.now().difference(started).inMilliseconds / 1000;
      await accounts.recordUsage(me.id, kind: 'generate', model: provider.model, success: false, error: e.toString(), seconds: secs, chatId: chat.id);
      rethrow;
    }
    final text = stripThinking(answer.toString());
    final (:html, :note) = extractHtml(text);
    final seconds = DateTime.now().difference(started).inMilliseconds / 1000;
    await accounts.recordUsage(me.id,
        kind: 'generate', model: provider.model, success: html != null, error: html == null ? 'No HTML in the answer' : '', seconds: seconds, chatId: chat.id);

    if (html == null) {
      // The model answered in words (e.g. "explain the structure").
      yield GenerationEvent.done(reply: text.isEmpty ? 'The model sent an empty answer.' : text);
      return;
    }
    yield const GenerationEvent.step('Checked the HTML');
    final rev = Revision(id: _nextRevisionId(chat), note: approval != null ? 'Built from the plan' : _short(prompt), time: DateTime.now(), html: html, model: provider.model, seconds: seconds);
    yield GenerationEvent.done(revision: rev, reply: note.isEmpty ? 'Done.' : note);
  }

  @override
  Future<SrsAnalysis> analyseSrs({required Attachment document, required LlmProvider provider}) async {
    if (document.text == null) throw ApiException(document.note ?? 'No text could be read from ${document.name}.');
    final me = await _me();
    await accounts.checkLimit(me.id);
    final String answer;
    try {
      answer = await llm.complete(
      provider: provider,
      apiKey: await _key(provider.id),
      temperature: provider.tempQuestions,
      json: true,
      messages: [
        {'role': 'system', 'content': Prompts.srsSystem},
        {'role': 'user', 'content': 'Document: ${document.name}\n\n${document.text}'},
      ],
    );
    } catch (e) {
      await accounts.recordUsage(me.id, kind: 'srs', model: provider.model, success: false, error: e.toString());
      rethrow;
    }
    final j = extractJson(answer);
    await accounts.recordUsage(me.id, kind: 'srs', model: provider.model, success: j != null, error: j == null ? 'No JSON in the answer' : '');
    if (j == null) throw ApiException('The model didn’t return a screen list. Answer started with: ${answer.length > 160 ? answer.substring(0, 160) : answer}');
    return SrsAnalysis(
      document: document,
      summary: j['summary']?.toString() ?? '',
      questions: [for (final q in (j['questions'] as List? ?? const [])) q.toString()],
      screens: [
        for (final (i, s) in (j['screens'] as List? ?? const []).indexed)
          if (s is Map) SrsScreen(s['code']?.toString() ?? 'S${i + 1}', s['name']?.toString() ?? 'Screen ${i + 1}', s['summary']?.toString() ?? '', s['refs']?.toString() ?? ''),
      ],
    );
  }

  // ------------------------------------------------------- AI providers
  Future<Map<String, String>> _keys() async {
    final s = await _prefs.getString(_kKeys);
    return s == null ? {} : Map<String, String>.from(jsonDecode(s) as Map);
  }

  Future<String?> _key(String id) async {
    await _syncEnvModel();
    return (await _keys())[id];
  }

  /// Keeps the dev_accounts.env model saved and in step with that file.
  Future<void> _syncEnvModel() => _envSynced ??= () async {
        if (!_envModel.isSet) return;
        final list = await _readList(_kLlms);
        final i = list.indexWhere((j) => j['id'] == DevModel.id);
        final saved = _envModel.apply(i < 0 ? null : LlmProvider.fromJson(list[i]));
        final json = saved.copyWith(apiKey: null).toJson(includeId: true)..['source'] = 'env';
        if (i < 0) {
          list.add(json);
        } else {
          list[i] = json;
        }
        await _writeList(_kLlms, list);
        if (_envModel.apiKey.isNotEmpty) {
          final keys = await _keys()..[DevModel.id] = _envModel.apiKey;
          await _prefs.setString(_kKeys, jsonEncode(keys));
        }
        if (await _prefs.getString(_kActive) == null) await _prefs.setString(_kActive, DevModel.id);
      }();

  @override
  Future<LlmSettings> llmSettings() async {
    await _syncEnvModel();
    final keys = await _keys();
    final me = await accounts.currentUser();
    final list = [
      for (final j in await _readList(_kLlms))
        if (j['owner'] == null || j['owner'] == _shared || j['owner'] == me?.id) LlmProvider.fromJson(j).copyWith(hasApiKey: keys.containsKey(j['id']), editable: _mayEdit(j, me)),
    ];
    // My choice, else the one chosen before choices were per person, else the first.
    final chosen = [await _prefs.getString(_kMine(me)), await _prefs.getString(_kActive), list.firstOrNull?.id];
    return LlmSettings(providers: list, activeId: chosen.where((id) => list.any((p) => p.id == id)).firstOrNull);
  }

  /// Who added a model: that person's id, or [_shared] when an admin did.
  /// Nothing on models saved before this: everyone keeps those.
  static const _shared = 'shared';
  static String _kMine(UserProfile? me) => me == null ? _kActive : '$_kActive.${me.id}';
  static bool _mayEdit(Map<String, dynamic> j, UserProfile? me) => j['owner'] == null || (j['owner'] == _shared ? me?.role.isAdmin ?? false : j['owner'] == me?.id);

  Future<void> _checkMayEdit(Map<String, dynamic>? j) async {
    if (j != null && !_mayEdit(j, await accounts.currentUser())) throw const ApiException('An admin looks after this model.', statusCode: 403);
  }

  @override
  Future<LlmProvider> saveLlmProvider(LlmProvider p) async {
    if (!looksSelfHosted(p.baseUrl)) throw const ApiException(outsideAddress, statusCode: 422);
    final id = p.isNew ? _id('m') : p.id;
    final list = await _readList(_kLlms);
    final i = list.indexWhere((j) => j['id'] == id);
    await _checkMayEdit(i < 0 ? null : list[i]);
    if (p.apiKey != null) {
      final keys = await _keys();
      p.apiKey!.isEmpty ? keys.remove(id) : keys[id] = p.apiKey!;
      await _prefs.setString(_kKeys, jsonEncode(keys));
    } else if (p.copyKeyFrom != null) {
      final from = list.where((j) => j['id'] == p.copyKeyFrom && j['base_url'] == p.baseUrl).firstOrNull;
      await _checkMayEdit(from);
      final keys = await _keys();
      if (keys[from?['id']] case final String k) await _prefs.setString(_kKeys, jsonEncode({...keys, id: k}));
    }
    final saved = p.copyWith(id: id, apiKey: null, hasApiKey: (await _keys()).containsKey(id));
    final me = await accounts.currentUser();
    final owner = i >= 0 ? list[i]['owner'] : me?.role.isAdmin ?? false ? _shared : me?.id;
    final json = {...saved.toJson(includeId: true), if (owner != null) 'owner': owner};
    if (i < 0) {
      list.add(json);
    } else {
      list[i] = json;
    }
    await _writeList(_kLlms, list);
    return saved;
  }

  @override
  Future<void> deleteLlmProvider(String id) async {
    final all = await _readList(_kLlms);
    await _checkMayEdit(all.where((j) => j['id'] == id).firstOrNull);
    await _writeList(_kLlms, [for (final j in all) if (j['id'] != id) j]);
    final keys = await _keys()..remove(id);
    await _prefs.setString(_kKeys, jsonEncode(keys));
  }

  @override
  Future<void> setActiveLlm(String id) async => _prefs.setString(_kMine(await accounts.currentUser()), id);

  @override
  Future<LlmTestResult> testLlm(LlmProvider p) async => probe.test(p, apiKey: p.apiKey ?? (p.isNew ? null : await _key(p.id)));

  @override
  Future<LlmTestResult> listLlmModels(LlmProvider p) => testLlm(p.copyWith(model: '')); // without a model it only lists

  @override
  Future<GoogleSignIn> googleSignIn() async => const GoogleSignIn();

  @override
  Future<void> startGoogleSignIn() async => throw const ApiException('This needs the Studio server.');

  // ------------------------------------------------------------ helpers
  String _nextRevisionId(Chat c) {
    final used = c.revisions.where((r) => r.id.length == 1).map((r) => r.id.codeUnitAt(0));
    final last = used.isEmpty ? 64 : used.reduce((a, b) => a > b ? a : b);
    return last >= 90 ? 'R${c.revisions.length + 1}' : String.fromCharCode(last + 1);
  }

  String _short(String s) {
    final w = s.trim().split(RegExp(r'\s+'));
    return w.length > 6 ? '${w.take(6).join(' ')}…' : s.trim();
  }
}
