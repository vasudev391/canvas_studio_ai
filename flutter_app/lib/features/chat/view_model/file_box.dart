import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../core/monitoring/error_reporter.dart';
import '../../../core/network/api_client.dart';
import '../../../data/models/models.dart';
import '../../../services/file_drop.dart';
import '../../../services/file_service.dart';
import '../../../services/project_folder.dart';
import '../../../services/project_zip.dart';
import '../../projects/view_model/projects_view_model.dart';

/// The files waiting in a chat box. Each one shows at once and is read while it
/// waits there. A .zip with a Flutter project becomes the chat's reference.
mixin FileBox<S> on Notifier<S> {
  List<Attachment> get waiting;
  set waiting(List<Attachment> files);

  /// Follows [project] from the next message on; returns how to say so.
  Future<String> follow(ReferenceProject project);

  bool get readingFiles => waiting.any((a) => a.loading);

  /// Opens the file chooser. Returns what to tell the person.
  Future<List<String>> pickFiles({PickKind kind = PickKind.any}) async {
    final List<DroppedFile> files;
    try {
      files = await ref.read(fileServiceProvider).choose(kind: kind);
    } catch (e, st) {
      reportError(e, st);
      return ['Couldn’t open the file: $e'];
    }
    return ref.mounted ? attach(files) : const [];
  }

  /// Takes chosen, dropped or pasted files. Returns what to tell the person.
  Future<List<String>> attach(List<DroppedFile> files) async {
    final service = ref.read(fileServiceProvider);
    final shown = [for (final f in files) (f, service.waiting(f))];
    waiting = [...waiting, for (final (_, a) in shown) a];
    await Future<void>.delayed(Duration.zero); // let the page show them first
    final said = <String>[], unreadable = <String>[];
    await Future.wait([
      for (final (f, a) in shown)
        () async {
          Attachment? ready;
          try {
            if (!ref.mounted) return;
            if (isZip(f.name)) {
              final project = await ref.read(projectsViewModelProvider.notifier).addZip(f);
              if (project != null && ref.mounted) said.add(await follow(project));
            } else {
              ready = await service.open(f, id: a.id);
            }
          } on FolderException catch (e) {
            said.add(e.message);
          } on ApiException catch (e, st) {
            reportError(e, st);
            said.add('${f.name}: ${e.message}');
          } catch (e, st) {
            reportError(e, st);
            unreadable.add(f.name);
          }
          if (ref.mounted) waiting = [for (final x in waiting) if (x.id != a.id) x else if (ready != null) ready];
        }(),
    ]);
    return [if (unreadable.isNotEmpty) 'Couldn’t open ${unreadable.join(', ')}.', ...said];
  }

  void addAttachments(List<Attachment> files) => waiting = [...waiting, ...files];
  void removeAttachment(String id) => waiting = [for (final a in waiting) if (a.id != id) a];
}
