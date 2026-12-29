import 'package:xml/xml.dart';

/// In an SRS, struck-through text is a requirement that was removed. The model
/// only gets words, not how they look, so it has to be left out here.
///
/// Takes the XML of a Word, PowerPoint or OpenDocument file, and the file's
/// [styles], and gives it back without struck text and tracked deletions.
String withoutStruckText(String xml, {String? styles}) {
  if (!_hint.hasMatch(xml) && !(styles != null && _hint.hasMatch(styles))) return xml;
  final XmlDocument doc;
  XmlElement? sheet;
  try {
    doc = XmlDocument.parse(xml);
    if (styles != null) sheet = XmlDocument.parse(styles).rootElement;
  } on XmlException {
    return xml; // damaged: better all of its words than none
  }
  for (final e in doc.descendantElements.where((e) => const {'del', 'moveFrom', 'tracked-changes'}.contains(e.name.local)).toList()) {
    e.remove();
  }
  if (xml.contains('text:') || xml.contains('table:')) {
    _OpenDocument([doc.rootElement, if (sheet != null) sheet]).clean(doc.rootElement, false);
  } else {
    _office(doc, sheet);
  }
  return doc.toXmlString();
}

final _hint = RegExp(r'strike|line-through|moveFrom|tracked-changes|<\w+:del\b');

/// Whether a run's own properties strike it; null when they don't say.
bool? struckRun(XmlElement? rPr) {
  if (attribute(rPr, 'strike') case final how?) return how != 'noStrike'; // PowerPoint, and shapes in Excel
  final marks = rPr?.childElements.where((e) => const {'strike', 'dstrike'}.contains(e.name.local)) ?? const <XmlElement>[];
  return marks.isEmpty ? null : marks.any((e) => !const {'0', 'false', 'off'}.contains(attribute(e, 'val')));
}

XmlElement? childOf(XmlElement? e, String name) => e?.childElements.where((x) => x.name.local == name).firstOrNull;
String? attribute(XmlElement? e, String name) => e?.attributes.where((x) => x.name.local == name).firstOrNull?.value;

void _office(XmlDocument doc, XmlElement? sheet) {
  final styles = {
    for (final s in sheet?.childElements ?? const <XmlElement>[])
      if (attribute(s, 'styleId') case final id?) id: (struckRun(childOf(s, 'rPr')), attribute(childOf(s, 'basedOn'), 'val')),
  };
  bool? style(XmlElement? named) => _inherited(styles, attribute(named, 'val'));
  for (final run in doc.descendantElements.where((e) => const {'r', 'fld'}.contains(e.name.local)).toList()) {
    final rPr = childOf(run, 'rPr');
    final paragraph = run.ancestorElements.where((e) => e.name.local == 'p').firstOrNull;
    if (struckRun(rPr) ?? style(childOf(rPr, 'rStyle')) ?? style(childOf(childOf(paragraph, 'pPr'), 'pStyle')) ?? false) {
      run.childElements.where((e) => e.name.local == 't').toList().forEach((t) => t.remove());
    }
  }
}

/// Follows a style to the styles it is based on until one says yes or no.
bool? _inherited(Map<String, (bool?, String?)> styles, String? name) {
  for (var i = 0; name != null && i < 20; i++) {
    final s = styles[name];
    if (s == null || s.$1 != null) return s?.$1;
    name = s.$2;
  }
  return null;
}

class _OpenDocument {
  _OpenDocument(List<XmlElement> roots) {
    for (final s in roots.expand((r) => r.descendantElements).where((e) => e.name.local == 'style')) {
      final family = attribute(s, 'family'), text = childOf(s, 'text-properties'), parent = attribute(s, 'parent-style-name');
      final how = attribute(text, 'text-line-through-style') ?? attribute(text, 'text-line-through-type');
      _styles['$family/${attribute(s, 'name')}'] = (how == null ? null : how != 'none', parent == null ? null : '$family/$parent');
    }
  }
  final _styles = <String, (bool?, String?)>{};

  bool? _style(String family, String? name) => name == null ? null : _inherited(_styles, '$family/$name');

  /// [struck]: what the elements around [e] say.
  void clean(XmlElement e, bool struck) {
    for (final node in e.children.toList()) {
      if (node is XmlText && struck) node.remove();
      if (node is! XmlElement) continue;
      if (node.name.local == 'table') {
        _table(node, struck);
        continue;
      }
      final family = switch (node.name.local) { 'span' => 'text', 'p' || 'h' => 'paragraph', _ => null };
      clean(node, (family == null ? null : _style(family, attribute(node, 'style-name'))) ?? struck);
    }
  }

  /// A cell without a style of its own has that of its row or column.
  void _table(XmlElement table, bool struck) {
    int times(XmlElement e) => int.tryParse(attribute(e, 'number-columns-repeated') ?? '') ?? 1;
    final columns = [
      for (final c in table.descendantElements.where((e) => e.name.local == 'table-column')) (times(c), attribute(c, 'default-cell-style-name')),
    ];
    String? column(int at) {
      for (final (n, style) in columns) {
        if (at < n) return style;
        at -= n;
      }
      return null;
    }

    if (childOf(table, 'shapes') case final drawn?) clean(drawn, struck);
    for (final row in table.descendantElements.where((e) => e.name.local == 'table-row').toList()) {
      var at = 0;
      for (final cell in row.childElements.toList()) {
        final style = attribute(cell, 'style-name') ?? attribute(row, 'default-cell-style-name') ?? column(at);
        clean(cell, _style('table-cell', style) ?? struck);
        at += times(cell);
      }
    }
  }
}
