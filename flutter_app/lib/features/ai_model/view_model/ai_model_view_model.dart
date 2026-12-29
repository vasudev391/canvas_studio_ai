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

  Future<void> setActive(String id) async {
    final s = state.value;
    if (s != null) state = AsyncData(LlmSettings(providers: s.providers, activeId: id)); // instant feedback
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
      state = AsyncData(LlmSettings(activeId: s.activeId, providers: [for (final x in s.providers) x.id == p.id ? x.copyWith(lastTest: r) : x]));
    }
    return r;
  }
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
    if (draft.model.trim().isEmpty) e['model'] = 'Enter the model name, or test the connection and pick one';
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
  void setKind(LlmKind k) {
    final d = state.draft;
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

  Future<void> test() async {
    state = state.copyWith(testing: true, test: null);
    final r = await _tested(ref, state.draft);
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
      final saved = await ref.read(aiModelsViewModelProvider.notifier).save(state.draft.copyWith(lastTest: state.test), makeActive: makeActive);
      if (ref.mounted) state = state.copyWith(saving: false, draft: saved);
      return true;
    } catch (_) {
      if (ref.mounted) state = state.copyWith(saving: false);
      rethrow;
    }
  }
}

final llmEditorViewModelProvider = NotifierProvider.autoDispose.family<LlmEditorViewModel, LlmEditorState, String>(LlmEditorViewModel.new);
