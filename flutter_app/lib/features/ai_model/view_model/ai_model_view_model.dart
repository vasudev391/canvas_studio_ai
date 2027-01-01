import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../core/network/api_client.dart' show ApiException;
import '../../../data/models/models.dart';

/// The list of configured AI model providers and which one is active.
class AiModelsViewModel extends AsyncNotifier<LlmSettings> {
  @override
  Future<LlmSettings> build() => ref.read(llmRepositoryProvider).settings();

  /// Empties the list when the person signs out (see forgetAccountData).
  void forget() => state = const AsyncData(LlmSettings(providers: []));

  Future<LlmProvider> save(LlmProvider p, {bool makeActive = false}) async {
    final repo = ref.read(llmRepositoryProvider);
    final saved = await repo.save(p);
    if (makeActive) await repo.setActive(saved.id);
    if (ref.mounted) state = AsyncData(await repo.settings());
    return saved;
  }

  /// Saves one after another; with [makeActive] the first is used from now on.
  /// Throws a [PartlySaved] when one can't be saved after others were.
  Future<List<LlmProvider>> saveAll(List<LlmProvider> all, {bool makeActive = false}) async {
    final saved = <LlmProvider>[];
    try {
      for (final p in all) {
        saved.add(await save(p));
      }
    } on ApiException catch (e) {
      if (saved.isEmpty) rethrow;
      throw PartlySaved(saved, 'Added ${saved.length} of ${all.length} models. ${e.message}');
    }
    if (makeActive && saved.isNotEmpty) {
      await ref.read(llmRepositoryProvider).setActive(saved.first.id);
      if (ref.mounted) state = AsyncData(await ref.read(llmRepositoryProvider).settings());
    }
    return saved;
  }

  Future<void> setActive(String id) async {
    final s = state.value;
    if (s != null) state = AsyncData(s.copyWith(activeId: id)); // instant feedback
    await ref.read(llmRepositoryProvider).setActive(id);
  }

  Future<void> delete(String id) async {
    await ref.read(llmRepositoryProvider).delete(id);
    if (ref.mounted) state = AsyncData(await ref.read(llmRepositoryProvider).settings());
  }

  /// Tests a saved provider from the list and remembers the result.
  Future<LlmTestResult> test(LlmProvider p) async {
    final r = await _tested(ref, p);
    final s = state.value;
    if (ref.mounted && s != null) {
      state = AsyncData(s.copyWith(providers: [for (final x in s.providers) x.id == p.id ? x.copyWith(lastTest: r) : x]));
    }
    return r;
  }
}

class PartlySaved extends ApiException {
  const PartlySaved(this.saved, super.message);
  final List<LlmProvider> saved;
}

final aiModelsViewModelProvider = AsyncNotifierProvider<AiModelsViewModel, LlmSettings>(AiModelsViewModel.new);

/// The provider every generation uses (null = none configured).
final activeLlmProvider = Provider<LlmProvider?>((ref) => ref.watch(aiModelsViewModelProvider).value?.active);

/// A refusal (an address outside the company network, say) is a result to show.
Future<LlmTestResult> _tested(Ref ref, LlmProvider p) => _orWhy(() => ref.read(llmRepositoryProvider).test(p));

Future<LlmTestResult> _orWhy(Future<LlmTestResult> Function() ask) async {
  try {
    return await ask();
  } on ApiException catch (e) {
    return LlmTestResult(ok: false, message: e.message, at: DateTime.now());
  }
}

// ------------------------------------------------------------------ Editor

/// What is missing in a model's settings: field → message.
Map<String, String> llmProblems(LlmProvider p) => LlmEditorState(draft: p).errors;

class LlmEditorState {
  const LlmEditorState({required this.draft, this.testing = false, this.saving = false, this.test, this.showErrors = false, this.models = const [], this.listing = false, this.noModels});
  final LlmProvider draft;
  final bool testing;
  final bool saving;
  final LlmTestResult? test;
  final bool showErrors; // only after the user tries to save
  final List<String> models; // what the key gives
  final bool listing; // they are on their way
  final String? noModels; // why there are none

  /// Enough is filled in to ask which models there are.
  bool get canList => draft.kind == LlmKind.geminiCloud && draft.googlePcSignIn ? draft.project.trim().length > 5 : (draft.apiKey?.trim() ?? (draft.hasApiKey ? 'a saved one' : '')).length > 5;

