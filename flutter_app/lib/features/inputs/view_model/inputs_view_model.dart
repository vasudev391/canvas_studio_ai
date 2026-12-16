import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../data/models/models.dart';
import '../../../services/file_service.dart';
import '../../ai_model/view_model/ai_model_view_model.dart';

/// Screenshot → UI: the picked image (null until one is chosen).
class ScreenshotViewModel extends Notifier<Attachment?> {
  @override
  Attachment? build() => null;

  Future<void> pick() async {
    final files = await ref.read(fileServiceProvider).pick(kind: PickKind.images);
    if (files.isNotEmpty && ref.mounted) state = files.first;
  }

  void reset() => state = null;
}

final screenshotViewModelProvider = NotifierProvider<ScreenshotViewModel, Attachment?>(ScreenshotViewModel.new);

/// SRS → UI: the model reads the document and lists its screens.
class SrsViewModel extends AsyncNotifier<SrsAnalysis?> {
  @override
  Future<SrsAnalysis?> build() async => null;

  Future<void> pickAndAnalyse() async {
    final files = await ref.read(fileServiceProvider).pick(kind: PickKind.documents);
    if (files.isEmpty || !ref.mounted) return;
    final llm = (await ref.read(aiModelsViewModelProvider.future)).active;
    if (llm == null) {
      state = AsyncError('No AI model is set up. Add one in Settings → AI model.', StackTrace.current);
      return;
    }
    state = const AsyncLoading();
    state = await AsyncValue.guard(() => ref.read(chatRepositoryProvider).analyseSrs(document: files.first, provider: llm));
  }

  void toggle(String code) {
    final a = state.value;
    if (a == null) return;
    state = AsyncData(a.copyWith(screens: [for (final s in a.screens) s.code == code ? s.toggled() : s]));
  }

  void reset() => state = const AsyncData(null);

  /// Prompt sent to the generator for the selected screens.
  String promptFor({required bool all}) {
    final a = state.value!;
    final picked = all ? a.screens : a.screens.where((s) => s.selected);
    return 'Build these screens from ${a.document.name} as one prototype with working navigation between them: '
        '${picked.map((s) => '${s.code} ${s.name} (${s.summary})').join('; ')}';
  }
}

final srsViewModelProvider = AsyncNotifierProvider<SrsViewModel, SrsAnalysis?>(SrsViewModel.new);
