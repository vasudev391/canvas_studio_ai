import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../data/models/models.dart';

/// Reference projects. Starts empty; the user imports their own.
class ProjectsViewModel extends AsyncNotifier<List<ReferenceProject>> {
  @override
  Future<List<ReferenceProject>> build() => ref.read(projectRepositoryProvider).projects();

  /// Reads the project's Dart files and saves its design-system profile.
  Future<ReferenceProject> import({required String name, required List<Attachment> files}) async {
    final p = await ref.read(projectRepositoryProvider).importProject(name: name.trim().isEmpty ? 'my_project' : name.trim(), files: files);
    if (ref.mounted) state = AsyncData([...?state.value, p]);
    return p;
  }

  Future<void> delete(String id) async {
    await ref.read(projectRepositoryProvider).delete(id);
    if (!ref.mounted) return;
    state = AsyncData([for (final p in state.value ?? const <ReferenceProject>[]) if (p.id != id) p]);
    if (ref.read(activeProjectIdProvider) == id) ref.read(activeProjectIdProvider.notifier).set(null);
  }
}

final projectsViewModelProvider = AsyncNotifierProvider<ProjectsViewModel, List<ReferenceProject>>(ProjectsViewModel.new);

/// The project new chats use as their reference (null = none). A chat has a
/// project or a shared style, never both: choosing one clears the other.
class ActiveProjectViewModel extends Notifier<String?> {
  @override
  String? build() => null;
  void set(String? id) {
    state = id;
    if (id != null) ref.read(activeStyleIdProvider.notifier).clear();
  }

  void clear() => state = null;
}

final activeProjectIdProvider = NotifierProvider<ActiveProjectViewModel, String?>(ActiveProjectViewModel.new);

/// The shared style new chats use instead of a project (null = none).
class ActiveStyleViewModel extends Notifier<String?> {
  @override
  String? build() => null;
  void set(String? id) {
    state = id;
    if (id != null) ref.read(activeProjectIdProvider.notifier).clear();
  }

  void clear() => state = null;
}

final activeStyleIdProvider = NotifierProvider<ActiveStyleViewModel, String?>(ActiveStyleViewModel.new);

final activeProjectProvider = Provider<ReferenceProject?>((ref) {
  final id = ref.watch(activeProjectIdProvider);
  if (id == null) return null;
  return (ref.watch(projectsViewModelProvider).value ?? const <ReferenceProject>[]).where((p) => p.id == id).firstOrNull;
});

/// A project's name by id ('No reference project' for null).
final projectNameProvider = Provider.family<String, String?>((ref, id) {
  if (id == null) return 'No reference project';
  for (final p in ref.watch(projectsViewModelProvider).value ?? const <ReferenceProject>[]) {
    if (p.id == id) return p.name;
  }
  return '…';
});
