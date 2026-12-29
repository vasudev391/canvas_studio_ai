import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Color, Offset, Rect, Size;

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import 'document_reader.dart' show hidePersonalData;
import 'struck_text.dart' show struckRun;

/// One cell with what is needed to read it and to draw it.
class SheetCell {
  const SheetCell(this.text, {this.fill, this.ink, this.bold = false, this.border = false});
  final String text;
  final Color? fill;
  final Color? ink;
  final bool bold;
  final bool border;
}

/// A picture, or a drawn shape (many people draw wireframes with these).
class SheetDrawing {
  const SheetDrawing(this.rect, {this.image, this.text = '', this.fill, this.round = false, this.line = false});
  final Rect rect;
  final Uint8List? image;
  final String text;
  final Color? fill;
  final bool round;
  final bool line; // a connector or arrow
}

/// One tab of a workbook.
class Sheet {
  Sheet(this.name, {this.hidden = false});
  final String name;
  final bool hidden;
  final cells = <(int row, int col), SheetCell>{};
  final merged = <(int row, int col), (int row, int col)>{}; // top left → bottom right
  final drawings = <SheetDrawing>[];
  final _widths = <int, double>{};
  final _heights = <int, double>{};

  double width(int col) => _widths[col] ?? 64;
  double height(int row) => _heights[row] ?? 20;
  Offset at(int row, int col) {
    var x = 0.0, y = 0.0;
    for (var c = 0; c < col; c++) {
      x += width(c);
    }
    for (var r = 0; r < row; r++) {
      y += height(r);
    }
    return Offset(x, y);
  }

  bool get isEmpty => drawings.isEmpty && cells.values.every((c) => c.text.isEmpty);

  /// Worth looking at as a picture: something is drawn on it, or its cells are
  /// coloured and merged, the other way to draw a screen in Excel.
  bool get looksDrawn => drawings.isNotEmpty || merged.isNotEmpty && cells.values.where((c) => c.fill != null).length > 3;

  /// The tab as text: one line per row, then the words written on shapes.
  String get text {
    final rows = <int, List<int>>{};
    for (final MapEntry(key: (r, c), value: cell) in cells.entries) {
      if (cell.text.isNotEmpty) rows.putIfAbsent(r, () => []).add(c);
    }
    final out = StringBuffer();
    for (final r in rows.keys.toList()..sort()) {
      out.writeln((rows[r]!..sort()).map((c) => cells[(r, c)]!.text).join(' | '));
    }
    final labels = [...drawings.where((d) => d.text.isNotEmpty)]
      ..sort((a, b) => (a.rect.top - b.rect.top).abs() > 12 ? a.rect.top.compareTo(b.rect.top) : a.rect.left.compareTo(b.rect.left));
    if (labels.isNotEmpty) out.writeln('Drawn shapes, top to bottom: ${labels.map((d) => '[${d.text}]').join(' ')}');
    return out.toString().trim();
  }
}

/// Reads .xlsx tab by tab: names, cell values, colours, pictures and shapes.
class ExcelReader {
  ExcelReader._(this._files);
  final Map<String, ArchiveFile> _files;

  static List<Sheet> read(Uint8List bytes) => ExcelReader._({for (final f in ZipDecoder().decodeBytes(bytes).files) if (f.isFile) f.name: f})._read();

  Uint8List? _bytes(String path) => _files[path]?.readBytes();
  XmlElement? _xml(String path) {
    final b = _bytes(path);
    return b == null ? null : XmlDocument.parse(utf8.decode(b, allowMalformed: true)).rootElement;
  }

  /// Relationship id → full path inside the file.
  Map<String, String> _links(String path) {
    final slash = path.lastIndexOf('/');
    final dir = path.substring(0, slash);
    return {
      for (final r in _all(_xml('$dir/_rels/${path.substring(slash + 1)}.rels'), 'Relationship'))
        if (_attr(r, 'TargetMode') != 'External') _attr(r, 'Id') ?? '': _resolve(dir, _attr(r, 'Target') ?? ''),
    };
  }

