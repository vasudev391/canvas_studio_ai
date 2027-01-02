"""Flutter code of a screen: the model turns the HTML prototype into one Dart file.

The HTML stays the screen that is shown, changed and checked; the Dart file is
made from it on request, like a translation. The same rules are in the app's
lib/services/flutter_code.dart for the browser-only mode."""

import re

SYSTEM = """You are a senior Flutter developer at NJ Group. You turn the HTML prototype of an app screen into Flutter code that looks and works the same.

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
- Never write client names or personal data that are not in the HTML."""

ASK = "Write the Flutter code for this screen."
NO_CODE = "The AI didn't send Flutter code. Try again, or choose another model."
TOO_LONG = "The AI stopped before the Flutter code was finished. Try again, or raise Max output tokens in Settings → AI model."

_FENCE = re.compile(r"```[ \t]*(?:dart|flutter)?[ \t]*\r?\n([\s\S]*?)```", re.I)
_OPEN = re.compile(r"```[ \t]*(?:dart|flutter)?[ \t]*\r?\n", re.I)
_DART = re.compile(r"^\s*(import\s+['\"]package:flutter|void\s+main\s*\(|class\s+\w+\s+extends\s+(?:Stateless|Stateful)Widget)", re.M)


def page_for_model(html: str, room: int) -> tuple[str, bool]:
    """The HTML as small as it can be without losing its looks, and whether its
    end had to be left out. Pictures drawn in SVG go first: the code gets icons."""
    page = re.sub(r"<!--[\s\S]*?-->", "", html)
    page = re.sub(r"[ \t]*\n\s*", "\n", page).strip()
    if len(page) > room:
        page = re.sub(r"<svg\b[^>]*>[\s\S]*?</svg>", "<svg/>", page, flags=re.I)
    if len(page) > room:
        return page[:room], True
    return page, False


def messages(html: str, label: str, room: int) -> list[dict]:
    page, cut = page_for_model(html, room)
    end = "\n(The end of the page was left out: it was too long.)" if cut else ""
    return [
        {"role": "system", "content": SYSTEM},
        {"role": "user", "content": f"The screen (REV {label}):\n```html\n{page}\n```{end}\n\n{ASK}"},
    ]


def extract(answer: str) -> str | None:
    """The Dart file in the answer, or None when there is none."""
    for m in _FENCE.finditer(answer):
        code = m.group(1).strip()
        if _DART.search(code):
            return code + "\n"
    if not _OPEN.search(answer) and _DART.search(answer):  # sent without a code block
        start = _DART.search(answer).start()
        return answer[start:].strip() + "\n"
    return None


def cut_off(answer: str) -> bool:
    """A code block was started but never closed."""
    return extract(answer) is None and answer.count("```") % 2 == 1


def file_name(title: str, label: str) -> str:
    """For example login_screen_rev_b.dart: Dart wants lower case and underscores."""
    base = re.sub(r"[^a-z0-9]+", "_", title.lower()).strip("_") or "screen"
    return f"{base[:60]}_rev_{label.lower()}.dart"
