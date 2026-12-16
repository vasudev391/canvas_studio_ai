import 'dart:convert';

import '../data/models/models.dart';

/// Reads a Flutter project's own Dart files (theme, colours, widgets) and
/// builds its design-system profile — no server needed, works on the web.
///
/// Finds: `static const name = Color(0xFF......)`, font families, font sizes,
/// EdgeInsets / BorderRadius values, and every StatelessWidget /
/// StatefulWidget class (with how often it is used across the files).
class ProjectScanner {
  static (DesignProfile, ReferenceProject) scan({required String id, required String name, required List<Attachment> files}) {
    final sources = <String, String>{
      for (final f in files)
        if (f.bytes != null && (f.extension == 'dart' || f.name == 'pubspec.yaml')) f.name: utf8.decode(f.bytes!, allowMalformed: true),
    };
    final all = sources.values.join('\n');

    // Colours.
    final colors = <String, int>{};
    final named = RegExp(r'(?:static\s+)?(?:const|final)\s+(?:Color\s+)?(\w+)\s*=\s*(?:const\s+)?Color\(\s*0x([0-9A-Fa-f]{8})\s*\)');
    for (final m in named.allMatches(all)) {
      colors.putIfAbsent(m.group(1)!, () => int.parse(m.group(2)!, radix: 16) & 0xFFFFFF);
    }
    final hardCoded = RegExp(r'Color\(\s*0x[0-9A-Fa-f]{8}\s*\)').allMatches(all).length - named.allMatches(all).length;

    // Widgets.
    final classRe = RegExp(r'class\s+(\w+)\s+extends\s+(StatelessWidget|StatefulWidget|ConsumerWidget|ConsumerStatefulWidget|HookWidget)');
    final widgets = <CommonWidget>[];
    for (final m in classRe.allMatches(all)) {
      final n = m.group(1)!;
      if (n.startsWith('_')) continue;
      final uses = RegExp('\\b$n\\(').allMatches(all).length;
      widgets.add(CommonWidget(n, _kindOf(n), uses));
    }
    widgets.sort((a, b) => b.uses.compareTo(a.uses));

    // Type, spacing, radius.
    final font = RegExp(r"fontFamily:\s*'([^']+)'").firstMatch(all)?.group(1) ?? '';
    final sizes = _counts(RegExp(r'fontSize:\s*(\d+(?:\.\d+)?)').allMatches(all).map((m) => double.parse(m.group(1)!).round()));
    final spacing = _counts(RegExp(r'EdgeInsets\.(?:all|symmetric|only)\(\s*(?:\w+:\s*)?(\d+(?:\.\d+)?)').allMatches(all).map((m) => double.parse(m.group(1)!).round()));
    final radii = _counts(RegExp(r'BorderRadius\.circular\(\s*(\d+(?:\.\d+)?)').allMatches(all).map((m) => double.parse(m.group(1)!).round()));
    final type = [
      for (final s in (sizes.toList()..sort((a, b) => b.compareTo(a))).take(5))
        TypeToken(s >= 22 ? 'heading' : s >= 16 ? 'title' : s >= 13 ? 'body' : 'caption', 'Sample text $s', s.toDouble(), (s * 1.4).roundToDouble(), 400),
    ];

    // Architecture hints.
    final pubspec = sources['pubspec.yaml'] ?? '';
    final state = all.contains('flutter_riverpod') || pubspec.contains('riverpod')
        ? 'Riverpod'
        : all.contains('flutter_bloc') || pubspec.contains('bloc')
            ? 'Bloc'
            : all.contains('package:provider') || pubspec.contains('provider:')
                ? 'Provider'
                : all.contains('GetX') || pubspec.contains('get:')
                    ? 'GetX'
                    : '—';
    final routing = all.contains('GoRouter') ? 'go_router' : all.contains('AutoRoute') ? 'auto_route' : all.contains('Navigator.push') ? 'Navigator' : '—';

    final profile = DesignProfile(
      colors: [for (final e in colors.entries) ColorToken(e.key, e.value)],
      type: type,
      spacing: (spacing.toList()..sort()).take(8).toList(),
      radii: (radii.toList()..sort()).take(4).toList(),
      fontFamily: font,
      folders: (sources.keys.toList()..sort()).join('\n'),
      conventions: {'State': state, 'Routing': routing, 'Files read': '${sources.length}'},
      hardCodedColours: hardCoded < 0 ? 0 : hardCoded,
      widgets: widgets,
      scannedFiles: sources.length,
    );
    final project = ReferenceProject(id: id, name: name, path: '${sources.length} files uploaded', flutterVersion: '—', stateManagement: state, widgetCount: widgets.length, chatCount: 0);
    return (profile, project);
  }

  static Set<int> _counts(Iterable<int> values) => values.where((v) => v > 0 && v <= 64).toSet();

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