  /// Field → message, for inline errors.
  Map<String, String> get errors {
    final e = <String, String>{};
    if (draft.name.trim().isEmpty) e['name'] = 'Give it a name';
    final u = Uri.tryParse(draft.baseUrl.trim());
    if (u == null || !(u.scheme == 'http' || u.scheme == 'https') || u.host.isEmpty || draft.baseUrl.contains('[')) {
      e['baseUrl'] = 'Enter the full address, e.g. http://10.0.0.5:8000/v1';
    }
    final cloud = draft.kind == LlmKind.geminiCloud;
    if (cloud && draft.googlePcSignIn) {
      if (draft.project.trim().isEmpty) e['project'] = 'Enter the Google Cloud project ID';
    } else if (draft.kind.isOutside && (draft.apiKey?.trim() ?? (draft.hasApiKey ? 'saved' : '')).isEmpty) {
      e['apiKey'] = cloud ? 'Choose the service account file' : 'Enter the API key';
    }
    if (draft.modelNames.isEmpty) e['model'] = draft.kind.isOutside ? 'Choose a model' : 'Enter the model name, or test the connection and choose one';
    if (draft.maxOutputTokens <= 0) e['maxOutputTokens'] = 'Must be more than 0';
    if (draft.contextWindow < draft.maxOutputTokens) e['contextWindow'] = 'Must be at least the max output tokens';
    return e;
  }

  LlmEditorState copyWith({LlmProvider? draft, bool? testing, bool? saving, Object? test = _keep, bool? showErrors, List<String>? models, bool? listing, Object? noModels = _keep}) => LlmEditorState(
        draft: draft ?? this.draft,
        testing: testing ?? this.testing,
        saving: saving ?? this.saving,
        test: test == _keep ? this.test : test as LlmTestResult?,
        showErrors: showErrors ?? this.showErrors,
        models: models ?? this.models,
        listing: listing ?? this.listing,
        noModels: noModels == _keep ? this.noModels : noModels as String?,
      );
  static const _keep = Object();
}

/// Add or edit one provider. Arg: provider id, or 'new'.
class LlmEditorViewModel extends Notifier<LlmEditorState> {
  LlmEditorViewModel(this.id);
  final String id;

  @override
  LlmEditorState build() {
    ref.onDispose(() => _soon?.cancel());
    final existing = ref.read(aiModelsViewModelProvider).value?.providers.where((p) => p.id == id).firstOrNull;
    final draft = existing ?? LlmProvider.blank(LlmKind.vllm);
    final s = LlmEditorState(draft: draft, test: existing?.lastTest, models: existing?.lastTest?.models ?? const []);
    if (draft.kind.isOutside && s.canList) _soon = Timer(Duration.zero, listModels);
    return s;
  }

  void edit(LlmProvider Function(LlmProvider) change) {
    final before = state.draft;
    state = state.copyWith(draft: change(before));
    if (_who(before) != _who(state.draft)) _listSoon();
  }

  // ---------------------------------------------- the models of the key
  Timer? _soon;
  int _asked = 0;

  /// Whose models they are.
  static Object _who(LlmProvider p) => (p.kind, p.apiKey?.trim(), p.googlePcSignIn, p.project, p.location);

  List<String> _before = const []; // the list before this one

  /// With another key the list starts again, once the typing stops.
  void _listSoon() {
    _soon?.cancel();
    _asked++;
    if (state.models.isNotEmpty) _before = state.models;
    state = state.copyWith(models: const [], listing: false, noModels: null);
    if (state.canList && !state.errors.containsKey('baseUrl')) _soon = Timer(const Duration(milliseconds: 700), listModels);
  }

  Future<void> listModels() async {
    final mine = ++_asked;
    state = state.copyWith(listing: true, noModels: null);
    final r = await _orWhy(() => ref.read(llmRepositoryProvider).models(state.draft));
    if (!ref.mounted || mine != _asked) return;
    _took(r.models);
    state = state.copyWith(listing: false, noModels: r.models.isEmpty ? r.message : null);
  }

  /// Shows [models]. Nothing is chosen for the person: a key can list a model
  /// that its plan doesn't include. One chosen from the list of another key goes
  /// when this one doesn't have it; a typed name stays.
  void _took(List<String> models) {
    final d = state.draft;
    final lost = models.isEmpty ? const <String>{} : _before.toSet().difference(models.toSet());
    state = state.copyWith(models: models, draft: d.modelNames.any(lost.contains) ? d.copyWith(model: [for (final m in d.modelNames) if (!lost.contains(m)) m].join(', ')) : d);
  }

  /// Takes over pasted settings (the same model when one is being edited) and
  /// tests them; with a key alone, shows its models.
  Future<void> fill(LlmProvider p) {
    _soon?.cancel();
    state = state.copyWith(draft: p, test: null, models: const []);
    return p.modelNames.isEmpty ? listModels() : test();
  }

