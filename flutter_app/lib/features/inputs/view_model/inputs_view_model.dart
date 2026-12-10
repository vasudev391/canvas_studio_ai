import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../data/models/models.dart';
import '../../projects/view_model/projects_view_model.dart';

/// Screenshot → UI. Null until a file has been analysed.
class ScreenshotViewModel extends AsyncNotifier<ScreenshotAnalysis?> {
  @override
  Future<ScreenshotAnalysis?> build() async => null;

  /// [bytes] come from a file picker or drag-and-drop. Until a picker
  /// package is approved, the view passes a sample.
  Future<void> analyse({required List<int> bytes, required String fileName}) async {
    final project = ref.read(activeProjectProvider);
    if (project == null) return;
    state = const AsyncLoading();
    state = await AsyncValue.guard(() => ref.read(inputRepositoryProvider).analyseScreenshot(projectId: project.id, bytes: bytes, fileName: fileName));
  }

  void reset() => state = const AsyncData(null);
}

final screenshotViewModelProvider = AsyncNotifierProvider<ScreenshotViewModel, ScreenshotAnalysis?>(ScreenshotViewModel.new);

/// SRS → UI. Null until a document has been analysed.
class SrsViewModel extends AsyncNotifier<SrsAnalysis?> {
  @override
  Future<SrsAnalysis?> build() async => null;

  Future<void> analyse({required List<int> bytes, required String fileName}) async {
    final project = ref.read(activeProjectProvider);
    if (project == null) return;
    state = const AsyncLoading();
    state = await AsyncValue.guard(() => ref.read(inputRepositoryProvider).analyseSrs(projectId: project.id, bytes: bytes, fileName: fileName));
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
    return 'Generate these screens from ${a.fileName}: ${picked.map((s) => '${s.code} ${s.name} (${s.summary})').join('; ')}';
  }
}

final srsViewModelProvider = AsyncNotifierProvider<SrsViewModel, SrsAnalysis?>(SrsViewModel.new);
