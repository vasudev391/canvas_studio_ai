import 'dart:convert';

import '../data/models/models.dart';
import 'project_folder.dart';
import 'project_scanner.dart';

final _marker = RegExp(r'^(.*/)?(kit_index|02_tokens|03_widgets)\.json$');
final _part = RegExp(r'^((kit_index|02_tokens|03_widgets)\.json|07_rules\.md|(widgets|screens)/[^/]+\.html)$');
const _maxHtml = 40000; // of one example; longer ones don't fit into a request
const _maxTogether = 4 * 1024 * 1024;

/// The files of a design kit (docs/nj_design_kit_prompt.md) among [paths].
/// The kit can be the folder itself or anywhere inside it.
List<String> kitFiles(Iterable<String> paths) {
  final roots = [for (final p in paths) if (_marker.firstMatch(p) case final m?) m[1] ?? '']..sort((a, b) => a.length.compareTo(b.length));
  if (roots.isEmpty) return const [];
  final root = roots.first;
  return [for (final p in paths) if (p.startsWith(root) && _part.hasMatch(p.substring(root.length))) p];
}

typedef _Entry = Map<String, dynamic>;

/// The design in a kit, or null when there is none. A kit that isn't finished
/// works with what is there. Throws a [FolderException] naming a damaged file.
DesignProfile? readKit(List<ProjectFile> all) {
  final paths = kitFiles(all.map((f) => f.path)).toSet();
  if (paths.isEmpty) return null;
  final root = paths.map((p) => _marker.firstMatch(p)).nonNulls.first[1] ?? '';
  final files = {for (final f in all) if (paths.contains(f.path)) f.path.substring(root.length): f.text};

  final tokens = _byUse(_entries(files, '02_tokens.json').where((t) => _known(t) && '${t['value'] ?? ''}' != '' && '${t['value']}'.toUpperCase() != 'UNKNOWN'));
  final allWidgets = _entries(files, '03_widgets.json');
  final byId = {for (final w in allWidgets) _id(w): w};

  final items = <_Entry>[];
  final taken = <String>{};
  void add(_Entry about, String kind, String? path) {
    if (path != null) taken.add(path);
    if (!_known(about)) return;
    final known = byId[_id(about)] ?? const {};
    items.add({
      'id': _id(about),
      'kind': kind,
      'name': _text(about['name']) ?? _text(known['name']) ?? _id(about),
      'purpose': _text(about['purpose']) ?? _text(known['purpose']) ?? _text(known['when_to_use']) ?? '',
      'keywords': [for (final k in about['keywords'] is List ? about['keywords'] as List : const []) '$k'],
      'html': _clean(files[path] ?? ''),
    });
  }

  final index = _entries(files, 'kit_index.json');
  if (index.isNotEmpty) {
    for (final e in index) {
      final path = _text(e['html_file'])?.replaceAll(r'\', '/').replaceFirst(RegExp(r'^(\./|nj_design_kit/)'), '');
      add(e, const {'pattern', 'screen'}.contains(e['kind']) ? e['kind'] as String : 'widget', path);
    }
  } else {
    for (final w in allWidgets) {
      add(w, 'widget', files.keys.where((p) => p.startsWith('widgets/') && !p.startsWith('widgets/pattern_') && _belongs(p, w)).firstOrNull);
    }
    // Folder names go backwards, so widgets/ comes before screens/.
    for (final p in files.keys.where((p) => p.endsWith('.html') && !taken.contains(p)).toList()..sort((a, b) => a[0] != b[0] ? b.compareTo(a) : a.compareTo(b))) {
      final name = p.split('/').last.replaceAll('.html', '');
      add({'id': name, 'name': name.replaceFirst('pattern_', '').replaceAll('_', ' ')}, p.startsWith('screens/') ? 'screen' : name.startsWith('pattern_') ? 'pattern' : 'widget', p);
    }
  }
  var left = _maxTogether;
  for (final i in items) {
    if ((left -= (i['html'] as String).length) < 0) i['html'] = '';
  }

  bool isType(_Entry t, String pattern) => RegExp(pattern, caseSensitive: false).hasMatch('${t['type']} ${t['id']}');
  final colours = <ColorToken>[], sizes = <TypeToken>[], fonts = <String>[], spacing = <int>{}, radii = <int>{};
  for (final t in tokens) {
    final v = t['value'];
    final rgb = isType(t, 'colou?r') ? _rgb('$v') : null;
    if (rgb != null) {
      if (!colours.any((c) => c.rgb == rgb)) colours.add(ColorToken(_id(t), rgb));
    } else if (isType(t, 'radius|corner')) {
      radii.addAll(_numbers(v));
    } else if (isType(t, 'text|font|typo')) {
      final m = v is Map ? v : const {};
      final family = _text(m['family'] ?? m['font_family'] ?? m['fontFamily']) ?? (isType(t, 'famil') && v is String ? v : null);
      if (family != null) fonts.add(family.split(',').first.replaceAll(RegExp('[\'"]'), '').trim());
      final size = double.tryParse(RegExp(r'\d+(\.\d+)?').firstMatch('${v is Map ? m['size'] ?? m['font_size'] ?? m['fontSize'] : v}')?[0] ?? '');
      if (size != null && size >= 6 && size <= 100) {
        final weight = RegExp(r'(?<!\d)[1-9]00(?!\d)').firstMatch(v is Map ? '${m['weight'] ?? m['font_weight'] ?? m['fontWeight']}' : '$v')?[0];
        sizes.add(TypeToken(_id(t), _text(t['use']) ?? 'Sample text', size, (size * 1.4).roundToDouble(), int.parse(weight ?? '400')));
      }
    } else if (isType(t, 'spac|padding|margin|gap')) {
      spacing.addAll(_numbers(v));
    }
  }

  final rules = files['07_rules.md']?.trim() ?? '';
  return DesignProfile(
    colors: colours,
    type: sizes,
    spacing: spacing.toList()..sort(),
    radii: radii.toList()..sort(),
    fontFamily: fonts.firstOrNull ?? '',
    folders: '',
    conventions: const {},
    hardCodedColours: 0,
    widgets: [
      for (final i in items)
        if (i['kind'] != 'screen') CommonWidget(i['name'] as String, i['kind'] == 'pattern' ? 'Pattern' : 'Widget', _count(byId[i['id']] ?? const {})),
    ],
    scannedFiles: files.length,
    kit: {
      'items': items,
      'tokens': [for (final t in tokens) {'id': _id(t), 'type': '${t['type'] ?? ''}', 'value': _written(t['value']), 'use': _text(t['use']) ?? ''}],
      'rules': rules.length > 20000 ? rules.substring(0, 20000) : rules,
    },
  );
}

/// The entries of a JSON file: a list, or an object with the list in it.
List<_Entry> _entries(Map<String, String> files, String name) {
  final text = files[name]?.replaceFirst('\uFEFF', '').trim() ?? '';
  if (text.isEmpty) return const [];
  Object? j;
  try {
    j = jsonDecode(text);
  } on FormatException {
    throw FolderException('The design kit’s file $name is damaged: it isn’t valid JSON. Make that file again, then add the kit.');
  }
  if (j is Map) j = j.values.whereType<List<dynamic>>().firstOrNull ?? (j.isEmpty ? const <dynamic>[] : null);
  if (j is! List) throw FolderException('The design kit’s file $name has no list in it. Make that file again, then add the kit.');
  return [for (final e in j) if (e is Map && _id(e).isNotEmpty) Map<String, dynamic>.from(e)];
}

/// Ideas the team hasn't approved are not the design.
bool _known(Map<dynamic, dynamic> e) => const {'', 'FOUND', 'APPROVED'}.contains('${e['status'] ?? ''}'.trim().toUpperCase());
String _id(Map<dynamic, dynamic> e) => _text(e['id']) ?? _text(e['name']) ?? '';
String? _text(Object? v) => v == null || v is Map || v is List || '$v'.trim().isEmpty ? null : '$v'.trim();
int _count(Map<dynamic, dynamic> e) => int.tryParse('${e['use_count'] ?? 0}') ?? 0;

List<_Entry> _byUse(Iterable<_Entry> entries) {
  final all = entries.toList().indexed.toList()..sort((a, b) => _count(a.$2) != _count(b.$2) ? _count(b.$2).compareTo(_count(a.$2)) : a.$1.compareTo(b.$1));
  return [for (final (_, e) in all) e];
}

/// `widgets/{module}_{name}.html`, in whatever way the name is written.
bool _belongs(String path, _Entry w) {
  String plain(Object? s) => '${s ?? ''}'.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
  final file = plain(path.split('/').last.replaceAll('.html', ''));
  return {plain(w['id']), plain(w['name'])}.any((n) => n.isNotEmpty && (file == n || file == '${plain(w['module'])}$n'));
}

String _clean(String html) {
  final t = html.replaceAll(RegExp(r'data:[\w/+.-]+;base64,[A-Za-z0-9+/=]+'), '').trim();
  return t.length > _maxHtml ? '' : t;
}

int? _rgb(String v) {
  final argb = RegExp(r'0x[0-9a-fA-F]{2}([0-9a-fA-F]{6})').firstMatch(v)?[1] ?? RegExp(r'#([0-9a-fA-F]{6})').firstMatch(v)?[1];
  if (argb != null) return int.parse(argb, radix: 16);
  final short = RegExp(r'#([0-9a-fA-F]{3})(?![0-9a-fA-F])').firstMatch(v)?[1];
  if (short != null) return int.parse(short.split('').map((c) => '$c$c').join(), radix: 16);
  final m = RegExp(r'rgba?\(\s*(\d+)[,\s]+(\d+)[,\s]+(\d+)').firstMatch(v);
  return m == null ? null : (int.parse(m[1]!) & 255) << 16 | (int.parse(m[2]!) & 255) << 8 | int.parse(m[3]!) & 255;
}

Iterable<int> _numbers(Object? v) =>
    RegExp(r'\d+(\.\d+)?').allMatches(_written(v)).map((m) => double.parse(m[0]!).round()).where((n) => n > 0 && n <= 100);

String _written(Object? v) => v is Map ? v.entries.map((e) => '${e.key} ${_written(e.value)}').join(', ') : v is List ? v.map(_written).join(' ') : '$v';
