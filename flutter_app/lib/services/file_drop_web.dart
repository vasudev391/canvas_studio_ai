import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'file_drop.dart';

/// A prototype is a page of its own and gets the files dragged or pasted there.
/// This makes it hand them to the app. The script comes first, so a mistake in
/// the prototype can't stop it, and takes itself out of the page.
String withFilesToApp(String html) => withScript(html, _filesToApp);

String withScript(String html, String script) {
  final doctype = RegExp(r'^\s*<!doctype[^>]*>', caseSensitive: false).stringMatch(html) ?? '';
  return '$doctype$script${html.substring(doctype.length)}';
}

const _filesToApp = '''
<script>(() => {
  let over = false;
  const send = (kind, data) => {
    if (![...data.types].includes('Files')) return false;
    const files = [], m = {njCanvasAi: kind, files, folders: 0, text: data.getData('text/plain')};
    if (kind === 'drop' || kind === 'paste') for (const i of data.items) {
      if (i.kind !== 'file') continue;
      const f = i.getAsFile();
      if (i.webkitGetAsEntry()?.isDirectory) m.folders++; else if (f) files.push(f);
    }
    over = kind === 'over';
    parent.postMessage(m, '*');
    return true;
  };
  const on = (type, kind) => addEventListener(type, (e) => {
    if (send(kind, e.dataTransfer)) { e.preventDefault(); e.stopPropagation(); }
  }, true);
  on('dragenter', 'over');
  on('dragover', 'over');
  on('drop', 'drop');
  const out = () => {
    if (over) parent.postMessage({njCanvasAi: 'out', files: [], folders: 0, text: ''}, '*');
    over = false;
  };
  addEventListener('dragleave', (e) => e.relatedTarget || out(), true);
  // A cancelled drag may not say so. The mouse moves only when nothing is dragged.
  addEventListener('pointermove', (e) => (e.movementX || e.movementY) && out(), true);
  addEventListener('paste', (e) => send('paste', e.clipboardData), true);
  document.currentScript.remove();
})()</script>''';

/// What [_filesToApp] sends.
extension type _FromPreview(JSObject _) implements JSObject {
  external String? get njCanvasAi;
  external JSArray<web.File> get files;
  external int get folders;
  external String get text;
}

void Function() listenForFiles(FileDrops drops) {
  void over(web.DragEvent e) {
    final data = e.dataTransfer;
    if (data == null || !data.types.toDart.any((t) => t.toDart == 'Files')) return; // text dragged inside the app
    // Always: a dropped file would otherwise open in place of the app.
    e.preventDefault();
    data.dropEffect = drops.wanted ? 'copy' : 'none';
    drops.drag(true);
  }

  void leave(web.DragEvent e) {
    if (e.relatedTarget == null) drops.drag(false); // left the window
  }

  // A cancelled drag may not say so. The mouse moves only when nothing is dragged;
  // Chrome also reports moves of 0, when the page under the mouse changes.
  void moved(web.PointerEvent e) {
    if (e.movementX != 0 || e.movementY != 0) drops.drag(false);
  }

  void drop(web.DragEvent e) {
    final data = e.dataTransfer;
    if (data == null || !data.types.toDart.any((t) => t.toDart == 'Files')) return;
    e.preventDefault();
    final (files, folders) = _files(data);
    drops.drop(files, folders: folders);
  }

  void paste(web.ClipboardEvent e) {
    final data = e.clipboardData;
    if (data == null) return;
    final (files, folders) = _files(data);
    if (!drops.paste(files, text: data.getData('text/plain'), folders: folders)) return; // text: the browser pastes it
    e.preventDefault();
    e.stopPropagation(); // the text box must not paste the file's path too
  }

  void fromPreview(web.MessageEvent e) {
    final data = e.data;
    if (data == null || !data.isA<JSObject>()) return;
    final m = data as _FromPreview;
    if (m.njCanvasAi == null) return;
    final files = [for (final f in m.files.toDart) _file(f)];
    switch (m.njCanvasAi) {
      case 'over' || 'out':
        drops.drag(m.njCanvasAi == 'over');
      case 'drop':
        drops.drop(files, folders: m.folders);
      case 'paste':
        drops.paste(files, text: m.text, folders: m.folders);
    }
  }

  final listeners = {'dragenter': over.toJS, 'dragover': over.toJS, 'dragleave': leave.toJS, 'drop': drop.toJS, 'paste': paste.toJS, 'message': fromPreview.toJS, 'pointermove': moved.toJS};
  listeners.forEach((name, f) => web.window.addEventListener(name, f, true.toJS));
  return () => listeners.forEach((name, f) => web.window.removeEventListener(name, f, true.toJS));
}

/// The files in a drag or a paste, and how many folders were among them.
(List<DroppedFile>, int) _files(web.DataTransfer data) {
  final files = <DroppedFile>[];
  var folders = 0;
  for (var i = 0; i < data.items.length; i++) {
    final item = data.items[i];
    if (item.kind != 'file') continue;
    if (item.webkitGetAsEntry()?.isDirectory ?? false) {
      folders++;
    } else if (item.getAsFile() case final file?) {
      files.add(_file(file));
    }
  }
  return (files, folders);
}

DroppedFile _file(web.File file) => DroppedFile(name: file.name, size: file.size, read: () async => (await file.arrayBuffer().toDart).toDart.asUint8List());
