import 'dart:math' as math;

import '../data/models/models.dart';
import 'kit_reader.dart';

/// One text file of a project; [path] starts inside the chosen folder.
typedef ProjectFile = ({String path, String text});

/// What was read from a project folder.
class ProjectScan {
  const ProjectScan({required this.name, required this.stateManagement, required this.profile});
  final String name;
  final String stateManagement;
  final DesignProfile profile;

  ProjectScan fromGit(String url, String branch) => ProjectScan(name: name, stateManagement: stateManagement, profile: profile.copyWith(gitUrl: url, gitBranch: branch));
}

/// Reads a Flutter project's own Dart files (theme, colours, widgets) and
/// builds its design-system profile — no server needed, works on the web.
///
/// Finds: `static const name = Color(0xFF......)`, font families, font sizes,
/// EdgeInsets / BorderRadius values (numbers or the project's own constants),
/// and every widget class with how often it is used. A project can have many
/// modules: each folder with a pubspec.yaml is one.
class ProjectScanner {
  static const _maxChars = 1024 * 1024; // bigger files are data, not design

  /// Folders that never hold a module's own code. Only outside `lib`.
  static bool skipFolder(String name) =>
      name.startsWith('.') || const {'build', 'node_modules', 'Pods', 'android', 'ios', 'macos', 'windows', 'linux', 'test', 'integration_test', 'example'}.contains(name);

  /// The files worth reading: every pubspec.yaml, and the Dart code in each
  /// module's `lib`. Without any pubspec.yaml, every Dart file. And the files
  /// of the team's design kit, when there is one.
  static List<String> wanted(Iterable<String> paths) => [..._code(paths), ...kitFiles(paths)];

  static List<String> _code(Iterable<String> paths) {
    final kept = [for (final p in paths) if (!_skipped(p)) p];
    final modules = {for (final p in kept) if (_isPubspec(p)) _dir(p)};
    return [
      for (final p in kept)
        if (_isPubspec(p) || p.endsWith('.dart') && !_generated.hasMatch(p) && (modules.isEmpty || _inLib(p, _moduleOf(p, modules)))) p,
    ];
  }

  static final _generated = RegExp(r'\.(g|freezed|gr|mocks|config)\.dart$');
  static bool _isPubspec(String p) => p == 'pubspec.yaml' || p.endsWith('/pubspec.yaml');
  static String _dir(String p) => p.contains('/') ? p.substring(0, p.lastIndexOf('/')) : '';

  static bool _skipped(String path) {
    final folders = path.split('/')..removeLast();
    for (final f in folders) {
      if (f == 'lib') return false;
      if (skipFolder(f)) return true;
    }
    return false;
  }

  static bool _inLib(String path, String? module) => module != null && path.startsWith(module.isEmpty ? 'lib/' : '$module/lib/');

  /// The deepest folder with a pubspec.yaml around [path].
  static String? _moduleOf(String path, Set<String> modules) {
    var d = _dir(path);
    while (true) {
      if (modules.contains(d)) return d;
      if (d.isEmpty) return null;
      d = _dir(d);
    }
  }

  static final _color = RegExp(r'(?:const|final)\s+(?:Color\s+)?(\w+)\s*=\s*(?:const\s+)?Color\(\s*0x([0-9A-Fa-f]{8})\s*\)');
  static final _anyColor = RegExp(r'Color\(\s*0x[0-9A-Fa-f]{8}\s*\)');
  static final _widget = RegExp(r'class\s+([A-Z]\w*)(?:<[^{]*?>)?\s+extends\s+(?:Stateless|Stateful|Consumer|ConsumerStateful|Hook|HookConsumer)Widget\b|class\s+([A-Z]\w*)\s+extends\s+Get(?:View|Widget)\b');
  // One pass finds calls (`AppCard(`) and members (`.primary`) together.
  static final _use = RegExp(r'\b([A-Z]\w*)\(|\.([a-z]\w*)');
  static final _constant = RegExp(r'\bclass\s+(\w+)|\bconst\s+(?:(?:double|int|num)\s+)?(\w+)\s*=\s*(\d+(?:\.\d+)?)\s*;');
  static final _fontSize = RegExp(r'fontSize:\s*([\w.]+)');
  static final _insets = RegExp(r'EdgeInsets\.\w+\(([^()]*)\)');
  static final _radius = RegExp(r'BorderRadius\.circular\(\s*([\w.]+)');
  static final _font = RegExp(r"""fontFamily:\s*['"]([^'"]+)['"]""");