  static String _resolve(String dir, String target) {
    if (target.startsWith('/')) return target.substring(1);
    final out = dir.split('/');
    for (final p in target.split('/')) {
      p == '..' ? out.removeLast() : out.add(p);
    }
    return out.join('/');
  }

  /// The words of each text, and what is left of them in a struck-through cell.
  late final List<(String, String)> _strings = [
    for (final si in _all(_xml('xl/sharedStrings.xml'), 'si')) (_words(si), _words(si, struck: true)),
  ];

  late final List<Color> _theme = [
    for (final e in _first(_xml('xl/theme/theme1.xml'), 'clrScheme')?.childElements ?? const <XmlElement>[])
      _hex(_attr(e.childElements.first, 'lastClr') ?? _attr(e.childElements.first, 'val')) ?? const Color(0xFF888888),
  ];

  late final List<_Style> _styles = _readStyles();

  List<_Style> _readStyles() {
    final root = _xml('xl/styles.xml');
    if (root == null) return const [];
    List<XmlElement> kids(String name) => _child(root, name)?.childElements.toList() ?? const [];
    final formats = {for (final f in kids('numFmts')) _attr(f, 'numFmtId'): _attr(f, 'formatCode') ?? ''};
    final fonts = kids('fonts'), fills = kids('fills'), borders = kids('borders');
    XmlElement? pick(List<XmlElement> from, XmlElement xf, String id) => from.elementAtOrNull(int.tryParse(_attr(xf, id) ?? '') ?? 0);
    return [
      for (final xf in kids('cellXfs'))
        () {
          final id = _attr(xf, 'numFmtId') ?? '0';
          final n = int.tryParse(id) ?? 0;
          final code = (formats[id] ?? '').replaceAll(RegExp(r'"[^"]*"|\[[^\]]*\]|\\.'), '').toLowerCase();
          final font = pick(fonts, xf, 'fontId'), pattern = _first(pick(fills, xf, 'fillId'), 'patternFill');
          return _Style(
            date: n >= 14 && n <= 17 || n == 22 || code.contains('y') || code.contains('d') && code.contains('m'),
            percent: n == 9 || n == 10 || code.contains('%'),
            fill: pattern == null || const {null, 'none', 'gray125'}.contains(_attr(pattern, 'patternType')) ? null : _color(_child(pattern, 'fgColor')),
            ink: font == null ? null : _color(_child(font, 'color')),
            bold: font != null && _child(font, 'b') != null,
            struck: struckRun(font) ?? false,
            border: pick(borders, xf, 'borderId')?.childElements.any((e) => _attr(e, 'style') != null) ?? false,
          );
        }(),
    ];
  }

  Color? _color(XmlElement? e) {
    if (e == null) return null;
    var c = _hex(_attr(e, 'rgb'));
    final t = int.tryParse(_attr(e, 'theme') ?? '');
    // The file lists dark before light; cells count light first.
    if (t != null) c = _theme.elementAtOrNull(t < 4 ? const [1, 0, 3, 2][t] : t);
    final tint = double.tryParse(_attr(e, 'tint') ?? '') ?? 0;
    if (c == null || tint == 0) return c;
    return Color.lerp(c, tint > 0 ? const Color(0xFFFFFFFF) : const Color(0xFF000000), tint.abs());
  }

  static Color? _hex(String? s) {
    final v = s == null || s.length < 6 ? null : int.tryParse(s.substring(s.length - 6), radix: 16);
    return v == null ? null : Color(0xFF000000 | v);
  }

  List<Sheet> _read() {
    final links = _links('xl/workbook.xml');
    return [
      for (final s in _all(_xml('xl/workbook.xml'), 'sheet'))
        if (links[_attr(s, 'id')] case final path? when path.contains('worksheets/'))
          _sheet(path, Sheet(_attr(s, 'name') ?? 'Sheet', hidden: (_attr(s, 'state') ?? 'visible') != 'visible')),
    ];
  }

