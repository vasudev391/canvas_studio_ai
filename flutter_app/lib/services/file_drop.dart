import 'package:flutter/foundation.dart';

import 'file_drop_stub.dart' if (dart.library.js_interop) 'file_drop_web.dart' as impl;

/// A file dragged or pasted from the computer into the app. Read only when needed.
class DroppedFile {
  const DroppedFile({required this.name, required this.size, required this.read});
  final String name;
  final int size;
  final Future<Uint8List> Function() read;
}

typedef DropHandler = void Function(List<DroppedFile> files, int folders);

/// Files dragged onto the window or pasted. They go to the page opened last that
/// takes files, wherever on the window they are dropped.
class FileDrops extends ChangeNotifier {
  final _pages = <DropHandler>[];
  bool _dragging = false;

  /// Whether a page takes files now.
  bool get wanted => _pages.isNotEmpty;

  /// Whether files are over the window and [page] would get them.
  bool draggingTo(DropHandler page) => _dragging && wanted && _pages.last == page;

  void add(DropHandler page) => _pages.add(page);
  void remove(DropHandler page) => _pages.remove(page);

  void drag(bool on) {
    if (on == _dragging) return;
    _dragging = on;
    notifyListeners();
  }

  /// [folders]: how many folders were among them; those can't be attached.
  void drop(List<DroppedFile> files, {int folders = 0}) {
    drag(false);
    if (wanted && (files.isNotEmpty || folders > 0)) _pages.last(files, folders);
  }

  /// Attaches what was copied. Returns false when it should be pasted as [text]:
  /// Excel and Word also put a picture of the copied text on the clipboard.
  bool paste(List<DroppedFile> files, {String text = '', int folders = 0}) {
    if (!wanted || (files.isEmpty && folders == 0)) return false;
    // The browser's name for a picture that isn't a file, such as a screenshot.
    if (files case [final f] when folders == 0 && f.name == 'image.png' && !text.trim().endsWith(f.name)) {
      if (text.trim().isNotEmpty) return false;
      final now = DateTime.now();
      final time = [now.hour, now.minute, now.second].map((n) => '$n'.padLeft(2, '0')).join('.');
      files = [DroppedFile(name: 'Pasted image $time.png', size: f.size, read: f.read)];
    }
    _pages.last(files, folders);
    return true;
  }
}

/// Passes the browser's drags and pastes on to [drops]. Returns how to stop. Does nothing
/// outside the browser.
void Function() listenForFiles(FileDrops drops) => impl.listenForFiles(drops);
