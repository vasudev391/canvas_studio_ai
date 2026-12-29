import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../data/models/models.dart';
import 'excel_reader.dart';
import 'pictures.dart';
import 'struck_text.dart';

/// Turns an uploaded file into an [Attachment], reading the text out of
/// documents so the model can use it. Works on every platform (pure Dart).
///
/// Supported text: txt, md, csv, json, xml, html, yaml, dart/js/ts/py…,
/// Word (.docx), Excel (.xlsx), PowerPoint (.pptx), OpenDocument, PDF
/// (text-based PDFs; scanned PDFs have no text to read).
class DocumentReader {
  /// Most text kept of a single file. How much of it the model gets depends on
  /// the model's context window.
  static const maxChars = 200000;

  /// About what a small model reads well in one go.
  static const partChars = 8000;

  static const _textExt = {
    'txt', 'md', 'markdown', 'csv', 'tsv', 'json', 'xml', 'html', 'htm', 'yaml', 'yml', 'log', 'ini', 'toml', 'sql',
    'dart', 'js', 'ts', 'jsx', 'tsx', 'py', 'java', 'kt', 'swift', 'css', 'scss', 'sh', 'rtf',
  };

  static Attachment read({required String id, required String name, required Uint8List bytes}) {
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
    final mime = mimeFor(ext);
    String? text;
    String? note;
    var parts = <FilePart>[];
    var pictures = <Uint8List>[];
    try {
      if (mime.startsWith('image/')) {
        // Images go to the model as pictures (vision), not text.
      } else if (_textExt.contains(ext)) {
        text = utf8.decode(bytes, allowMalformed: true);
        if (ext == 'md' || ext == 'markdown') text = text.replaceAll(RegExp(r'~~(?=\S)(.+?)~~'), '');
      } else if (ext == 'docx') {
        text = _zipXml(bytes, (n) => n == 'word/document.xml', paragraphTag: 'w:p', styles: 'word/styles.xml');
        pictures = _media(bytes, 'word/media/');
      } else if (ext == 'pptx') {
        text = _zipXml(bytes, (n) => n.startsWith('ppt/slides/slide') && n.endsWith('.xml'), paragraphTag: 'a:p', heading: 'Slide');
        pictures = _media(bytes, 'ppt/media/');
      } else if (ext == 'xlsx') {
        final sheets = ExcelReader.read(bytes).where((s) => !s.isEmpty).toList();
        text = sheets.map((s) => '=== Tab: ${s.name} ===\n${s.text}').join('\n\n');
        parts = [
          for (final (i, s) in sheets.indexed)
            for (final (j, t) in _split(hidePersonalData(s.text)).indexed)
              FilePart(
                'Tab ${i + 1} of ${sheets.length}: ${s.name}${s.hidden ? ' (hidden)' : ''}${j == 0 ? '' : ', continued'}',
                text: t,
                pictures: j > 0 ? const [] : [for (final d in s.drawings) if (d.image != null) d.image!],
                draw: j > 0 || !s.looksDrawn ? null : () => pictureOfSheet(s),
              ),
        ];
      } else if (ext == 'odt' || ext == 'ods' || ext == 'odp') {
        text = _zipXml(bytes, (n) => n == 'content.xml', paragraphTag: 'text:p', styles: 'styles.xml');
      } else if (ext == 'pdf') {
        text = _pdfText(bytes, pictures);
        if (text.trim().length < 20 && pictures.isEmpty) {
          note = 'Little or no text could be read from this PDF (it may be scanned). Paste the text or upload the Word file.';
        }
      } else {
        note = 'This file type is attached but not read. Supported: images, PDF, Word, Excel, PowerPoint, text and code files.';
      }
    } catch (_) {
      note = 'Could not read text from this file.';
      text = null;
    }
    final a = Attachment(id: id, name: name, mime: mime, size: bytes.length, bytes: bytes, note: note, parts: parts);
    return mime.startsWith('image/') ? a : _finish(a, text, pictures);
  }

  /// The same file with better text (the server reads PDFs better than we can).
  static Attachment withDocumentText(Attachment a, String text) => _finish(a, text, [for (final p in a.parts) ...p.pictures]);

