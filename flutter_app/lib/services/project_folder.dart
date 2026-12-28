import 'project_folder_io.dart' if (dart.library.js_interop) 'project_folder_web.dart' as impl;
import 'project_scanner.dart';

/// A project folder on this person's own computer. It is read here; the code
/// itself never leaves this device.
class PickedFolder {
  const PickedFolder({required this.name, required this.files, this.handle});
  final String name;
  final List<ProjectFile> files;
  final Object? handle; // lets the browser open the same folder again
}

class FolderException implements Exception {
  const FolderException(this.message);
  static const cantOpen = 'Couldn’t open the folder. Choose it again.';
  final String message;
  @override
  String toString() => message;
}

abstract interface class ProjectFolders {
  /// Whether a folder can be read again without choosing it again.
  bool get remembers;

  /// Asks for a folder and reads it. null = cancelled.
  Future<PickedFolder?> pick();

  /// Reads the folder kept for this project. null = none is kept; throws a
  /// [FolderException] when it was moved or access was refused.
  Future<PickedFolder?> again(String projectId);
  Future<void> remember(String projectId, PickedFolder folder);
  Future<void> forget(String projectId);
}

ProjectFolders openProjectFolders() => impl.openProjectFolders();
