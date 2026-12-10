import '../models/models.dart';
import 'llm_probe.dart';
import 'mock_seed.dart';
import 'studio_data_source.dart';

/// In-memory backend used until FastAPI is ready (and in tests).
/// Behaves like the server: it stores chats and gives revisions their ids.
class MockStudioDataSource implements StudioDataSource {
  MockStudioDataSource({this.delay = const Duration(milliseconds: 550), this.probe});

  final Duration delay;

  /// When given, "Test connection" checks the real server directly.
  final LlmProbe? probe;
  final List<LlmProvider> _llms = [...MockSeed.llmProviders()];
  String? _activeLlm = 'm1';
  final Map<String, String> _keys = {}; // stays here, never returned
  final List<ReferenceProject> _projects = [...MockSeed.projects()];
  final Map<String, DesignProfile> _profiles = {};
  final List<Chat> _chats = [...MockSeed.chats()];
  final List<Prototype> _prototypes = [...MockSeed.prototypes()];
  int _ids = 100;

  Future<void> _wait([double factor = 1]) => Future<void>.delayed(delay * factor);

  @override
  Future<(UserProfile, String)> signIn() async {
    await _wait(1.2);
    return (MockSeed.user, 'mock-token');
  }

  @override
  Future<void> signOut() async {}

  @override
  Future<List<ReferenceProject>> projects() async {
    await _wait(0.4);
    return List.unmodifiable(_projects);
  }

  @override
  Future<ReferenceProject> project(String id) async => _projects.firstWhere((p) => p.id == id);

  @override
  Stream<double> importProject(String path) async* {
    final name = path.split(RegExp(r'[\\/]')).where((s) => s.isNotEmpty).last;
    final p = ReferenceProject(id: 'p${_ids++}', name: name, path: path, flutterVersion: '3.38', stateManagement: 'Provider', widgetCount: 28, chatCount: 0);
    for (var i = 1; i <= 10; i++) {
      await _wait(0.25);
      yield i / 10;
    }
    _projects.add(p);
  }

  @override
  Future<DesignProfile> designProfile(String projectId) async {
    await _wait(0.5);
    return _profiles[projectId] ??= MockSeed.profile;
  }

  @override
  Future<void> setWidgetReuse(String projectId, String widget, bool reuse) async {
    final p = _profiles[projectId] ?? MockSeed.profile;
    _profiles[projectId] = p.copyWith(widgets: [for (final w in p.widgets) w.name == widget ? w.copyWith(reuse: reuse) : w]);
  }

  @override
  Future<List<Chat>> chats() async {
    await _wait(0.4);
    return List.unmodifiable(_chats);
  }

  @override
  Future<Chat> createChat({required String title, required String projectId, required InputKind input}) async {
    final c = Chat(id: 'c${_ids++}', title: title, projectId: projectId, input: input, updated: DateTime.now(), messages: const [], revisions: const []);
    _chats.insert(0, c);
    return c;
  }

  @override
  Future<void> updateChat(String id, {String? title, bool? archived}) async {
    final i = _chats.indexWhere((c) => c.id == id);
    if (i >= 0) _chats[i] = _chats[i].copyWith(title: title, archived: archived);
  }

  @override
  Future<void> deleteChat(String id) async => _chats.removeWhere((c) => c.id == id);

  @override
  Stream<GenerationEvent> generate({required String chatId, required String prompt, String? selectedComponent, SummaryLayout? currentLayout, String? providerId}) async* {
    final model = _llms.where((p) => p.id == (providerId ?? _activeLlm)).firstOrNull;
    for (final s in ['Read theme & widget profile', 'Sent to ${model?.name ?? 'the model'}', 'Wrote screen code']) {
      await _wait();
      yield GenerationEvent.step(s);
    }
    await _wait();
    final i = _chats.indexWhere((c) => c.id == chatId);
    final chat = _chats[i];
    // Cycle the sample layout so every request visibly changes the preview.
    final next = currentLayout == null ? SummaryLayout.gradientCard : SummaryLayout.values[(currentLayout.index + 1) % SummaryLayout.values.length];
    final rev = Revision(id: _nextRevisionId(chat), note: _short(prompt), time: DateTime.now(), layout: next, diff: '+12 −4 · 1 file');
    _chats[i] = chat.copyWith(revisions: [...chat.revisions, rev], updated: DateTime.now());
    yield GenerationEvent.done(
      revision: rev,
      reply: selectedComponent == null
          ? 'Done. I used your existing widgets and AppColors — no new colours were added.'
          : 'Updated $selectedComponent using your existing widgets and AppColors.',
      reused: currentLayout == null ? const ['AppScaffold', 'NJCard', 'AmountText', 'PrimaryButton'] : const [],
    );
  }