  static Attachment _finish(Attachment a, String? text, List<Uint8List> pictures) {
    var note = a.note;
    if (text != null) {
      text = hidePersonalData(text);
      // A page stays as it is: the AI names the lines to change, and they must be found again.
      if (!_page(a.extension)) text = text.replaceAll(RegExp(r'[ \t]+'), ' ').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
      if (text.length > maxChars) {
        text = '${text.substring(0, maxChars)}\n…[cut: the file is longer than the model can take at once]';
        note ??= 'Only the first part of this file is sent to the model.';
      }
      if (text.isEmpty) text = null;
    }
    var parts = a.parts;
    if (parts.isEmpty || a.extension != 'xlsx') {
      final pages = _page(a.extension) ? [text ?? ''] : _split(text ?? ''); // nothing to explain in a page
      parts = [
        if (text != null)
          for (final (i, t) in pages.indexed) FilePart(pages.length == 1 ? 'Text' : 'Text, part ${i + 1} of ${pages.length}', text: t),
        if (pictures.isNotEmpty) FilePart('Pictures', pictures: pictures),
      ];
    }
    return Attachment(id: a.id, name: a.name, mime: a.mime, size: a.size, bytes: a.bytes, text: text, note: text != null && a.text == null && a.extension == 'pdf' ? null : note, parts: parts);
  }

  static bool _page(String extension) => extension == 'html' || extension == 'htm';

  /// Cuts between lines, so no row or sentence is lost.
  static List<String> _split(String text) {
    final out = <String>[];
    var b = StringBuffer();
    for (final line in text.split('\n')) {
      if (b.isNotEmpty && b.length + line.length > partChars) {
        out.add(b.toString());
        b = StringBuffer();
      }
      b.writeln(line.length > partChars ? line.substring(0, partChars) : line);
    }
    if (b.isNotEmpty || out.isEmpty) out.add(b.toString());
    return out;
  }

  static List<Uint8List> _media(Uint8List bytes, String folder) => [
        for (final f in ZipDecoder().decodeBytes(bytes).files.where((f) => f.isFile && f.name.startsWith(folder)).toList()..sort((a, b) => _natural(a.name, b.name))) f.readBytes()!,
      ];

  /// Text from XML parts inside a ZIP-based Office file.
  static String _zipXml(Uint8List bytes, bool Function(String) want, {required String paragraphTag, String? heading, String? styles}) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final files = archive.files.where((f) => f.isFile && want(f.name)).toList()..sort((a, b) => _natural(a.name, b.name));
    final look = archive.files.where((f) => f.isFile && f.name == styles).firstOrNull;
    final lookXml = look == null ? null : utf8.decode(look.content as List<int>, allowMalformed: true);
    final out = StringBuffer();
    for (final (i, f) in files.indexed) {
      if (heading != null) out.writeln('$heading ${i + 1}:');
      final xml = withoutStruckText(utf8.decode(f.content as List<int>, allowMalformed: true), styles: lookXml);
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
  static String _pdfText(Uint8List bytes, List<Uint8List> pictures) {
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
      if (dict.contains('/DCTDecode')) {
        if (chunk.length > 8000) pictures.add(chunk); // a JPEG: a scanned page or a figure
        pos = end + 9;
        continue;
      }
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
    int n(String s) => int.tryParse(RegExp(r'(\d+)\.\w+$').firstMatch(s)?.group(1) ?? '') ?? 0;
    final c = a.replaceAll(RegExp(r'\d+\.\w+$'), '').compareTo(b.replaceAll(RegExp(r'\d+\.\w+$'), ''));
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

/// No client personal data goes into a prompt: e-mail addresses, Indian mobile
/// numbers, PAN and Aadhaar numbers in a file are replaced. Names can't be told
/// apart from other words, so they stay. The server hides the same things again
/// (backend/app/services/privacy.py).
String hidePersonalData(String s) => s
    .replaceAll(RegExp(r'(?<![\w.+-])[\w.+-]{1,64}@[\w-]{1,63}\.[\w.]*\w'), '[e-mail]')
    .replaceAll(RegExp(r'\b[A-Z]{5}\d{4}[A-Z]\b'), '[PAN]')
    .replaceAll(RegExp(r'(?<![\d.])(?:\+?91[ -]?)?[6-9]\d{4}[ -]?\d{5}(?!\d|\.\d)'), '[mobile]')
    .replaceAll(RegExp(r'(?<![\d.])(?:\d{4}[ -]\d{4}[ -]\d{4}|[2-9]\d{11})(?!\d|\.\d)'), '[Aadhaar]');
