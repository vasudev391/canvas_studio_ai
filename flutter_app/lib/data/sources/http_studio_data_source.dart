import 'dart:convert';
import 'dart:typed_data';

import '../../core/network/api_client.dart';
import '../../core/network/token_store.dart';
import '../../services/flutter_code.dart';
import '../../services/project_scanner.dart';
import '../models/models.dart';
import 'studio_data_source.dart';

/// Talks to the FastAPI backend (which stores data and calls the model).
/// Endpoint names follow nj-ui-studio-CLAUDE.md; change paths here only.
class HttpStudioDataSource implements StudioDataSource {
  HttpStudioDataSource(this._api, this._tokens);
  final ApiClient _api;
  final TokenStore _tokens;

  @override
  bool get isLocal => false;

  List<Map<String, dynamic>> _list(dynamic body, String key) =>
      [for (final e in (body is Map ? body[key] : body) as List? ?? const []) e as Map<String, dynamic>];

  Map<String, dynamic> _file(Attachment a) => {
        'name': a.name,
        'mime': a.mime,
        if (a.text != null) 'text': a.text,
        if (a.kind == AttachmentKind.image && a.dataUrl != null) 'data_url': a.dataUrl,
      };

  // -------------------------------------------------------------- Auth
  @override
  Future<UserProfile?> restoreSession() async {
    if (_tokens.token == null && _tokens.refresh == null) return null;
    return UserProfile.fromJson(await _api.get('/api/me') as Map<String, dynamic>);
  }

  @override
  Future<(UserProfile, String)> signIn({required String email, required String password, required bool asAdmin}) async {
    final body = await _api.post('/api/auth/login', body: {'email': email, 'password': password, 'as_admin': asAdmin}) as Map<String, dynamic>;
    _tokens.refresh = body['refresh'] as String?;
    return (UserProfile.fromJson(body['user'] as Map<String, dynamic>), body['access'] as String);
  }

  @override
  Future<bool> firstAccountFree() async => false;

  @override
  Future<bool> signupOpen() async => (await _api.get('/api/auth/options') as Map)['signup_open'] as bool? ?? true;

  @override
  Future<void> signUp({required String name, required String email, required String password, String department = '', String reason = ''}) =>
      _api.post('/api/auth/signup', body: {'name': name, 'email': email, 'password': password, 'department': department, 'reason': reason});

  @override
  Future<void> signOut() async {
    final refresh = _tokens.refresh;
    _tokens.refresh = null;
    if (refresh != null) await _api.post('/api/auth/logout', body: {'refresh': refresh});
  }

  @override
  Future<void> changePassword(String current, String next) async {
    // The server ends every other session and returns a fresh pair for this one.
    final body = await _api.post('/api/auth/change-password', body: {'current': current, 'new': next}) as Map<String, dynamic>;
    _tokens
      ..token = body['access'] as String?
      ..refresh = body['refresh'] as String?;
  }

  @override
  Future<UsageSummary> myUsage() async => UsageSummary.fromJson(await _api.get('/api/me/usage') as Map<String, dynamic>);

  // ---------------------------------------------------------- Projects
  @override
  Future<List<ReferenceProject>> projects() async =>
      [for (final j in _list(await _api.get('/api/projects'), 'projects')) ReferenceProject.fromJson(j)];

  @override
  Future<ReferenceProject> saveProject({String? id, required String name, required ProjectScan scan}) async {
    final body = {'profile': scan.profile.toJson(), 'state_management': scan.stateManagement};
    return ReferenceProject.fromJson(
        (id == null ? await _api.post('/api/projects', body: {'name': name, ...body}) : await _api.put('/api/projects/$id/profile', body: body)) as Map<String, dynamic>);
  }

  @override
  Future<({String name, List<ProjectFile> files})> cloneProject({required String url, required String branch, required String token}) async {
    final j = await _api.post('/api/projects/clone', body: {'url': url, 'branch': branch, 'token': token}, timeout: const Duration(minutes: 5)) as Map<String, dynamic>;
    return (name: j['name'] as String, files: [for (final f in _list(j, 'files')) (path: f['path'] as String, text: f['text'] as String)]);
  }

  @override
  Future<DesignProfile> designProfile(String projectId) async =>
      DesignProfile.fromJson(await _api.get('/api/projects/$projectId/profile') as Map<String, dynamic>);

  @override
  Future<void> setWidgetReuse(String projectId, String widget, bool reuse) =>
      _api.patch('/api/projects/$projectId/widgets/$widget', body: {'reuse': reuse});

  @override
  Future<void> deleteProject(String id) => _api.delete('/api/projects/$id');

