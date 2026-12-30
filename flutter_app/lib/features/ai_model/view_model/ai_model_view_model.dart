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
Future<LlmTestResult> _tested(Ref ref, LlmProvider p) async {
  try {
    return await ref.read(llmRepositoryProvider).test(p);
  } on ApiException catch (e) {
    return LlmTestResult(ok: false, message: e.message, at: DateTime.now());
  }
}

// ------------------------------------------------------------------ Editor

/// What is missing in a model's settings: field → message.
Map<String, String> llmProblems(LlmProvider p) => LlmEditorState(draft: p).errors;

class LlmEditorState {
  const LlmEditorState({required this.draft, this.testing = false, this.saving = false, this.test, this.showErrors = false});
  final LlmProvider draft;
  final bool testing;
  final bool saving;
  final LlmTestResult? test;
  final bool showErrors; // only after the user tries to save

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
    if (draft.modelNames.isEmpty) e['model'] = 'Enter the model name, or test the connection and pick one';
    if (draft.maxOutputTokens <= 0) e['maxOutputTokens'] = 'Must be more than 0';
    if (draft.contextWindow < draft.maxOutputTokens) e['contextWindow'] = 'Must be at least the max output tokens';
    return e;
  }

  LlmEditorState copyWith({LlmProvider? draft, bool? testing, bool? saving, Object? test = _keep, bool? showErrors}) => LlmEditorState(
        draft: draft ?? this.draft,
        testing: testing ?? this.testing,
        saving: saving ?? this.saving,
        test: test == _keep ? this.test : test as LlmTestResult?,
        showErrors: showErrors ?? this.showErrors,
      );
  static const _keep = Object();
}

/// Add or edit one provider. Arg: provider id, or 'new'.
class LlmEditorViewModel extends Notifier<LlmEditorState> {
  LlmEditorViewModel(this.id);
  final String id;

  @override
  LlmEditorState build() {
    final existing = ref.read(aiModelsViewModelProvider).value?.providers.where((p) => p.id == id).firstOrNull;
    return LlmEditorState(draft: existing ?? LlmProvider.blank(LlmKind.vllm), test: existing?.lastTest);
  }

  void edit(LlmProvider Function(LlmProvider) change) => state = state.copyWith(draft: change(state.draft));

  /// Takes over pasted settings (the same model when one is being edited) and tests them.
  Future<void> fill(LlmProvider p) {
    state = state.copyWith(draft: p, test: null);
    return test();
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

  /// Takes a model from the server's list, or leaves it out again.
  void pick(String m, List<String> served) => edit((p) {
        final now = p.modelNames;
        final next = now.contains(m) ? [for (final x in now) if (x != m) x] : [if (now.any(served.contains)) ...now, m];
        return p.copyWith(model: next.join(', '));
      });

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
    if (ref.mounted) state = state.copyWith(testing: false, test: r);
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
