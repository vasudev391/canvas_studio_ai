import 'dart:io';

import 'package:file_picker/file_picker.dart';

import 'project_folder.dart';
import 'project_scanner.dart';

ProjectFolders openProjectFolders() => _IoFolders();

/// Desktop: the folder is chosen each time.
class _IoFolders implements ProjectFolders {
  @override
  bool get remembers => false;

  @override
  Future<PickedFolder?> pick() async {
    // ignore: deprecated_member_use, a plain path is what dart:io needs here
    final root = await FilePicker.getDirectoryPath();
    if (root == null) return null;
    final dir = Directory(root);
    try {
      final paths = <String>[];
      Future<void> walk(Directory d, String at, bool inLib) async {
        await for (final e in d.list(followLinks: false)) {
          final name = e.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
          if (e is Directory) {
            if (inLib || !ProjectScanner.skipFolder(name)) await walk(e, '$at$name/', inLib || name == 'lib');
          } else if (e is File) {
            paths.add('$at$name');
          }
        }
      }

      await walk(dir, '', false);
      final files = <ProjectFile>[
        for (final p in ProjectScanner.wanted(paths)) (path: p, text: await File('${dir.path}/$p').readAsString()),
      ];
      return PickedFolder(name: dir.uri.pathSegments.lastWhere((s) => s.isNotEmpty, orElse: () => 'project'), files: files);
    } on FileSystemException {
      throw const FolderException(FolderException.cantOpen);
    }
  }

  @override
  Future<PickedFolder?> again(String projectId) async => null;
  @override
  Future<void> remember(String projectId, PickedFolder folder) async {}
  @override
  Future<void> forget(String projectId) async {}
}
