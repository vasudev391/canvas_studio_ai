import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import 'excel_reader.dart';

/// Longest side of a picture sent to the model: labels stay readable, and it
/// takes about as much room as a page of text.
const _maxSide = 1280.0;

/// A picture as PNG, made smaller if needed. Null when it can't be opened
/// (WMF, EMF) or is only an icon.
Future<Uint8List?> pictureForModel(Uint8List bytes) async {
  final ui.Image img;
  try {
    img = (await (await ui.instantiateImageCodec(bytes)).getNextFrame()).image;
  } catch (_) {
    return null;
  }
  try {
    if (math.max(img.width, img.height) < 80) return null;
    final scale = math.min(1.0, _maxSide / math.max(img.width, img.height));
    return await _paint(Size(img.width * scale, img.height * scale), (canvas) {
      canvas.drawImageRect(img, Offset.zero & Size(img.width * 1.0, img.height * 1.0), Offset.zero & Size(img.width * scale, img.height * scale), Paint()..filterQuality = FilterQuality.medium);
    });
  } finally {
    img.dispose();
  }
}

/// Draws a tab of a workbook the way Excel shows it: cells, colours, shapes
/// and pictures. Only its first [_maxArea] pixels, so it stays readable.
Future<Uint8List?> pictureOfSheet(Sheet s) async {
  Rect? area;
  void cover(Rect r) => area = area?.expandToInclude(r) ?? r;
  Rect cellRect(int r, int c) {
    final (r2, c2) = s.merged[(r, c)] ?? (r, c);
    return Rect.fromPoints(s.at(r, c), s.at(r2 + 1, c2 + 1));
  }

  final cells = [
    for (final MapEntry(key: (r, c), value: cell) in s.cells.entries)
      if (r < 200 && c < 60) (cellRect(r, c), cell),
  ];
  for (final (rect, _) in cells) {
    cover(rect);
  }
  for (final d in s.drawings) {
    cover(d.rect);
  }
  if (area == null) return null;
  final from = area!.topLeft - const Offset(8, 8);
  final size = Size(math.min(area!.width + 16, _maxArea.width), math.min(area!.height + 16, _maxArea.height));

  final images = <SheetDrawing, ui.Image>{};
  for (final d in s.drawings.where((d) => d.image != null)) {
    try {
      images[d] = (await (await ui.instantiateImageCodec(d.image!)).getNextFrame()).image;
    } catch (_) {
      // A format the browser can't open; the box below shows where it was.
    }
  }
  final scale = math.min(1.5, _maxSide / math.max(size.width, size.height));
  final line = Paint()
    ..style = PaintingStyle.stroke
    ..color = const Color(0xFF777777);

  void write(Canvas canvas, String text, Rect box, {Color? ink, bool bold = false, bool centre = false}) {
    if (text.isEmpty || box.width < 8) return;
    final p = TextPainter(
      text: TextSpan(text: text, style: TextStyle(fontSize: 12, color: ink ?? const Color(0xFF111111), fontWeight: bold ? FontWeight.w700 : null)),
      textDirection: TextDirection.ltr,
      textAlign: centre ? TextAlign.center : TextAlign.left,
      maxLines: math.max(1, box.height ~/ 15),
      ellipsis: '…',
    )..layout(minWidth: centre ? math.max(0, box.width - 6) : 0, maxWidth: math.max(1, box.width - 6));
    p.paint(canvas, Offset(box.left + 3, box.top + math.max(0, (box.height - p.height) / 2)));
    p.dispose();
  }

  final png = await _paint(size * scale, (canvas) {
    canvas
      ..scale(scale)
      ..translate(-from.dx, -from.dy);
    for (final (rect, cell) in cells) {
      if (cell.fill != null) canvas.drawRect(rect, Paint()..color = cell.fill!);
      if (cell.border) canvas.drawRect(rect, line);
    }
    for (final (rect, cell) in cells) {
      // Like Excel, let a long text run over the empty cells to its right.
      write(canvas, cell.text, cell.border || cell.fill != null ? rect : Rect.fromLTWH(rect.left, rect.top, math.max(rect.width, 320), rect.height), ink: cell.ink, bold: cell.bold);
    }
    for (final d in s.drawings) {
      final img = images[d];
      if (img != null) {
        canvas.drawImageRect(img, Offset.zero & Size(img.width * 1.0, img.height * 1.0), d.rect, Paint()..filterQuality = FilterQuality.medium);
      } else if (d.line) {
        canvas.drawLine(d.rect.topLeft, d.rect.bottomRight, line);
      } else {
        final fill = Paint()..color = d.fill ?? const Color(0xFFFFFFFF);
        for (final paint in [if (d.fill != null) fill, line]) {
          d.round ? canvas.drawOval(d.rect, paint) : canvas.drawRect(d.rect, paint);
        }
        final dark = d.fill != null && d.fill!.computeLuminance() < 0.35;
        write(canvas, d.text, d.rect, ink: dark ? const Color(0xFFFFFFFF) : null, centre: true);
      }
    }
  });
  for (final i in images.values) {
    i.dispose();
  }
  return png;
}

const _maxArea = Size(1700, 2000);

Future<Uint8List?> _paint(Size size, void Function(Canvas) draw) async {
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec, Offset.zero & size)..drawRect(Offset.zero & size, Paint()..color = const Color(0xFFFFFFFF));
  draw(canvas);
  final pic = rec.endRecording();
  final img = await pic.toImage(math.max(1, size.width.ceil()), math.max(1, size.height.ceil()));
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  pic.dispose();
  img.dispose();
  return data?.buffer.asUint8List();
}