  @override
  Future<Revision> restoreRevision(String chatId, String revisionId) async {
    final i = _chats.indexWhere((c) => c.id == chatId);
    final chat = _chats[i];
    final from = chat.revisions.firstWhere((r) => r.id == revisionId);
    final rev = Revision(id: _nextRevisionId(chat), note: 'Restored REV ${from.id}', time: DateTime.now(), layout: from.layout, diff: 'copy of ${from.id}');
    _chats[i] = chat.copyWith(revisions: [...chat.revisions, rev]);
    return rev;
  }

  @override
  Future<ScreenshotAnalysis> analyseScreenshot({required String projectId, required List<int> bytes, required String fileName}) async {
    await _wait(2);
    return MockSeed.screenshot;
  }

  @override
  Future<SrsAnalysis> analyseSrs({required String projectId, required List<int> bytes, required String fileName}) async {
    await _wait(2);
    return MockSeed.srs;
  }

  @override
  Future<List<Prototype>> prototypes() async {
    await _wait(0.4);
    return List.unmodifiable(_prototypes);
  }

  @override
  Future<Prototype> setAccess(String prototypeId, Access access, {List<String>? people}) async {
    final i = _prototypes.indexWhere((p) => p.id == prototypeId);
    _prototypes[i] = _prototypes[i].copyWith(access: access, people: people);
    return _prototypes[i];
  }

  @override
  Future<LlmSettings> llmSettings() async {
    await _wait(0.3);
    return LlmSettings(providers: List.unmodifiable(_llms), activeId: _activeLlm);
  }

  @override
  Future<LlmProvider> saveLlmProvider(LlmProvider p) async {
    await _wait(0.3);
    final id = p.isNew ? 'm${_ids++}' : p.id;
    if (p.apiKey != null) {
      p.apiKey!.isEmpty ? _keys.remove(id) : _keys[id] = p.apiKey!;
    }
    final saved = p.copyWith(id: id, apiKey: null, hasApiKey: _keys.containsKey(id));
    final i = _llms.indexWhere((x) => x.id == id);
    i < 0 ? _llms.add(saved) : _llms[i] = saved;
    _activeLlm ??= id;
    return saved;
  }

  @override
  Future<void> deleteLlmProvider(String id) async {
    _llms.removeWhere((p) => p.id == id);
    _keys.remove(id);
    if (_activeLlm == id) _activeLlm = _llms.firstOrNull?.id;
  }

  @override
  Future<void> setActiveLlm(String id) async => _activeLlm = id;

  @override
  Future<LlmTestResult> testLlm(LlmProvider p) async {
    final key = p.apiKey ?? _keys[p.id];
    if (probe != null) return probe!.test(p, apiKey: key);
    await _wait();
    return LlmTestResult(ok: true, message: 'Mock: pretend connection OK.', latencyMs: 42, models: [p.model], modelFound: true, at: DateTime.now());
  }

  String _nextRevisionId(Chat c) {
    final used = c.revisions.where((r) => r.id.length == 1).map((r) => r.id.codeUnitAt(0));
    final last = used.isEmpty ? 64 : used.reduce((a, b) => a > b ? a : b);
    return String.fromCharCode(last + 1);
  }

  String _short(String s) {
    final w = s.trim().split(RegExp(r'\s+'));
    return w.length > 6 ? '${w.take(6).join(' ')}…' : s.trim();
  }
}
