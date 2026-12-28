import 'package:flutter/material.dart';

/// A chat answer with the little formatting models use: **bold**, # headings
/// and bullets. Everything else is shown as written.
class ChatText extends StatelessWidget {
  const ChatText(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => SelectableText.rich(TextSpan(children: spans(text)), style: const TextStyle(height: 1.5));

  static List<TextSpan> spans(String text) {
    const bold = TextStyle(fontWeight: FontWeight.w600);
    final out = <TextSpan>[];
    for (final (i, raw) in text.split('\n').indexed) {
      if (i > 0) out.add(const TextSpan(text: '\n'));
      final heading = RegExp(r'^#{1,6}\s+').firstMatch(raw);
      if (heading != null) {
        out.add(TextSpan(text: raw.substring(heading.end).replaceAll('**', ''), style: bold));
        continue;
      }
      final line = raw.replaceFirstMapped(RegExp(r'^(\s*)[-*]\s+'), (m) => '${m[1]}•  ');
      final parts = line.split('**');
      for (final (j, s) in parts.indexed) {
        // An odd ** has no partner: show it.
        final open = j.isOdd && j == parts.length - 1;
        if (s.isNotEmpty || open) out.add(TextSpan(text: open ? '**$s' : s, style: j.isOdd && !open ? bold : null));
      }
    }
    return out;
  }
}
