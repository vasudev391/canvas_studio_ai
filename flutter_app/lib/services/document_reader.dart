import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../data/models/models.dart';

/// Turns an uploaded file into an [Attachment], reading the text out of
/// documents so the model can use it. Works on every platform (pure Dart).
///
/// Supported text: txt, md, csv, json, xml, html, yaml, dart/js/ts/py…,
/// Word (.docx), Excel (.xlsx), PowerPoint (.pptx), OpenDocument, PDF
/// (text-based PDFs; scanned PDFs have no text to read).
class DocumentReader {
  /// Most text a single file may add to a request (about 15k tokens).
  static const maxChars = 60000;

  static const _textExt = {
    'txt', 'md', 'markdown', 'csv', 'tsv', 'json', 'xml', 'html', 'htm', 'yaml', 'yml', 'log', 'ini', 'toml', 'sql',
    'dart', 'js', 'ts', 'jsx', 'tsx', 'py', 'java', 'kt', 'swift', 'css', 'scss', 'sh', 'rtf',
  };

  static Attachment read({required String id, required String name, required Uint8List bytes}) {
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
    final mime = mimeFor(ext);
    String? text;
    String? note;
    try {
      if (mime.startsWith('image/')) {
        // Images go to the model as pictures (vision), not text.
      } else if (_textExt.contains(ext)) {
        text = utf8.decode(bytes, allowMalformed: true);
      } else if (ext == 'docx') {
        text = _zipXml(bytes, (n) => n == 'word/document.xml', paragraphTag: 'w:p');
      } else if (ext == 'pptx') {
        text = _zipXml(bytes, (n) => n.startsWith('ppt/slides/slide') && n.endsWith('.xml'), paragraphTag: 'a:p');
      } else if (ext == 'xlsx') {
        text = _zipXml(bytes, (n) => n == 'xl/sharedStrings.xml' || n.startsWith('xl/worksheets/sheet'), paragraphTag: 'row');
      } else if (ext == 'odt' || ext == 'ods' || ext == 'odp') {
        text = _zipXml(bytes, (n) => n == 'content.xml', paragraphTag: 'text:p');
      } else if (ext == 'pdf') {
        text = _pdfText(bytes);
        if (text.trim().length < 20) {
          note = 'Little or no text could be read from this PDF (it may be scanned). Paste the text or upload the Word file.';
        }
      } else {
        note = 'This file type is attached but not read. Supported: images, PDF, Word, Excel, PowerPoint, text and code files.';
      }
    } catch (_) {
      note = 'Could not read text from this file.';
      text = null;
    }
    if (text != null) {
      text = text.replaceAll(RegExp(r'[ \t]+'), ' ').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
      if (text.length > maxChars) {
        text = '${text.substring(0, maxChars)}\n…[cut: the file is longer than the model can take at once]';
        note ??= 'Only the first part of this file is sent to the model.';
      }
      if (text.isEmpty) text = null;
    }
    return Attachment(id: id, name: name, mime: mime, size: bytes.length, bytes: bytes, text: text, note: note);
  }

  /// Text from XML parts inside a ZIP-based Office file.
  static String _zipXml(Uint8List bytes, bool Function(String) want, {required String paragraphTag}) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final files = archive.files.where((f) => f.isFile && want(f.name)).toList()..sort((a, b) => _natural(a.name, b.name));
    final out = StringBuffer();
    for (final f in files) {
      final xml = utf8.decode(f.content as List<int>, allowMalformed: true);
      out.writeln(_xmlToText(xml, paragraphTag));
    }
    return out.toString();
  }

  static String _xmlToText(String xml, String paragraphTag) {
    return xml
        .replaceAll(RegExp('</$paragraphTag>'), '\n')
        .replaceAll(RegExp(r'<(w:tab|w:br|a:br)[^>]*/>'), ' ')
        .replaceAll(RegExp(r'</(c|text:span)>'), ' ')
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&amp;', '&');
  }

  /// Basic PDF text: inflates content streams and reads Tj / TJ strings.
  /// Good for PDFs exported from Word; not for scanned pages.
  static String _pdfText(Uint8List bytes) {
    final raw = latin1.decode(bytes, allowInvalid: true);
    final out = StringBuffer();
    final streamRe = RegExp(r'stream\r?\n');
    var pos = 0;
    while (true) {
      final m = streamRe.firstMatch(raw.substring(pos));
      if (m == null) break;
      final start = pos + m.end;
      final end = raw.indexOf('endstream', start);
      if (end < 0) break;
      final dict = raw.substring(pos + m.start > 400 ? pos + m.start - 400 : 0, pos + m.start);
      final chunk = Uint8List.fromList(bytes.sublist(start, end));
      String content;
      if (dict.contains('/FlateDecode')) {
        try {
          content = latin1.decode(const ZLibDecoder().decodeBytes(chunk), allowInvalid: true);
        } catch (_) {
          content = '';
        }
      } else {
        content = latin1.decode(chunk, allowInvalid: true);
      }
      if (content.contains('BT')) out.write(_pdfOperators(content));
      pos = end + 9;
    }
    return out.toString();
  }

  static String _pdfOperators(String s) {
    final out = StringBuffer();
    final re = RegExp(r'\((?:\\.|[^\\)])*\)\s*Tj|\[(?:[^\]]*)\]\s*TJ|T\*|ET|Td|TD');
    for (final m in re.allMatches(s)) {
      final t = m.group(0)!;
      if (t == 'ET' || t == 'T*') {
        out.write('\n');
      } else if (t == 'Td' || t == 'TD') {
        out.write(' ');
      } else {
        for (final str in RegExp(r'\((?:\\.|[^\\)])*\)').allMatches(t)) {
          out.write(_pdfString(str.group(0)!));
        }
      }
    }
    return out.toString();
  }

  static String _pdfString(String s) {
    final body = s.substring(1, s.length - 1);
    return body
        .replaceAllMapped(RegExp(r'\\([nrtbf()\\])'), (m) => switch (m.group(1)) { 'n' => '\n', 'r' => '', 't' => ' ', _ => m.group(1)! })
        .replaceAllMapped(RegExp(r'\\([0-7]{1,3})'), (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 8)));
  }

  static int _natural(String a, String b) {
    int n(String s) => int.tryParse(RegExp(r'(\d+)\.xml$').firstMatch(s)?.group(1) ?? '') ?? 0;
    final c = a.replaceAll(RegExp(r'\d+\.xml$'), '').compareTo(b.replaceAll(RegExp(r'\d+\.xml$'), ''));
    return c != 0 ? c : n(a).compareTo(n(b));
  }

  static String mimeFor(String ext) => switch (ext) {
        'png' => 'image/png',
        'jpg' || 'jpeg' => 'image/jpeg',
        'gif' => 'image/gif',
        'webp' => 'image/webp',
        'bmp' => 'image/bmp',
        'svg' => 'image/svg+xml',
        'pdf' => 'application/pdf',
        'docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        'xlsx' => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        'pptx' => 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
        'html' || 'htm' => 'text/html',
        'json' => 'application/json',
        'csv' => 'text/csv',
        'md' || 'markdown' => 'text/markdown',
        'zip' => 'application/zip',
        _ when _textExt.contains(ext) => 'text/plain',
        _ => 'application/octet-stream',
      };
}
