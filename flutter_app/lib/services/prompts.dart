import 'dart:convert';

import '../data/models/models.dart';

/// Prompts for the model. Kept in one file so the team can tune them.
class Prompts {
  static String system({required DesignProfile? profile, required String? projectName, required bool mobileFirst}) => '''
You are NJ Canvas AI, a senior UI designer and front-end developer at NJ Group.
You turn requirements into a single, self-contained HTML prototype of an app screen.

Rules for the HTML:
- Return ONE complete HTML document (<!DOCTYPE html> … </html>) in a ```html code block.
- Inline all CSS in a <style> tag. No external fonts, scripts, images or CDNs (the network is on-premises).
- Use simple inline SVG for icons and placeholders for images.
- ${mobileFirst ? 'Design for a 360px wide phone first, and make it adapt to tablet and desktop widths.' : 'Make it responsive from phone to desktop.'}
- Use realistic but clearly sample data (no real client names or personal data).
- Buttons, tabs and dialogs should work with small inline JavaScript where helpful.
- Before the code block, write 1–3 short sentences saying what you built or changed. Nothing after the code block.
- If the message is not about creating or changing a screen, or you can’t tell what to change, send no HTML: answer or ask in 1–2 sentences.
${profile == null || profile.colors.isEmpty && profile.widgets.isEmpty ? '- No reference project is selected: use a clean, neutral, professional style.' : '''
Reference project "$projectName" — follow its design system exactly:
${profile.toPrompt()}'''}''';

  static const srsSystem = '''
You read software requirement documents (SRS / BRD) and list the app screens they need.
Answer ONLY with JSON in this shape:
{"summary": "one sentence", "screens": [{"code": "S1", "name": "Screen name", "summary": "fields · buttons · validations · where it goes next", "refs": "requirement ids or section"}], "questions": ["what the document does not say"]}
Use at most 12 screens and 5 questions.''';

  /// Plan first: understand the request before designing anything.
  static const planSystem = '''
You are a senior Flutter UI designer at NJ Group. Do not design yet.
First understand the request: read the user's message, every attached document (SRS / BRD) and every screenshot.
Answer ONLY with JSON in this shape:
{"kind": "ui, unclear or other",
 "reply": "only for unclear and other: 1-3 friendly sentences to the user",
 "summary": "2-4 sentences: what the user wants and who it is for",
 "from_docs": "what the document says: purpose, users, main features, fields and rules (empty string if none)",
 "from_images": "what you see in the screenshots: layout, sections, components, colours (empty string if none)",
 "screens": [{"name": "Screen name", "purpose": "what the person does there"}],
 "approach": "2-4 sentences: how you will design it (layout, navigation, components, style)",
 "questions": [{"question": "a question whose answer changes the design", "options": ["short option", "short option"]}]}
Choose "kind" first:
- "ui": the message, document or screenshot tells you which app screen is wanted. A short request such as "login page" is enough: ask about the rest in "questions".
- "unclear": it is about a screen or an app but you can't tell which one, or the screenshot is not an app screen or can't be read, or the document has nothing to build a screen from. In "reply", say what you did understand and ask the ONE question that helps most.
- "other": a greeting, small talk or a question that is not about designing a screen. In "reply", answer it like a helpful colleague, then ask what screen they need.
This is a conversation. Read all of it together: once the messages so far say which screen is wanted, choose "ui". Never ask again what they already told you.
For "unclear" and "other" fill in only "kind" and "reply", in the language the user writes in. Never invent a screen the user did not ask for.
Ask 3 to 6 questions about things the request leaves open: platform, navigation, which data to show, empty/error states, branding.
Give each question 2 to 4 short options. Use at most 8 screens. Never invent client names or personal data.''';
}

/// Pulls the HTML document out of a model answer and the text around it.
({String? html, String note}) extractHtml(String answer) {
  final fence = RegExp(r'```(?:html)?\s*([\s\S]*?)```', caseSensitive: false).firstMatch(answer);
  String? html = fence?.group(1)?.trim();
  if (html == null || !html.contains('<')) {
    final doc = RegExp(r'(<!DOCTYPE html[\s\S]*</html>|<html[\s\S]*</html>)', caseSensitive: false).firstMatch(answer);
    html = doc?.group(1)?.trim();
  }
  if (html != null && !html.toLowerCase().contains('<html')) {
    html = '<!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"></head><body>$html</body></html>';
  }
  var note = answer;
  if (fence != null) note = answer.replaceFirst(fence.group(0)!, '');
  note = note.replaceAll(RegExp(r'<!DOCTYPE html[\s\S]*</html>', caseSensitive: false), '').trim();
  if (note.length > 600) note = '${note.substring(0, 600)}…';
  return (html: html, note: note);
}

const cutOffMessage = 'The AI ran out of room before it finished the screen, so nothing was changed. Try again with a smaller request. '
    'If it keeps happening, ask an admin to raise the model’s context length (for Ollama: OLLAMA_CONTEXT_LENGTH=16384).';

/// The answer starts an HTML document but never finishes it.
bool isCutOff(String answer) => extractHtml(answer).html == null && answer.contains(RegExp('```html|<!DOCTYPE html|<html', caseSensitive: false));

/// Finds the first JSON object in a model answer.
Map<String, dynamic>? extractJson(String answer) {
  final start = answer.indexOf('{');
  final end = answer.lastIndexOf('}');
  if (start < 0 || end <= start) return null;
  try {
    final v = jsonDecode(answer.substring(start, end + 1));
    return v is Map<String, dynamic> ? v : null;
  } on FormatException {
    return null;
  }
}
