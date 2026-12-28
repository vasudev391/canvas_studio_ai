import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../data/models/models.dart';

/// The design-system profile of one project, editable by the user.
class AnalysisViewModel extends AsyncNotifier<DesignProfile> {
  AnalysisViewModel(this.projectId);
  final String projectId;

  @override
  Future<DesignProfile> build() => ref.read(projectRepositoryProvider).designProfile(projectId);

  Future<void> toggleReuse(CommonWidget w) async {
    final p = state.value;
    if (p == null) return;
    // Optimistic: update the screen first, then tell the server.
    state = AsyncData(p.copyWith(widgets: [for (final x in p.widgets) x.name == w.name ? x.copyWith(reuse: !w.reuse) : x]));
    await ref.read(projectRepositoryProvider).setWidgetReuse(projectId, w.name, !w.reuse);
  }
}

final analysisViewModelProvider = AsyncNotifierProvider.autoDispose.family<AnalysisViewModel, DesignProfile, String>(AnalysisViewModel.new);
