import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';

import '../data/models/models.dart';
import 'document_reader.dart';
import 'file_drop.dart';

enum PickKind { any, images, documents, zip, json }

/// Upload and download on every platform (file_picker): native dialogs on
/// desktop and mobile, the browser's file chooser and downloads on the web.
class FileService {
  int _ids = 0;

  /// Most a single upload may be (keeps the app and the model request fast).
  static const maxBytes = 25 * 1024 * 1024;

  static const documentExtensions = ['pdf', 'docx', 'xlsx', 'pptx', 'odt', 'ods', 'odp', 'txt', 'md', 'csv', 'json', 'xml', 'html', 'rtf'];

  /// Opens the file chooser. Returns [] when cancelled; nothing is read yet.
  Future<List<DroppedFile>> choose({PickKind kind = PickKind.any}) async {
    final files = await FilePicker.pickFiles(
      type: switch (kind) { PickKind.images => FileType.image, PickKind.documents || PickKind.zip || PickKind.json => FileType.custom, PickKind.any => FileType.any },
      allowedExtensions: switch (kind) { PickKind.documents => documentExtensions, PickKind.zip => const ['zip'], PickKind.json => const ['json'], _ => null },
    );
    return [for (final f in files) DroppedFile(name: f.name, size: f.lengthSync() ?? 0, read: f.readAsBytes)];
  }

  /// Opens the file chooser and reads each file. Returns [] when cancelled.
  Future<List<Attachment>> pick({PickKind kind = PickKind.any}) async => [for (final f in await choose(kind: kind)) await open(f, id: waiting(f).id)];

  /// Stands for a file until it is read.
  Attachment waiting(DroppedFile f) => _unread(f, id: 'f${DateTime.now().microsecondsSinceEpoch}-${_ids++}', loading: true);

  /// Reads a file. One over [maxBytes] gets a note instead of its content.
  Future<Attachment> open(DroppedFile f, {required String id}) async =>
      f.size > maxBytes ? _unread(f, id: id, note: 'Too large (over 25 MB), not sent.') : DocumentReader.read(id: id, name: f.name, bytes: await f.read());

  Attachment _unread(DroppedFile f, {required String id, String? note, bool loading = false}) =>
      Attachment(id: id, name: f.name, mime: DocumentReader.mimeFor(f.name.contains('.') ? f.name.split('.').last.toLowerCase() : ''), size: f.size, note: note, loading: loading);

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
