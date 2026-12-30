/// Whether a requirement is in the screens. Not made: its whole screen isn't.
enum SrsStatus { done, missing, unsure, notMade }

typedef SrsItem = ({SrsStatus status, String text, String screen, String file});

/// The requirement check that the server wrote as a chat message (srs_check.py).
class SrsReport {
  const SrsReport({required this.revision, required this.title, required this.items, required this.notes});
  final String revision; // the screens that were checked
  final String title; // e.g. "11 of 12 done"
  final List<SrsItem> items; // what needs work comes first
  final String notes;

  static const _marks = {'✓': SrsStatus.done, '✗': SrsStatus.missing, '?': SrsStatus.unsure, '○': SrsStatus.notMade};
  static final _head = RegExp(r'^Requirement check of REV (\S+): (\d+ of \d+ done)\.');
  static final _file = RegExp(r' \(([^()]*(?:\([^()]*\)[^()]*)*\.\w{1,5})\)$');

  /// Null when [text] is another message.
  static SrsReport? parse(String text) {
    final head = _head.firstMatch(text);
    if (head == null) return null;
    final items = <SrsItem>[], notes = <String>[];
    for (final line in text.split('\n').skip(1)) {
      final status = line.length > 2 && line[1] == ' ' ? _marks[line[0]] : null;
      if (status == null) {
        if (line.trim().isNotEmpty) notes.add(line.trim());
        continue;
      }
      var what = line.substring(2);
      final file = _file.firstMatch(what);
      if (file != null) what = what.substring(0, file.start);
      final at = what.lastIndexOf(' — ');
      items.add((status: status, text: at < 0 ? what : what.substring(0, at), screen: at < 0 ? '' : what.substring(at + 3), file: file?[1] ?? ''));
    }
    return SrsReport(revision: head[1]!, title: head[2]!, items: items, notes: notes.join('\n'));
  }

  List<SrsItem> get missing => [for (final i in items) if (i.status == SrsStatus.missing) i];

  /// Asks for [items] as a change of the screens.
  static String request(List<SrsItem> items) => items.length == 1
      ? 'Add this${items.single.screen.isEmpty ? '' : ' to the ${_screen(items.single)}'}: ${items.single.text}'
      : 'Add what is missing:\n${[for (final i in items) '- ${i.text}${i.screen.isEmpty ? '' : ' (${_screen(i)})'}'].join('\n')}';

  static String _screen(SrsItem i) => i.screen.toLowerCase().endsWith('screen') ? i.screen : '${i.screen} screen';
}