  Sheet _sheet(String path, Sheet out) {
    final root = _xml(path);
    if (root == null) return out;
    for (final c in _all(_child(root, 'cols'), 'col')) {
      final w = (double.tryParse(_attr(c, 'width') ?? '') ?? 8.43) * 7 + 5;
      final from = int.tryParse(_attr(c, 'min') ?? '') ?? 1, to = int.tryParse(_attr(c, 'max') ?? '') ?? from;
      for (var i = from; i <= math.min(to, 200); i++) {
        out._widths[i - 1] = _attr(c, 'hidden') == '1' ? 0 : w;
      }
    }
    var nextRow = 0;
    for (final row in _child(root, 'sheetData')?.childElements ?? const <XmlElement>[]) {
      final r = (int.tryParse(_attr(row, 'r') ?? '') ?? nextRow + 1) - 1;
      nextRow = r + 1;
      if (double.tryParse(_attr(row, 'ht') ?? '') case final ht?) out._heights[r] = ht * 4 / 3;
      var nextCol = 0;
      for (final c in row.childElements) {
        final ref = _ref(_attr(c, 'r') ?? '');
        final col = ref?.$2 ?? nextCol;
        nextCol = col + 1;
        final st = _styles.elementAtOrNull(int.tryParse(_attr(c, 's') ?? '') ?? 0) ?? const _Style();
        final text = hidePersonalData(_value(c, st)); // also for the picture of the tab
        if (text.isEmpty && st.fill == null && !st.border) continue;
        out.cells[(r, col)] = SheetCell(text, fill: st.fill, ink: st.ink, bold: st.bold, border: st.border);
      }
    }
    for (final m in _all(_child(root, 'mergeCells'), 'mergeCell')) {
      final ends = (_attr(m, 'ref') ?? '').split(':').map(_ref).toList();
      if (ends case [final a?, final b?]) out.merged[a] = b;
    }
    final drawing = _links(path)[_attr(_child(root, 'drawing'), 'id')];
    if (drawing != null) _drawings(drawing, out);
    return out;
  }

  /// Without struck-through text: in an SRS that was removed.
  String _value(XmlElement c, _Style st) {
    final v = _child(c, 'v')?.innerText ?? '';
    switch (_attr(c, 't')) {
      case 's':
        final words = _strings.elementAtOrNull(int.tryParse(v) ?? -1);
        return (st.struck ? words?.$2 : words?.$1) ?? '';
      case 'inlineStr':
        return _words(c, struck: st.struck);
    }
    if (st.struck) return '';
    switch (_attr(c, 't')) {
      case 'b':
        return v == '1' ? 'TRUE' : 'FALSE';
      case 'str' || 'e':
        return v.trim();
    }
    final n = double.tryParse(v);
    if (n == null) return v.trim();
    if (st.date && n > 0 && n < 2958466) {
      final d = DateTime.utc(1899, 12, 30).add(Duration(minutes: (n * 1440).round()));
      return d.toIso8601String().substring(0, 10);
    }
    String plain(double x) => x == x.roundToDouble() && x.abs() < 1e15 ? x.toStringAsFixed(0) : double.parse(x.toStringAsFixed(6)).toString();
    return st.percent ? '${plain(n * 100)}%' : plain(n);
  }

