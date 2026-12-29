import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'project_folder.dart';
import 'project_scanner.dart';

/// Most a .zip with code may be. Only the files that say something about the
/// design are opened, so it may be bigger than a document.
const maxZipBytes = 100 * 1024 * 1024;
const _maxFile = 1024 * 1024; // bigger files are data, not design
const _maxTogether = 60 * 1024 * 1024;

bool isZip(String name) => name.toLowerCase().endsWith('.zip');

/// The Flutter project in a .zip, read here like a chosen folder.
/// Throws a [FolderException] that says what is wrong with it.
PickedFolder readProjectZip(String name, Uint8List bytes) {
  final title = isZip(name) ? name.substring(0, name.length - 4) : name;
  final entries = <String, ArchiveFile>{};
  try {
    for (final f in ZipDecoder().decodeBytes(bytes)) {
      final path = f.name.replaceAll(r'\', '/');
      if (f.isFile && f.size <= _maxFile && !path.startsWith('__MACOSX/')) entries[path] = f;
    }
  } catch (_) {
    throw FolderException('Couldn’t open $name. It may be damaged or protected with a password.');
  }
  // GitHub and most zip tools put everything in one folder.
  final tops = {for (final p in entries.keys) p.contains('/') ? p.substring(0, p.indexOf('/') + 1) : ''};
  final top = tops.length == 1 ? tops.single : '';
  final wanted = ProjectScanner.wanted([for (final p in entries.keys) p.substring(top.length)]);
  if (wanted.every((p) => p.endsWith('pubspec.yaml'))) {
    throw FolderException('No Flutter code or design kit found in $name. A .zip is used as a reference project, so take documents and pictures out of it and attach them on their own.');
  }
  var left = _maxTogether;
  final files = <ProjectFile>[];
  try {
    for (final p in wanted) {
      final f = entries['$top$p']!;
      if ((left -= f.size) < 0) throw FolderException('$name has too much code in it. Leave out the parts that don’t matter for the design.');
      files.add((path: p, text: utf8.decode(f.content, allowMalformed: true)));
    }
  } on FolderException {
    rethrow;
  } catch (_) {
    throw FolderException('Couldn’t open $name. It may be damaged or protected with a password.');
  }
  return PickedFolder(name: title, files: files);
}
