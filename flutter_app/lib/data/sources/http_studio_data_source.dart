import '../../core/network/api_client.dart';
import '../models/models.dart';
import 'studio_data_source.dart';

/// Talks to the FastAPI backend. Endpoint names follow the plan in
/// nj-ui-studio-CLAUDE.md; the ones marked (later) belong to the
/// hackathon build. Change paths here only — nothing else needs to know.
class HttpStudioDataSource implements StudioDataSource {
  HttpStudioDataSource(this._api);
  final ApiClient _api;

  List<Map<String, dynamic>> _list(dynamic body, String key) =>
      [for (final e in (body is Map ? body[key] : body) as List? ?? const []) e as Map<String, dynamic>];

  // -------------------------------------------------------------- Auth
  @override
  Future<(UserProfile, String)> signIn() async {
    // Real NJ SSO opens a browser login (OAuth/OIDC) and returns a code that
    // the backend swaps for a token. Ask seniors which provider NJ uses.
    final body = await _api.post('/api/auth/session') as Map<String, dynamic>;
    return (UserProfile.fromJson(body['user'] as Map<String, dynamic>), body['token'] as String);
  }

  @override
  Future<void> signOut() => _api.delete('/api/auth/session');

  // ---------------------------------------------------------- Projects
  @override
  Future<List<ReferenceProject>> projects() async =>
      [for (final j in _list(await _api.get('/api/projects'), 'projects')) ReferenceProject.fromJson(j)];

  @override
  Future<ReferenceProject> project(String id) async =>
      ReferenceProject.fromJson(await _api.get('/api/projects/$id') as Map<String, dynamic>);

  @override
  Stream<double> importProject(String path) async* {
    // (later) POST starts a job; poll it until it is done.
    final job = await _api.post('/api/projects', body: {'path': path}) as Map<String, dynamic>;
    final id = job['job_id'];
    while (true) {
      await Future<void>.delayed(const Duration(seconds: 1));
      final s = await _api.get('/api/jobs/$id') as Map<String, dynamic>;
      final p = (s['progress'] as num?)?.toDouble() ?? 0;
      yield p;
      if (s['status'] == 'done' || p >= 1) break;
      if (s['status'] == 'failed') throw ApiException(s['error']?.toString() ?? 'Analysis failed');
    }
  }

  @override
  Future<DesignProfile> designProfile(String projectId) async =>
      DesignProfile.fromJson(await _api.get('/api/projects/$projectId/profile') as Map<String, dynamic>);

  @override
  Future<void> setWidgetReuse(String projectId, String widget, bool reuse) =>
      _api.patch('/api/projects/$projectId/widgets/$widget', body: {'reuse': reuse});

  // ------------------------------------------------------------- Chats
  @override
  Future<List<Chat>> chats() async => [for (final j in _list(await _api.get('/api/chats'), 'chats')) Chat.fromJson(j)];

  @override
  Future<Chat> createChat({required String title, required String projectId, required InputKind input}) async =>
      Chat.fromJson(await _api.post('/api/chats', body: {'title': title, 'project_id': projectId, 'input': input.name}) as Map<String, dynamic>);

  @override
  Future<void> updateChat(String id, {String? title, bool? archived}) =>
      _api.patch('/api/chats/$id', body: {if (title != null) 'title': title, if (archived != null) 'archived': archived});

  @override
  Future<void> deleteChat(String id) => _api.delete('/api/chats/$id');

  @override
  Stream<GenerationEvent> generate({required String chatId, required String prompt, String? selectedComponent, SummaryLayout? currentLayout, String? providerId}) async* {
    // POST /api/generate-ui answers once the model is done. Show steps
    // locally meanwhile; switch to server-sent events later for live steps.
    yield const GenerationEvent.step('Sent to Qwen with the project profile');
    final body = await _api.post('/api/generate-ui', body: {
      'chat_id': chatId,
      'prompt': prompt,
      if (selectedComponent != null) 'selected_component': selectedComponent,
      if (providerId != null) 'provider_id': providerId,
    }) as Map<String, dynamic>;
    yield const GenerationEvent.step('Checked output with the validator');
    yield GenerationEvent.done(
      revision: Revision.fromJson(body['revision'] as Map<String, dynamic>),
      reply: body['reply'] as String? ?? 'Done.',
      reused: [for (final w in (body['reused'] as List? ?? const [])) w.toString()],
    );
  }

  @override
  Future<Revision> restoreRevision(String chatId, String revisionId) async =>
      Revision.fromJson(await _api.post('/api/chats/$chatId/revisions/$revisionId/restore') as Map<String, dynamic>);

  // ------------------------------------------------------------ Inputs
  @override
  Future<ScreenshotAnalysis> analyseScreenshot({required String projectId, required List<int> bytes, required String fileName}) async {
    // (later) needs a vision-capable model; mapping JSON → model goes here.
    await _api.upload('/api/analyze-screenshot', field: 'file', bytes: bytes, fileName: fileName, fields: {'project_id': projectId});
    throw const ApiException('Screenshot analysis is not on the server yet.');
  }

  @override
  Future<SrsAnalysis> analyseSrs({required String projectId, required List<int> bytes, required String fileName}) async {
    final body = await _api.upload('/api/analyze-brd', field: 'file', bytes: bytes, fileName: fileName, fields: {'project_id': projectId}) as Map<String, dynamic>;
    return SrsAnalysis(
      fileName: fileName,
      pages: (body['pages'] as num?)?.toInt() ?? 0,
      paragraphs: [for (final p in (body['requirements'] as List? ?? const [])) SrsParagraph((p as Map)['screen'] as String?, p['text'] as String? ?? '')],
      screens: [
        for (final s in (body['screens'] as List? ?? const []))
          SrsScreen((s as Map)['code'] as String? ?? '', s['name'] as String? ?? '', s['summary'] as String? ?? '', s['refs'] as String? ?? ''),
      ],
      question: (body['questions'] as List?)?.cast<String>().firstOrNull,
    );
  }

  // ------------------------------------------------------- AI providers
  @override
  Future<LlmSettings> llmSettings() async {
    final body = await _api.get('/api/llm/providers') as Map<String, dynamic>;
    return LlmSettings(
      providers: [for (final j in _list(body, 'providers')) LlmProvider.fromJson(j)],
      activeId: body['active_id']?.toString(),
    );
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

  // -------------------------------------------------------- Prototypes
  @override
  Future<List<Prototype>> prototypes() async =>
      [for (final j in _list(await _api.get('/api/prototypes'), 'prototypes')) Prototype.fromJson(j)];

  @override
  Future<Prototype> setAccess(String prototypeId, Access access, {List<String>? people}) async => Prototype.fromJson(
      await _api.patch('/api/prototypes/$prototypeId', body: {'access': access.name, if (people != null) 'people': people}) as Map<String, dynamic>);
}