  void _drawings(String path, Sheet out) {
    const emu = 9525; // per pixel
    final links = _links(path);
    double n(XmlElement? e, String name) => double.tryParse(_child(e, name)?.innerText ?? '') ?? 0;
    double a(XmlElement? e, String name) => double.tryParse(_attr(e, name) ?? '') ?? 0;
    Offset corner(XmlElement? e) => out.at(n(e, 'row').toInt(), n(e, 'col').toInt()) + Offset(n(e, 'colOff') / emu, n(e, 'rowOff') / emu);

    void place(XmlElement e, Rect rect) {
      switch (e.name.local) {
        case 'grpSp':
          final x = _child(_child(e, 'grpSpPr'), 'xfrm');
          final off = _child(x, 'chOff'), ext = _child(x, 'chExt');
          final sx = a(ext, 'cx') == 0 ? 0.0 : rect.width / a(ext, 'cx'), sy = a(ext, 'cy') == 0 ? 0.0 : rect.height / a(ext, 'cy');
          for (final k in e.childElements) {
            final kx = _first(_child(k, k.name.local == 'grpSp' ? 'grpSpPr' : 'spPr'), 'xfrm');
            if (kx == null) continue;
            final o = _child(kx, 'off'), s = _child(kx, 'ext');
            place(k, Rect.fromLTWH(rect.left + (a(o, 'x') - a(off, 'x')) * sx, rect.top + (a(o, 'y') - a(off, 'y')) * sy, a(s, 'cx') * sx, a(s, 'cy') * sy));
          }
        case 'pic':
          final img = _bytes(links[_attr(_first(e, 'blip'), 'embed')] ?? '');
          if (img != null) out.drawings.add(SheetDrawing(rect, image: img));
        case 'sp' || 'cxnSp':
          final pr = _child(e, 'spPr');
          final shape = _attr(_child(pr, 'prstGeom'), 'prst') ?? '';
          out.drawings.add(SheetDrawing(
            rect,
            text: [for (final p in _all(_child(e, 'txBody'), 'p')) _words(p)].where((t) => t.isNotEmpty).join(' '),
            fill: _hex(_attr(_first(_child(pr, 'solidFill'), 'srgbClr'), 'val')),
            round: shape == 'ellipse',
            line: e.name.local == 'cxnSp' || shape == 'line',
          ));
      }
    }

    for (final anchor in _xml(path)?.childElements ?? const <XmlElement>[]) {
      final from = _child(anchor, 'from'), to = _child(anchor, 'to'), ext = _child(anchor, 'ext'), pos = _child(anchor, 'pos');
      final start = from != null ? corner(from) : Offset(a(pos, 'x') / emu, a(pos, 'y') / emu);
      final rect = to != null ? Rect.fromPoints(start, corner(to)) : start & Size(a(ext, 'cx') / emu, a(ext, 'cy') / emu);
      for (final e in anchor.descendantElements.where((e) => const {'pic', 'sp', 'cxnSp', 'grpSp'}.contains(e.name.local) && !e.ancestorElements.any((p) => p.name.local == 'grpSp'))) {
        place(e, rect);
      }
    }
  }

  // ------------------------------------------------------------ helpers
  static (int, int)? _ref(String s) {
    final m = RegExp(r'^\$?([A-Z]+)\$?(\d+)$').firstMatch(s);
    if (m == null) return null;
    return (int.parse(m[2]!) - 1, m[1]!.codeUnits.fold(0, (n, c) => n * 26 + c - 64) - 1);
  }

  static Iterable<XmlElement> _all(XmlElement? e, String name) => e?.descendantElements.where((x) => x.name.local == name) ?? const [];
  static XmlElement? _first(XmlElement? e, String name) => _all(e, name).firstOrNull;
  static XmlElement? _child(XmlElement? e, String name) => e?.childElements.where((x) => x.name.local == name).firstOrNull;
  static String? _attr(XmlElement? e, String name) => e?.attributes.where((x) => x.name.local == name).firstOrNull?.value;

  /// [struck]: the cell is. A part with its own look decides for itself.
  static String _words(XmlElement e, {bool struck = false}) => _all(e, 't')
      .where((t) {
        final run = t.parentElement, look = _child(run, 'rPr');
        return run?.name.local != 'rPh' && !(look == null ? struck : struckRun(look) ?? false);
      })
      .map((t) => t.innerText)
      .join()
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

class _Style {
  const _Style({this.date = false, this.percent = false, this.fill, this.ink, this.bold = false, this.border = false, this.struck = false});
  final bool date;
  final bool percent;
  final Color? fill;
  final Color? ink;
  final bool bold;
  final bool border;
  final bool struck;
}