  /// Switching type fills that server's usual address (unless you typed one).
  /// To or from an outside service everything starts again: a company key and
  /// address must not go there, nor its key to one of ours.
  void setKind(LlmKind k) {
    final d = state.draft;
    if (k == d.kind) return;
    if (k.isOutside || d.kind.isOutside) {
      final fresh = LlmProvider.blank(k);
      final ownName = LlmKind.values.every((x) => LlmProvider.blank(x).name != d.name);
      state = state.copyWith(draft: fresh.copyWith(id: d.id, name: ownName ? d.name : null), test: null);
      _listSoon();
      return;
    }
    final typed = LlmKind.values.every((x) => x.defaultBaseUrl != d.baseUrl);
    state = state.copyWith(
      draft: d.copyWith(
        kind: k,
        contextWindow: d.contextWindow == LlmProvider.blank(d.kind).contextWindow ? LlmProvider.blank(k).contextWindow : null,
        baseUrl: typed ? d.baseUrl : k.defaultBaseUrl,
        name: LlmKind.values.any((x) => LlmProvider.blank(x).name == d.name) ? LlmProvider.blank(k).name : d.name,
      ),
      test: null,
    );
  }

  /// Puts [m] in place [i] of the chosen models, or after them.
  void choose(int i, String m) => edit((p) => p.copyWith(model: [...p.modelNames.take(i), m, ...p.modelNames.skip(i + 1)].join(', ')));

  void takeOut(String m) => edit((p) => p.copyWith(model: [for (final x in p.modelNames) if (x != m) x].join(', ')));

  /// Each model in the form with its own name; they share everything else.
  List<LlmProvider> _models(LlmProvider d) {
    final names = d.modelNames;
    if (names.length == 1) return [d.copyWith(model: names.single)];
    final usual = LlmKind.values.any((k) => LlmProvider.blank(k).name == d.name);
    String named(String m) => usual ? m : '${d.name.trim()} · $m';
    return [
      for (final (i, m) in names.indexed)
        if (i == 0 && !d.isNew)
          d.copyWith(model: m)
        else
          d.copyWith(id: '', name: named(m), model: m, copyKeyFrom: d.apiKey == null && !d.isNew ? d.id : null, lastTest: i == 0 ? d.lastTest : null),
    ];
  }

  Future<void> test() async {
    state = state.copyWith(testing: true, test: null);
    final r = await _tested(ref, state.draft.copyWith(model: state.draft.modelNames.firstOrNull ?? ''));
    if (!ref.mounted) return;
    state = state.copyWith(testing: false, test: r);
    if (r.models.isEmpty) return;
    _soon?.cancel();
    _asked++; // the test brought them along
    _took(r.models);
    state = state.copyWith(listing: false, noModels: null);
  }

  /// Returns true when saved.
  Future<bool> save({bool makeActive = false}) async {
    if (state.errors.isNotEmpty) {
      state = state.copyWith(showErrors: true);
      return false;
    }
    state = state.copyWith(saving: true);
    try {
      final saved = await ref.read(aiModelsViewModelProvider.notifier).saveAll(_models(state.draft.copyWith(lastTest: state.test)), makeActive: makeActive);
      if (ref.mounted) state = state.copyWith(saving: false, draft: saved.first);
      return true;
    } on PartlySaved catch (e) {
      // What is left stays in the form, as new models.
      final d = state.draft;
      final left = d.modelNames.skip(e.saved.length).join(', ');
      if (ref.mounted) state = state.copyWith(saving: false, draft: d.copyWith(id: '', model: left, copyKeyFrom: d.apiKey == null && !d.isNew ? d.id : null));
      rethrow;
    } catch (_) {
      if (ref.mounted) state = state.copyWith(saving: false);
      rethrow;
    }
  }
}

final llmEditorViewModelProvider = NotifierProvider.autoDispose.family<LlmEditorViewModel, LlmEditorState, String>(LlmEditorViewModel.new);

// ------------------------------------------------- Google Cloud sign-in

/// The sign-in of the computer that runs the server; looks again while
/// somebody is on Google's page.
class GoogleSignInViewModel extends AsyncNotifier<GoogleSignIn> {
  Timer? _again;

  @override
  Future<GoogleSignIn> build() {
    ref.onDispose(() => _again?.cancel());
    return _look();
  }

  Future<GoogleSignIn> _look() async {
    final s = await ref.read(llmRepositoryProvider).googleSignIn();
    if (ref.mounted && s.busy) _again = Timer(const Duration(seconds: 2), refresh);
    return s;
  }

  Future<void> refresh() async {
    _again?.cancel();
    final s = await AsyncValue.guard(_look);
    if (ref.mounted) state = s;
  }

  Future<void> signIn() async {
    await ref.read(llmRepositoryProvider).startGoogleSignIn();
    if (ref.mounted) await refresh();
  }
}

final googleSignInProvider = AsyncNotifierProvider.autoDispose<GoogleSignInViewModel, GoogleSignIn>(GoogleSignInViewModel.new, retry: (_, __) => null);
