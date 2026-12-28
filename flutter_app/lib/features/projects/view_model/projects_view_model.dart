import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../data/models/models.dart';
import '../../../services/project_folder.dart';
import '../../../services/project_scanner.dart';
import '../../analysis/view_model/analysis_view_model.dart';

/// Reference projects. Starts empty; the user imports their own.
class ProjectsViewModel extends AsyncNotifier<List<ReferenceProject>> {
  @override
  Future<List<ReferenceProject>> build() => ref.read(projectRepositoryProvider).projects();

  /// Empties the list when the person signs out (see forgetAccountData).
  void forget() => state = const AsyncData([]);

  ProjectFolders get _folders => ref.read(projectFoldersProvider);

  /// Asks for a project folder, reads it here and saves only its design.
  /// null = cancelled.
  Future<ReferenceProject?> connect() async {
    final folder = await _folders.pick();
    if (folder == null) return null;
    final scan = await _scan(folder);
    if (!ref.mounted) return null; // signed out meanwhile
    await future; // the list must be here first, or it would show this one twice
    if (!ref.mounted) return null;
    final p = await ref.read(projectRepositoryProvider).save(name: scan.name, scan: scan);
    await _folders.remember(p.id, folder);
    if (ref.mounted) state = AsyncData([...?state.value, p]);
    return p;
  }

  /// Reads the project's folder again; asks for it when it isn't kept.
  Future<ReferenceProject?> refresh(String id) async {
    PickedFolder? folder;
    try {
      folder = await _folders.again(id);
    } on FolderException {
      await _folders.forget(id); // so the next try asks for the folder
      rethrow;
    }
    final kept = folder != null;
    folder ??= await _folders.pick();
    if (folder == null) return null;
    final scan = await _scan(folder);
    if (!ref.mounted) return null;
    final project = (await future).where((p) => p.id == id).firstOrNull;
    // A folder chosen by hand can be the wrong one. A project saved without a
    // design has nothing to lose, so there any folder is fine.
    if (!kept && project != null && project.name != scan.name && !(await ref.read(projectRepositoryProvider).designProfile(id)).isEmpty) {
      throw FolderException('That folder is ${scan.name}, not ${project.name}. To use it too, add it as a new project.');
    }
    if (!ref.mounted) return null;
    final p = await ref.read(projectRepositoryProvider).save(id: id, name: scan.name, scan: scan);
    await _folders.remember(id, folder);
    if (ref.mounted) {
      state = AsyncData([for (final x in state.value ?? const <ReferenceProject>[]) x.id == id ? p : x]);
      ref.invalidate(analysisViewModelProvider(id));
    }
    return p;
  }

  Future<ProjectScan> _scan(PickedFolder folder) {
    if (!folder.files.any((f) => f.path.endsWith('.dart'))) throw FolderException('No Flutter code found in ${folder.name}.');
    return ProjectScanner.scan(folder.name, folder.files);
  }

  Future<void> delete(String id) async {
    await ref.read(projectRepositoryProvider).delete(id);
    await _folders.forget(id);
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
  return ref.watch(projectsViewModelProvider).hasValue ? 'Project removed' : '…';
});
