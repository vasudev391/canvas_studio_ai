import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../data/models/models.dart';

/// The reference projects list, plus import and re-scan with progress.
class ProjectsViewModel extends AsyncNotifier<List<ReferenceProject>> {
  @override
  Future<List<ReferenceProject>> build() => ref.read(projectRepositoryProvider).projects();

  Future<void> import(String path) async {
    final clean = path.trim();
    if (clean.isEmpty) return;
    final name = clean.split(RegExp(r'[\\/]')).where((s) => s.isNotEmpty).last;
    final temp = ReferenceProject(id: 'importing:$clean', name: name, path: clean, flutterVersion: '—', stateManagement: 'detecting…', widgetCount: 0, chatCount: 0, status: AnalysisStatus.analysing, progress: 0);
    state = AsyncData([...?state.value, temp]);
    try {
      await for (final p in ref.read(projectRepositoryProvider).importProject(clean)) {
        if (!ref.mounted) return;
        _replace(temp.id, (x) => x.copyWith(progress: p));
      }
      if (!ref.mounted) return;
      state = AsyncData(await ref.read(projectRepositoryProvider).projects());
    } catch (e, st) {
      if (ref.mounted) state = AsyncError(e, st);
    }
  }

  /// Shows a re-scan running. (Backend: POST /api/projects/{id}/rescan.)
  Future<void> rescan(String id) async {
    _replace(id, (p) => p.copyWith(status: AnalysisStatus.analysing, progress: 0));
    for (var i = 1; i <= 10; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (!ref.mounted) return;
      _replace(id, (p) => p.copyWith(progress: i / 10, status: i == 10 ? AnalysisStatus.analysed : null));
    }
  }

  void _replace(String id, ReferenceProject Function(ReferenceProject) f) {
    final list = state.value;
    if (list == null) return;
    state = AsyncData([for (final p in list) p.id == id ? f(p) : p]);
  }
}

final projectsViewModelProvider = AsyncNotifierProvider<ProjectsViewModel, List<ReferenceProject>>(ProjectsViewModel.new);

/// The project every new generation uses as its reference.
class ActiveProjectViewModel extends Notifier<String?> {
  @override
  String? build() => null; // null = first project
  void set(String id) => state = id;
}

final activeProjectIdProvider = NotifierProvider<ActiveProjectViewModel, String?>(ActiveProjectViewModel.new);

/// Resolved active project (null while the list loads).
final activeProjectProvider = Provider<ReferenceProject?>((ref) {
  final list = ref.watch(projectsViewModelProvider).value;
  if (list == null || list.isEmpty) return null;
  final id = ref.watch(activeProjectIdProvider);
  return list.firstWhere((p) => p.id == id, orElse: () => list.first);
});

/// Looks up a project's name by id (for chats, prototypes, breadcrumbs).
final projectNameProvider = Provider.family<String, String>((ref, id) {
  final list = ref.watch(projectsViewModelProvider).value ?? const [];
  for (final p in list) {
    if (p.id == id) return p.name;
  }
  return '…';
});