  // ------------------------------------------------------------- Chats
  @override
  Future<List<Chat>> chats() async => [for (final j in _list(await _api.get('/api/chats?screens=false'), 'chats')) Chat.fromJson(j)];

  @override
  Future<Chat> chat(String id) async => Chat.fromJson(await _api.get('/api/chats/$id') as Map<String, dynamic>);

  @override
  Future<Revision> restoreRevision(Chat chat, String revisionId) async =>
      Revision.fromJson(await _api.post('/api/chats/${chat.id}/restore', body: {'revision': revisionId}) as Map<String, dynamic>);

  @override
  Future<({String reply, Revision revision})> fixDesign(String chatId) async {
    final j = await _api.post('/api/chats/$chatId/fix-design') as Map<String, dynamic>;
    return (reply: j['reply'] as String? ?? '', revision: Revision.fromJson(j['revision'] as Map<String, dynamic>));
  }

  @override
  Future<({String id, String reply})> checkRequirements(String chatId, LlmProvider provider) async {
    final j = await _api.post('/api/chats/$chatId/check-requirements', body: {'provider_id': provider.id}, timeout: ApiClient.modelTimeout) as Map<String, dynamic>;
    return (id: j['message_id'].toString(), reply: j['reply'] as String? ?? '');
  }

  @override
  Future<FlutterCode> flutterCode({required Chat chat, required Revision revision, required LlmProvider provider}) async {
    final j = await _api.post('/api/chats/${chat.id}/flutter-code', body: {'provider_id': provider.id, 'revision': revision.id}, timeout: ApiClient.modelTimeout) as Map<String, dynamic>;
    return FlutterCode(
      revisionId: j['revision']?.toString() ?? revision.id,
      code: j['code'] as String? ?? '',
      fileName: j['file_name'] as String? ?? dartFileName(chat.title, revision.id),
      model: j['model'] as String? ?? provider.model,
      seconds: (j['seconds'] as num?)?.toDouble(),
      htmlSize: revision.size ?? revision.html.length,
      time: DateTime.now(),
    );
  }

  @override
  Future<Chat> createChat({required String title, String? projectId, String? styleId, required InputKind input}) async => Chat.fromJson(
      await _api.post('/api/chats', body: {'title': title, 'project_id': projectId, if (styleId != null) 'style_id': styleId, 'input': input.name}) as Map<String, dynamic>);

  @override
  Future<Chat> setReference(Chat chat, {String? projectId, String? styleId}) async {
    final j = await _api.put('/api/chats/${chat.id}/reference', body: {'project_id': projectId, 'style_id': styleId}) as Map<String, dynamic>;
    return chat.withReference(projectId: j['project_id']?.toString(), styleId: j['style_id']?.toString(), styleName: j['style_name'] as String? ?? '');
  }

  @override
  Future<void> saveChat(Chat chat) => _api.patch('/api/chats/${chat.id}', body: {'title': chat.title, 'archived': chat.archived});

  @override
  Future<void> deleteChat(String id) => _api.delete('/api/chats/$id');

  @override
  Stream<GenerationEvent> generate({required Chat chat, required String prompt, List<Attachment> attachments = const [], required LlmProvider provider, PlanApproval? approval, bool retry = false, String? edit}) async* {
    yield GenerationEvent.step(approval == null ? 'Sent to ${provider.name} through the Studio server' : 'Building from the approved plan with ${provider.name}');
    final body = await _api.post('/api/generate-ui', body: {
      'chat_id': chat.id,
      'prompt': prompt,
      'provider_id': provider.id,
      'files': approval == null ? [for (final a in attachments) _file(a)] : const [],
      if (approval != null) 'plan_message_id': approval.messageId,
      if (approval != null) 'answers': approval.plan.answers,
      if (retry) 'retry': true,
      if (edit != null) 'edit': edit,
    }, timeout: ApiClient.modelTimeout) as Map<String, dynamic>;
    yield GenerationEvent.done(
      revision: body['revision'] is Map ? Revision.fromJson(body['revision'] as Map<String, dynamic>) : null,
      reply: body['reply'] as String? ?? 'Done.',
    );
  }

  @override
  Future<PlanReply> plan({required Chat chat, required String prompt, List<Attachment> attachments = const [], required LlmProvider provider, List<Finding> findings = const [], bool retry = false, String? edit}) async {
    final body = await _api.post('/api/plan-ui', body: {
      'chat_id': chat.id,
      'prompt': prompt,
      'provider_id': provider.id,
      'files': [for (final a in attachments) _file(a)],
      if (findings.isNotEmpty) 'findings': [for (final f in findings) f.toJson()],
      if (retry) 'retry': true,
      if (edit != null) 'edit': edit,
    }, timeout: ApiClient.modelTimeout) as Map<String, dynamic>;
    final plan = body['plan'] is Map ? DesignPlan.fromJson(Map<String, dynamic>.from(body['plan'] as Map)) : null;
    return (id: body['message_id']?.toString(), plan: plan, text: plan?.summary ?? body['reply']?.toString() ?? '');
  }

