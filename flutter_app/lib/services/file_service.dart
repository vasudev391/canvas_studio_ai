import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';

import '../core/monitoring/error_reporter.dart';
import '../data/models/models.dart';
import 'document_reader.dart';
import 'file_drop.dart';

enum PickKind { any, images, documents }

/// Upload and download on every platform (file_picker): native dialogs on
/// desktop and mobile, the browser's file chooser and downloads on the web.
class FileService {
  int _ids = 0;

  /// Most a single upload may be (keeps the app and the model request fast).
  static const maxBytes = 25 * 1024 * 1024;

  static const documentExtensions = ['pdf', 'docx', 'xlsx', 'pptx', 'odt', 'ods', 'odp', 'txt', 'md', 'csv', 'json', 'xml', 'html', 'rtf'];

  /// Opens the file chooser and reads each file. Returns [] when cancelled.
  /// Files over [maxBytes] come back with a note instead of their content.
  Future<List<Attachment>> pick({PickKind kind = PickKind.any}) async {
    final files = await FilePicker.pickFiles(
      type: switch (kind) { PickKind.images => FileType.image, PickKind.documents => FileType.custom, PickKind.any => FileType.any },
      allowedExtensions: kind == PickKind.documents ? documentExtensions : null,
    );
    return [for (final f in files) await _open(f.name, f.lengthSync(), f.readAsBytes)];
  }

  /// Reads files dropped on the window. One that can't be read doesn't stop the others.
  Future<({List<Attachment> files, List<String> unreadable})> readDropped(List<DroppedFile> dropped) async {
    final files = <Attachment>[];
    final unreadable = <String>[];
    for (final f in dropped) {
      try {
        files.add(await _open(f.name, f.size, f.read));
      } catch (e, st) {
        reportError(e, st);
        unreadable.add(f.name);
      }
    }
    return (files: files, unreadable: unreadable);
  }

  Future<Attachment> _open(String name, int? size, Future<Uint8List> Function() read) async {
    final id = 'f${DateTime.now().microsecondsSinceEpoch}-${_ids++}';
    if (size != null && size > maxBytes) {
      final extension = name.contains('.') ? name.split('.').last.toLowerCase() : '';
      return Attachment(id: id, name: name, mime: DocumentReader.mimeFor(extension), size: size, note: 'Too large (over 25 MB), not sent.');
    }
    return DocumentReader.read(id: id, name: name, bytes: await read());
  }

  /// Save dialog on desktop/mobile, a download on the web.
  /// Returns false if the user cancelled.
  Future<bool> save({required String fileName, required Uint8List bytes, String mime = 'application/octet-stream'}) async {
    final uri = await FilePicker.saveFile(fileName: fileName, bytes: bytes, mimeType: mime);
    return uri != null;
  }

  Future<bool> saveText({required String fileName, required String text, String mime = 'text/plain'}) =>
      save(fileName: fileName, bytes: Uint8List.fromList(utf8.encode(text)), mime: mime);

  /// ZIP with every revision's HTML of a chat (plus a short README).
  Future<bool> saveChatZip(Chat chat) {
    final archive = Archive();
    void add(String name, String text) {
      final b = utf8.encode(text);
      archive.addFile(ArchiveFile(name, b.length, b));
    }

    for (final r in chat.revisions) {
      add('${safeName(chat.title)}/rev_${r.id}.html', r.html);
    }
    add('${safeName(chat.title)}/README.txt',
        'NJ Canvas AI · ${chat.title}\n\n${[for (final r in chat.revisions) 'REV ${r.id} · ${r.time.toIso8601String()} · ${r.note}'].join('\n')}\n');
    final bytes = ZipEncoder().encode(archive);
    return save(fileName: '${safeName(chat.title)}.zip', bytes: Uint8List.fromList(bytes), mime: 'application/zip');
  }

  static String safeName(String s) {
    final n = s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');
    return n.isEmpty ? 'screen' : (n.length > 40 ? n.substring(0, 40) : n);
  }
}
