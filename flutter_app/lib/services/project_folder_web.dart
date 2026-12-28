import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'project_folder.dart';
import 'project_scanner.dart';

/// Chrome and Edge can keep a folder and read it again, but only on localhost
/// or https. Everywhere else the browser's own folder chooser is used.
ProjectFolders openProjectFolders() => web.window.has('showDirectoryPicker') ? _KeptFolders() : _ChosenFolders();

/// package:web has no binding for these yet.
extension type _Picker(JSObject _) implements JSObject {
  external JSPromise<_Folder> showDirectoryPicker(JSObject options);
}

extension type _Folder(JSObject _) implements web.FileSystemDirectoryHandle {
  external _Entries values();
  external JSPromise<JSString> queryPermission(JSObject options);
  external JSPromise<JSString> requestPermission(JSObject options);
}

extension type _Entries(JSObject _) implements JSObject {
  external JSPromise<_Next> next();
}

extension type _Next(JSObject _) implements JSObject {
  external bool get done;
  external web.FileSystemHandle? get value;
}

final JSObject _readOnly = {'mode': 'read'}.jsify()! as JSObject;

/// Reads [paths] a few at a time: a project can have thousands of files.
Future<List<ProjectFile>> _read(Iterable<String> paths, Future<web.File> Function(String path) open) async {
  final wanted = ProjectScanner.wanted(paths);
  final out = <ProjectFile>[];
  for (var i = 0; i < wanted.length; i += 50) {
    out.addAll(await Future.wait([
      for (final p in wanted.skip(i).take(50)) open(p).then((f) async => (path: p, text: (await f.text().toDart).toDart)),
    ]));
  }
  return out;
}

class _KeptFolders implements ProjectFolders {
  @override
  bool get remembers => true;

  @override
  Future<PickedFolder?> pick() async {
    final _Folder folder;
    try {
      folder = await _Picker(web.window).showDirectoryPicker(_readOnly).toDart;
    } catch (e) {
      if ('$e'.contains('AbortError')) return null; // closed the window
      throw const FolderException(FolderException.cantOpen);
    }
    return _open(folder);
  }

  Future<PickedFolder> _open(_Folder folder) async {
    try {
      final files = <String, web.FileSystemFileHandle>{};
      Future<void> walk(_Folder d, String at, bool inLib) async {
        final entries = d.values();
        while (true) {
          final next = await entries.next().toDart;
          if (next.done) return;
          final e = next.value!, name = e.name;
          if (e.kind == 'file') {
            files['$at$name'] = e as web.FileSystemFileHandle;
          } else if (inLib || !ProjectScanner.skipFolder(name)) {
            await walk(_Folder(e), '$at$name/', inLib || name == 'lib');
          }
        }
      }

      await walk(folder, '', false);
      return PickedFolder(name: folder.name, files: await _read(files.keys, (p) => files[p]!.getFile().toDart), handle: folder);
    } catch (_) {
      throw const FolderException(FolderException.cantOpen);
    }
  }

  @override
  Future<PickedFolder?> again(String projectId) async {
    final kept = await _inStore('readonly', (s) => s.get(projectId.toJS));
    if (kept == null) return null;
    final folder = _Folder(kept as JSObject);
    var allowed = '';
    try {
      allowed = (await folder.queryPermission(_readOnly).toDart).toDart;
      if (allowed != 'granted') allowed = (await folder.requestPermission(_readOnly).toDart).toDart;
    } catch (_) {
      // Refused: said below.
    }
    if (allowed != 'granted') throw const FolderException(FolderException.cantOpen);
    return _open(folder);
  }

  @override
  Future<void> remember(String projectId, PickedFolder f) async {
    if (f.handle case final Object handle) await _inStore('readwrite', (s) => s.put(handle as JSObject, projectId.toJS));
  }

  @override
  Future<void> forget(String projectId) => _inStore('readwrite', (s) => s.delete(projectId.toJS));

  /// null when the browser keeps no site data (private window): then the
  /// folder is simply chosen again.
  static Future<JSAny?> _inStore(String mode, web.IDBRequest Function(web.IDBObjectStore) run) async {
    try {
      final opening = web.window.indexedDB.open('nj-studio', 1);
      opening.onupgradeneeded = ((web.Event _) => (opening.result as web.IDBDatabase).createObjectStore('folders')).toJS;
      final db = await _done(opening) as web.IDBDatabase;
      try {
        return await _done(run(db.transaction('folders'.toJS, mode).objectStore('folders')));
      } finally {
        db.close();
      }
    } catch (_) {
      return null;
    }
  }

  static Future<JSAny?> _done(web.IDBRequest r) {
    final c = Completer<JSAny?>();
    r.onsuccess = ((web.Event _) => c.complete(r.result)).toJS;
    r.onerror = ((web.Event _) => c.completeError(StateError('storage'))).toJS;
    return c.future;
  }
}

class _ChosenFolders implements ProjectFolders {
  @override
  bool get remembers => false;

  @override
  Future<PickedFolder?> pick() async {
    final input = web.HTMLInputElement()
      ..type = 'file'
      ..webkitdirectory = true;
    final chosen = Completer<bool>();
    void finish(bool ok) => chosen.isCompleted ? null : chosen.complete(ok);
    input
      ..onchange = ((web.Event _) => finish(true)).toJS
      ..addEventListener('cancel', ((web.Event _) => finish(false)).toJS);
    // Some browsers open the window only for an input that is on the page.
    input.style.display = 'none';
    web.document.body!.append(input);
    input.click();
    final ok = await chosen.future;
    input.remove();
    final list = input.files;
    if (!ok || list == null || list.length == 0) return null;
    var name = 'project';
    final files = <String, web.File>{};
    for (var i = 0; i < list.length; i++) {
      final f = list.item(i)!, cut = f.webkitRelativePath.indexOf('/');
      if (cut > 0) name = f.webkitRelativePath.substring(0, cut);
      files[f.webkitRelativePath.substring(cut + 1)] = f;
    }
    try {
      return PickedFolder(name: name, files: await _read(files.keys, (p) async => files[p]!));
    } catch (_) {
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
