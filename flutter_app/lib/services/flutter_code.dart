/// Flutter code of a screen: the model turns the HTML prototype into one Dart
/// file. The HTML stays the screen that is shown and changed; the Dart file is
/// made from it when asked, like a translation. The server has the same rules
/// in backend/app/services/flutter_code.py.
library;

abstract final class FlutterCodePrompt {
  static const system = '''
You are a senior Flutter developer at NJ Group. You turn the HTML prototype of an app screen into Flutter code that looks and works the same.

Rules for the code:
- Return ONE complete Dart file in a ```dart code block. Before it, at most one short sentence. Nothing after it.
- Start with import 'package:flutter/material.dart'; and use only the Flutter SDK (Material 3). No other packages, no network images, no asset files.
- One public widget for the screen, named after it (for example LoginScreen), that returns a Scaffold. Use a StatefulWidget when the screen has inputs, tabs, switches, counters or things that show and hide; else a StatelessWidget.
- Keep every text, the order of the parts, the colours (as Color(0xFFRRGGBB)), font sizes and weights, spacing, corner radius and shadows of the HTML. Use the Material icon closest to each SVG icon. A picture placeholder becomes a Container of the same size and colour.
- When the HTML holds several screens, make one widget for each and let the buttons or tabs that lead to one open it, as in the HTML.
- What the JavaScript does (tabs, show and hide, counters, checks of a form) becomes setState. A button that would go to a screen that isn't there gets onPressed: () {} with a short // TODO comment.
- When the HTML changes its layout for wider screens, do the same with LayoutBuilder.
- End the file with a main() that shows the screen in a MaterialApp, so the file runs on its own, for example: void main() => runApp(const MaterialApp(debugShowCheckedModeBanner: false, home: LoginScreen()));
- The code must compile with the newest stable Flutter: no deprecated APIs (use color.withValues(alpha: 0.5), not withOpacity), const where it can be, and never a placeholder such as ... or "rest of the code". Write all of it.
- Never write client names or personal data that are not in the HTML.''';

  static const ask = 'Write the Flutter code for this screen.';
  static const goOn = 'Your answer was cut off. Go on exactly where it stops, starting with the next line. Do not repeat anything, do not start again and do not explain.';
  static const noCode = 'The AI didn’t send Flutter code. Try again, or choose another model.';
  static const tooLong = 'The AI stopped before the Flutter code was finished. Try again, or raise Max output tokens in Settings → AI model.';

  static List<Map<String, dynamic>> messages({required String html, required String revisionId, required int room}) {
    final (:page, :cut) = pageForModel(html, room);
    final end = cut ? '\n(The end of the page was left out: it was too long.)' : '';
    return [
      {'role': 'system', 'content': system},
      {'role': 'user', 'content': 'The screen (REV $revisionId):\n```html\n$page\n```$end\n\n$ask'},
    ];
  }
}

final _fence = RegExp(r'```[ \t]*(?:dart|flutter)?[ \t]*\r?\n([\s\S]*?)```', caseSensitive: false);
final _open = RegExp(r'```[ \t]*(?:dart|flutter)?[ \t]*\r?\n', caseSensitive: false);
final _dart = RegExp(r'''^\s*(import\s+['"]package:flutter|void\s+main\s*\(|class\s+\w+\s+extends\s+(?:Stateless|Stateful)Widget)''', multiLine: true);

/// The HTML as small as it can be without losing its looks, and whether its
/// end had to be left out. SVG pictures go first: the code gets icons.
({String page, bool cut}) pageForModel(String html, int room) {
  var page = html.replaceAll(RegExp(r'<!--[\s\S]*?-->'), '').replaceAll(RegExp(r'[ \t]*\n\s*'), '\n').trim();
  if (page.length > room) page = page.replaceAll(RegExp(r'<svg\b[^>]*>[\s\S]*?</svg>', caseSensitive: false), '<svg/>');
  if (page.length > room) return (page: page.substring(0, room), cut: true);
  return (page: page, cut: false);
}

/// The Dart file in a model answer, or null when there is none.
String? extractDart(String answer) {
  for (final m in _fence.allMatches(answer)) {
    final code = m.group(1)!.trim();
    if (_dart.hasMatch(code)) return '$code\n';
  }
  final start = _dart.firstMatch(answer);
  if (!_open.hasMatch(answer) && start != null) return '${answer.substring(start.start).trim()}\n'; // sent without a code block
  return null;
}

/// A code block was started but never closed.
bool dartCutOff(String answer) => extractDart(answer) == null && '```'.allMatches(answer).length.isOdd;

/// Joins the next part of a cut-off answer: the cut line is left out, and lines
/// the model wrote again are not repeated.
String joinParts(String part, String more) {
  final end = part.lastIndexOf('\n') + 1;
  if (end > 0 && part.length - end < 2000) part = part.substring(0, end);
  more = more.replaceFirst(RegExp(r'^\s*```\w*[ \t]*\n'), '');
  final said = (part.endsWith('\n') ? part.substring(0, part.length - 1) : part).split('\n');
  final lines = more.split('\n');
  for (var n = [said.length, lines.length, 40].reduce((a, b) => a < b ? a : b); n > 0; n--) {
    final again = [for (final l in lines.take(n)) l.trim()];
    if (again.join().length >= 30 && [for (final l in said.sublist(said.length - n)) l.trim()].join('\n') == again.join('\n')) {
      return part + lines.skip(n).join('\n');
    }
  }
  return part + more;
}

/// For example login_screen_rev_b.dart: Dart wants lower case and underscores.
String dartFileName(String title, String revisionId) {
  var base = title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');
  if (base.isEmpty) base = 'screen';
  if (base.length > 60) base = base.substring(0, 60);
  return '${base}_rev_${revisionId.toLowerCase()}.dart';
}
