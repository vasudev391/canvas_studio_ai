import 'dart:typed_data';

import '../core/network/api_client.dart' show ApiException, LimitReached;
import '../data/models/models.dart';
import 'pictures.dart';

/// Asks the model about one part of a file and returns its notes.
typedef ReadPart = Future<String> Function(String title, String text, List<Uint8List> pictures);

/// Reads attached files the way a person would: one tab, some pages or a few
/// pictures at a time, noting what each says. A small model misses most of a
/// workbook when it gets everything at once.
class FileAnalyst {
  FileAnalyst({required this.vision, required this.read, required this.onStep});
  final bool vision;
  final ReadPart read;
  final void Function(String) onStep;

  /// Enough for a real SRS, and still minutes rather than an hour.
  static const maxParts = 16;
  static const _perRequest = 3; // pictures
  static const _maxDrawn = 3; // tabs that go along as a picture when building

  /// The files with the notes at the start of their text, and the notes to show.
  Future<({List<Attachment> files, List<Finding> findings})> analyse(List<Attachment> files) async {
    final manyImages = files.where((f) => f.kind == AttachmentKind.image).length > _perRequest;
    final jobs = <(Attachment, FilePart)>[
      for (final f in files)
        if (f.kind == AttachmentKind.image)
          ...[if (manyImages && f.bytes != null) (f, FilePart('Picture', pictures: [f.bytes!]))]
        else if (_needsReading(f))
          for (final p in f.parts) ...[
            (f, FilePart(p.title, text: p.text, pictures: p.pictures.take(_perRequest).toList(), draw: p.draw)),
            for (var i = _perRequest; i < p.pictures.length; i += _perRequest) (f, FilePart('${p.title}, more pictures', pictures: p.pictures.skip(i).take(_perRequest).toList())),
          ],
    ];
    if (jobs.isEmpty) return (files: files, findings: const <Finding>[]);

    final several = {for (final (f, _) in jobs) f.id}.length > 1;
    final notes = <String, List<Finding>>{};
    final drawn = <Attachment>[];
    var failed = 0;
    Object? error;
    for (final (i, (f, p)) in jobs.take(maxParts).indexed) {
      onStep('Reading ${i + 1} of ${jobs.length.clamp(1, maxParts)}: ${several ? '${f.name}, ' : ''}${p.title}');
      final pictures = <Uint8List>[];
      if (vision) {
        final sheet = await p.draw?.call();
        if (sheet != null) {
          pictures.add(sheet);
          if (drawn.length < _maxDrawn) drawn.add(Attachment(id: '${f.id}-p$i', name: '${f.name} – ${p.title}.png'.replaceAll(RegExp(r'[/\\:]'), ' '), mime: 'image/png', size: sheet.length, bytes: sheet));
        }
        for (final raw in p.pictures) {
          if (await pictureForModel(raw) case final png?) pictures.add(png);
        }
      }
      String text;
      if (pictures.isEmpty && p.text.trim().isEmpty) {
        text = vision ? 'This part has only pictures, and I couldn’t open them.' : 'This part has only pictures, and this AI model can’t look at images.';
      } else {
        try {
          text = (await read('${f.name}, ${p.title}', p.text, pictures.take(_perRequest + 1).toList())).trim();
          if (text.isEmpty) text = 'I found nothing to describe here.';
        } on LimitReached {
          rethrow;
        } catch (e) {
          failed++;
          error = e;
          text = 'I couldn’t read this part (${e is ApiException ? e.message : e}).';
        }
      }
      notes.putIfAbsent(f.id, () => []).add(Finding(several ? '${f.name} · ${p.title}' : p.title, text));
    }
    if (error != null && failed == jobs.take(maxParts).length) throw error;
    if (jobs.length > maxParts) {
      notes.putIfAbsent(jobs[maxParts].$1.id, () => []).add(Finding('Without notes', 'I took notes on the first $maxParts parts. The text of ${jobs.length - maxParts} more goes along without notes, and their pictures don’t: ${jobs.skip(maxParts).map((j) => j.$2.title).take(12).join(', ')}. If those matter most, send them in a message of their own.'));
    }
    return (
      files: [
        for (final f in files)
          if (notes[f.id] case final n?) f.withText('Notes on this file, part by part:\n${n.map((x) => '[${x.title}]\n${x.text}').join('\n\n')}${f.text == null ? '' : '\n\nThe file itself:\n${f.text}'}') else f,
        ...drawn,
      ],
      findings: [for (final f in files) ...?notes[f.id]],
    );
  }

  /// A short plain document goes to the model whole.
  static bool _needsReading(Attachment f) => f.parts.length > 1 || f.parts.any((p) => p.pictures.isNotEmpty || p.draw != null);
}