  @override
  Future<WorkProgress?> progress(String chatId, {int seen = 0}) async {
    final j = await _api.get('/api/chats/$chatId/progress?seen=$seen') as Map<String, dynamic>;
    if (j['working'] != true) return null;
    return (
      building: j['kind'] == 'build',
      screens: [for (final s in _list(j, 'screens')) (name: s['name']?.toString() ?? '', state: s['state']?.toString() ?? '')],
      revision: j['revision'] is Map ? Revision.fromJson(j['revision'] as Map<String, dynamic>) : null,
    );
  }

  @override
  Future<bool> stop(String chatId) async => (await _api.post('/api/chats/$chatId/stop') as Map)['stopped'] == true;

  @override
  Future<List<String>?> pdfPages(Attachment pdf) async {
    if (pdf.dataUrl == null) return null;
    final body = await _api.post('/api/read-pdf', body: {'data_url': pdf.dataUrl}, timeout: ApiClient.modelTimeout) as Map<String, dynamic>;
    return [for (final p in body['pages'] as List? ?? const []) p.toString()];
  }

  @override
  Future<String> readPart({required Chat chat, required String title, required String text, required List<Uint8List> pictures, required LlmProvider provider}) async {
    final body = await _api.post('/api/read-part', body: {
      'chat_id': chat.id,
      'provider_id': provider.id,
      'title': title,
      'text': text,
      'images': [for (final p in pictures) 'data:image/png;base64,${base64Encode(p)}'],
    }, timeout: ApiClient.modelTimeout) as Map<String, dynamic>;
    return body['text']?.toString() ?? '';
  }

  @override
  Future<SrsAnalysis> analyseSrs({required Attachment document, required LlmProvider provider}) async {
    final body = await _api.post('/api/analyze-brd', body: {'provider_id': provider.id, 'file': _file(document)}, timeout: ApiClient.modelTimeout) as Map<String, dynamic>;
    return SrsAnalysis(
      document: document,
      summary: body['summary']?.toString() ?? '',
      questions: [for (final q in (body['questions'] as List? ?? const [])) q is Map ? q['question'].toString() : q.toString()],
      screens: [
        for (final s in (body['screens'] as List? ?? const []))
          SrsScreen((s as Map)['code']?.toString() ?? '', s['name']?.toString() ?? '', s['summary']?.toString() ?? '', s['refs']?.toString() ?? ''),
      ],
    );
  }

  // ------------------------------------------------------- AI providers
  @override
  Future<LlmSettings> llmSettings() async {
    final body = await _api.get('/api/llm/providers') as Map<String, dynamic>;
    return LlmSettings(providers: [for (final j in _list(body, 'providers')) LlmProvider.fromJson(j)], activeId: body['active_id']?.toString(), outsideAllowed: body['outside_allowed'] as bool?);
  }

  @override
  Future<LlmProvider> saveLlmProvider(LlmProvider p) async => LlmProvider.fromJson(
      (p.isNew ? await _api.post('/api/llm/providers', body: p.toJson()) : await _api.patch('/api/llm/providers/${p.id}', body: p.toJson())) as Map<String, dynamic>);

  @override
  Future<void> deleteLlmProvider(String id) => _api.delete('/api/llm/providers/$id');

  @override
  Future<void> setActiveLlm(String id) => _api.post('/api/llm/active', body: {'id': id});

  @override
  Future<LlmTestResult> testLlm(LlmProvider p) async =>
      LlmTestResult.fromJson(await _api.post('/api/llm/test', body: {if (!p.isNew) 'id': p.id, ...p.toJson()}) as Map<String, dynamic>);

  @override
  Future<LlmTestResult> listLlmModels(LlmProvider p) async =>
      LlmTestResult.fromJson(await _api.post('/api/llm/models', body: {if (!p.isNew) 'id': p.id, ...p.toJson()}) as Map<String, dynamic>);

  @override
  Future<GoogleSignIn> googleSignIn() async => GoogleSignIn.fromJson(await _api.get('/api/llm/google') as Map<String, dynamic>);

  @override
  Future<void> startGoogleSignIn() => _api.post('/api/llm/google/sign-in');
}