  static Future<ProjectScan> scan(String folderName, List<ProjectFile> all) async {
    final kit = readKit(all);
    final keep = _code(all.map((f) => f.path)).toSet();
    final files = [for (final f in all) if (keep.contains(f.path) && f.text.length <= _maxChars) f];
    final pubspecs = {for (final f in files) if (_isPubspec(f.path)) _dir(f.path): f.text};
    final names = {
      for (final e in pubspecs.entries)
        e.key: RegExp(r'^name:\s*(\w+)', multiLine: true).firstMatch(e.value)?.group(1) ?? (e.key.isEmpty ? folderName : e.key.split('/').last),
    };

    final moduleDirs = pubspecs.keys.toSet();
    final colors = <String, Map<int, Set<String>>>{}; // name → value → modules
    final widgets = <String>{};
    final uses = <String, int>{}, constants = <String, double>{};
    final sizes = <String, int>{}, spacing = <String, int>{}, radii = <String, int>{}, fonts = <String, int>{};
    final fileCount = <String, int>{};
    void count(Map<String, int> into, String key) => into[key] = (into[key] ?? 0) + 1;
    var hardCoded = 0;
    final source = StringBuffer(pubspecs.values.join('\n'));
    final seenInModule = <(String, String)>{};

    for (final (i, f) in files.indexed) {
      if (i % 200 == 199) await Future<void>.delayed(Duration.zero); // let the page draw
      if (_isPubspec(f.path)) continue;
      final dir = _moduleOf(f.path, moduleDirs);
      final module = dir == null ? '' : names[dir]!;
      if (dir != null) count(fileCount, module);
      final t = f.text;

      hardCoded += _anyColor.allMatches(t).length;
      for (final m in _color.allMatches(t)) {
        hardCoded--;
        if (!seenInModule.add((dir ?? '', m[1]!))) continue; // the first one in a module wins
        (colors.putIfAbsent(m[1]!, () => {})).putIfAbsent(int.parse(m[2]!, radix: 16) & 0xFFFFFF, () => {}).add(module);
      }
      for (final m in _widget.allMatches(t)) {
        widgets.add(m[1] ?? m[2]!);
      }
      for (final m in _use.allMatches(t)) {
        count(uses, m[1] ?? '.${m[2]}');
      }
      var inside = '';
      for (final m in _constant.allMatches(t)) {
        m[1] != null ? inside = m[1]! : constants.putIfAbsent('$inside.${m[2]}', () => double.parse(m[3]!));
      }
      for (final m in _fontSize.allMatches(t)) {
        count(sizes, m[1]!);
      }
      for (final m in _insets.allMatches(t)) {
        for (final arg in m[1]!.split(',')) {
          count(spacing, arg.split(':').last.trim());
        }
      }
      for (final m in _radius.allMatches(t)) {
        count(radii, m[1]!);
      }
      for (final m in _font.allMatches(t)) {
        count(fonts, m[1]!);
      }
      for (final hint in const ['flutter_riverpod', 'flutter_bloc', 'package:provider', 'package:get/', 'GoRouter', 'AutoRoute', 'Navigator.push']) {
        if (t.contains(hint)) source.write('\n$hint');
      }
    }

    /// The [most] used values: plain numbers, or constants of the project.
    List<int> common(Map<String, int> found, int most) {
      final n = <int, int>{};
      for (final e in found.entries) {
        final number = RegExp(r'^\d+(?:\.\d+)?').firstMatch(e.key)?[0];
        final parts = e.key.split('.');
        final v = (number != null ? double.parse(number) : constants[parts.take(2).join('.')])?.round();
        if (v != null && v > 0 && v <= 64) n[v] = (n[v] ?? 0) + e.value;
      }
      final byUse = n.keys.toList()..sort((a, b) => n[b] != n[a] ? n[b]!.compareTo(n[a]!) : a.compareTo(b));
      return byUse.take(most).toList()..sort();
    }

    final family = (fonts.keys.toList()..sort((a, b) => fonts[b]!.compareTo(fonts[a]!))).firstOrNull ??
        pubspecs.values.map((t) => RegExp(r'^\s+-\s*family:\s*(.+?)\s*$', multiLine: true).firstMatch(t)?[1]?.replaceAll(RegExp('[\'"]'), '')).nonNulls.firstOrNull ??
        '';

    // Most used first, so the ones that matter are kept when the AI gets only a part.
    int used(String color) => uses['.$color'] ?? 0;
    final colorNames = colors.keys.toList();
    final place = {for (final (i, n) in colorNames.indexed) n: i};
    colorNames.sort((a, b) => used(a) != used(b) ? used(b).compareTo(used(a)) : place[a]!.compareTo(place[b]!));
    final tokens = <ColorToken>[];
    for (final n in colorNames) {
      final values = colors[n]!;
      final labelled = [for (final e in values.entries) ColorToken(values.length == 1 ? n : '$n (${(e.value.toList()..sort()).join(', ')})', e.key)];
      tokens.addAll(labelled..sort((a, b) => a.name.compareTo(b.name)));
    }

    final found = [for (final n in widgets) CommonWidget(n, _kindOf(n), uses[n] ?? 0)]..sort((a, b) => b.uses != a.uses ? b.uses.compareTo(a.uses) : a.name.compareTo(b.name));

    final text = source.toString();
    bool dep(String name) => RegExp('^\\s+$name:', multiLine: true).hasMatch(text);
    final state = text.contains('riverpod') ? 'Riverpod' : text.contains('bloc') ? 'Bloc' : text.contains('package:provider') || dep('provider') ? 'Provider' : text.contains('package:get/') || dep('get') ? 'GetX' : '—';
    final routing = text.contains('GoRouter') ? 'go_router' : text.contains('AutoRoute') ? 'auto_route' : text.contains('Navigator.push') ? 'Navigator' : '—';

    final modules = names.values.toSet().toList()..sort();
    final scan = ProjectScan(
      name: names[''] ?? folderName,
      stateManagement: state,
      profile: DesignProfile(
        colors: tokens,
        type: [
          for (final s in common(sizes, 6).reversed)
            TypeToken(s >= 22 ? 'heading' : s >= 16 ? 'title' : s >= 13 ? 'body' : 'caption', 'Sample text $s', s.toDouble(), (s * 1.4).roundToDouble(), 400),
        ],
        spacing: common(spacing, 8),
        radii: common(radii, 4),
        fontFamily: family,
        folders: [for (final m in modules) '$m · ${fileCount[m] ?? 0} files'].join('\n'),
        conventions: {'State': state, 'Routing': routing, 'Files read': '${files.length}'},
        hardCodedColours: math.max(0, hardCoded),
        widgets: found,
        scannedFiles: files.length,
        modules: modules,
        missingModules: _missing(pubspecs),
      ),
    );
    return kit == null ? scan : ProjectScan(name: scan.name, stateManagement: scan.stateManagement, profile: scan.profile.withKit(kit));
  }

  /// Dependencies with a `path:` that leads outside the folder that was read.
  static List<String> _missing(Map<String, String> pubspecs) {
    final out = <String>{};
    for (final e in pubspecs.entries) {
      final parents = <(int, String)>[]; // indent and key of the lines around this one
      for (final line in e.value.split('\n')) {
        final m = RegExp(r'^(\s*)([\w.]+):\s*(.*)$').firstMatch(line);
        if (m == null) continue;
        final indent = m[1]!.length, value = m[3]!;
        while (parents.isNotEmpty && parents.last.$1 >= indent) {
          parents.removeLast();
        }
        final inDependencies = parents.isNotEmpty && const {'dependencies', 'dev_dependencies', 'dependency_overrides'}.contains(parents.first.$2);
        String? name, path;
        if (inDependencies && parents.length == 2 && m[2] == 'path') (name, path) = (parents.last.$2, value);
        if (inDependencies && parents.length == 1 && value.startsWith('{')) (name, path) = (m[2], RegExp(r'^\{\s*path:\s*([^,}]+)').firstMatch(value)?[1]);
        parents.add((indent, m[2]!));
        path = path?.replaceFirst(RegExp(r'\s+#.*$'), '').replaceAll(RegExp('[\'"]'), '').trim();
        if (name != null && path != null && path.isNotEmpty && !pubspecs.containsKey(_resolve(e.key, path))) out.add(name);
      }
    }
    return out.toList()..sort();
  }

  /// [path] seen from [from]; null when it leaves the chosen folder.
  static String? _resolve(String from, String path) {
    if (path.startsWith('/')) return null;
    final at = from.isEmpty ? <String>[] : from.split('/');
    for (final p in path.split('/')) {
      if (p.isEmpty || p == '.') continue;
      if (p != '..') {
        at.add(p);
      } else if (at.isEmpty) {
        return null;
      } else {
        at.removeLast();
      }
    }
    return at.join('/');
  }

  static String _kindOf(String n) {
    final l = n.toLowerCase();
    for (final (k, v) in const [
      ('button', 'Button'), ('field', 'Input'), ('input', 'Input'), ('dropdown', 'Input'), ('card', 'Card'), ('appbar', 'App bar'),
      ('scaffold', 'Layout'), ('sheet', 'Sheet'), ('dialog', 'Dialog'), ('tile', 'List item'), ('tab', 'Tabs'), ('nav', 'Navigation'),
      ('loader', 'Loading'), ('loading', 'Loading'), ('checkbox', 'Checkbox'), ('radio', 'Radio'), ('chip', 'Chip'), ('screen', 'Screen'), ('page', 'Screen'),
    ]) {
      if (l.contains(k)) return v;
    }
    return 'Widget';
  }
}
