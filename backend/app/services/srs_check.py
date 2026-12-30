"""Which requirements of the attached files are in the screens.

A model reads each file next to the page and lists what the file asks for. It is
not taken at its word: a requirement must be in the file, and "done" needs words
that really are on the page. The result is plain text, one line for each
requirement; the app reads the marks at the start (srs_check.dart)."""

import json
import re

from app.services.llm_client import as_list, extract_json

SYSTEM = """You check an app prototype against a requirements document. You get the prototype's HTML and one document (SRS / BRD), or a part of it.
List what the document asks to see or do on a screen: fields, buttons, texts, lists, checks and their messages, and where a button leads. Leave out what nobody can see on a screen, such as servers, databases, speed and dates.
Answer ONLY with JSON in this shape:
{"requirements": [{"text": "one requirement, short, in the words of the document", "status": "done, missing or not made", "screen": "name of the screen it belongs to", "proof": "only for done: a label, button or message copied exactly from the prototype that shows it"}]}
- "done": it is on the prototype. Copy the proof letter by letter from the prototype, not from the document.
- "missing": its screen is on the prototype, but this is not.
- "not made": the prototype doesn't have that screen at all.
Look at the prototype again before you say done. List each requirement once, at most 40, and never one that is not in the document. Never repeat names, phone numbers or other personal data of real people."""

TITLE = "Requirement check of REV"
MARKS = {"done": "✓", "missing": "✗", "unsure": "?", "not made": "○"}
_ORDER = ["missing", "unsure", "done", "not made"]
MAX_PARTS = 12  # calls of the model for one check
_NOTES, _FILE = "Notes on this file, part by part:", "\n\nThe file itself:\n"  # file_analyst.dart


def own_text(text: str) -> str:
    """What the file says, without the AI's notes on it. A picture has only those."""
    return text.split(_FILE, 1)[1] if text.startswith(_NOTES) and _FILE in text else text


def parts(text: str, room: int) -> list[str]:
    """[text] in pieces of at most [room] letters, cut at line ends."""
    out = []
    while len(text) > room:
        cut = text.rfind("\n", 0, room) + 1 or room
        out.append(text[:cut])
        text = text[cut:]
    return [*out, text] if text else out


def page_for_model(html: str, room: int) -> str:
    """The page without its looks. Too long for [room]: only its words, screen by screen."""
    page = re.sub(r"<style\b[\s\S]*?</style>|<svg\b[\s\S]*?</svg>|<!--[\s\S]*?-->", "", html, flags=re.I)
    page = re.sub(r"\s(?:class|style)\s*=\s*(?:\"[^\"]*\"|'[^']*')", "", page, flags=re.I)
    page = re.sub(r"[ \t]*\n\s*", "\n", page).strip()
    if len(page) <= room:
        return page
    screens = re.split(r"(?=<[a-z]+[^>]*\bdata-screen=)", page, flags=re.I)
    names = [re.match(r"<[^>]*\bdata-screen=[\"']([^\"']*)", s, re.I) for s in screens]
    return "\n".join(f'<section data-screen="{n[1]}">{_words(s)}</section>' if n else _words(s) for n, s in zip(names, screens))[:room]


def _words(html: str) -> str:
    """Everything a person can read there, also after a tap: texts, hints and
    the messages in scripts."""
    html = re.sub(r"<style\b[\s\S]*?</style>|<!--[\s\S]*?-->", " ", html, flags=re.I)
    said = [m for s in re.findall(r"<script\b[^>]*>([\s\S]*?)</script>", html, re.I) for g in re.findall(r"\"([^\"\n]*)\"|'([^'\n]*)'|`([^`]*)`", s) for m in g if m]
    html = re.sub(r"<script\b[\s\S]*?</script>", " ", html, flags=re.I)
    said += [a or b for a, b in re.findall(r"\s(?:placeholder|aria-label|title|alt|value|label|data-screen)\s*=\s*(?:\"([^\"]*)\"|'([^']*)')", html, re.I)]
    return " | ".join([re.sub(r"<[^>]*>", " ", html), *said])


def _plain(text: str) -> str:
    text = re.sub(r"&(?:amp|nbsp|#39|quot|lt|gt|rsquo|#8377);", " ", text)
    return " ".join(re.findall(r"\w+", text.lower()))


def shown(html: str) -> str:
    return f" {_plain(_words(html))} "


def on_page(proof: str, page: str) -> bool:
    """[page] is what [shown] gives. The proof may name several places."""
    if re.search(r"<[a-z][^>]*>", proof, re.I):  # copied as HTML
        proof = _words(proof)
    places = [p for x in re.split(r"[,;|/\n…]|\.{3}|\s[–—-]\s", proof) if (p := _plain(x))]
    whole = _plain(proof)
    return bool(whole) and (f" {whole} " in page or all(f" {p} " in page for p in places))


def in_file(text: str, lines: list[set[str]]) -> bool:
    """Whether some line, or two next to each other, say this in about the same words."""
    words = {w for w in _plain(text).split() if len(w) > 2} or set(_plain(text).split())
    if not words:
        return False
    near = [a | b for a, b in zip(lines, [*lines[1:], set()])]
    return max((len(words & line) / len(words) for line in near), default=0) >= 0.6


def read(answer: str) -> tuple[list[dict], bool]:
    """The items in an answer, and whether the end of it is missing."""
    data = extract_json(answer)
    if data is not None:
        items, cut = as_list(data.get("requirements")), False
    else:
        items, cut = [], True
        for m in re.finditer(r"\{[^{}]*\}", answer):
            try:
                items.append(json.loads(m[0]))
            except ValueError:
                pass
    return [i for i in items if isinstance(i, dict) and str(i.get("text") or "").strip()], cut


def _screen(name: str) -> str:
    return _plain(name).removesuffix(" screen")


def screens(html: str) -> set[str]:
    return {_screen(n) for n in re.findall(r"\bdata-screen\s*=\s*[\"']([^\"']*)", html, re.I)}


def judge(items: list[dict], document: str, page: str, made: set[str]) -> tuple[list[dict], int]:
    """The items that are in [document], with a status that holds, and how
    many are not. [page] is what [shown] gives, [made] what [screens] gives."""
    lines = [set(_plain(x).split()) for x in document.splitlines() if x.strip()]
    good = []
    for i in items:
        text = " ".join(str(i["text"]).split()).rstrip(".")[:200]
        if not in_file(text, lines):
            continue
        status = str(i.get("status") or "").strip().lower().replace("_", " ")
        if status == "done" and not on_page(str(i.get("proof") or ""), page) or status not in MARKS:
            status = "unsure"
        screen = " ".join(str(i.get("screen") or "").split())[:80]
        if _plain(screen) in ("n a", "none", "null", "unknown"):
            screen = ""
        if status == "not made" and _screen(screen) in made:
            status = "missing"
        good.append({"text": text, "status": status, "screen": screen})
    return good, len(items) - len(good)


def report(label: str, found: list[tuple[str, dict]], left_out: int, notes: list[str], several: bool) -> str:
    """[found]: (file name, item). Each requirement once, what needs work first."""
    items: dict[str, tuple[str, dict]] = {}
    for name, i in found:
        items.setdefault(_plain(i["text"]), (name, i))
    here = [i for _, i in items.values() if i["status"] != "not made"]
    lines = [f"{TITLE} {label}: {sum(i['status'] == 'done' for i in here)} of {len(here)} done."]
    for name, i in sorted(items.values(), key=lambda x: _ORDER.index(x[1]["status"])):
        lines.append(f"{MARKS[i['status']]} {i['text']}" + (f" — {i['screen']}" if i["screen"] else "") + (f" ({name})" if several else ""))
    if left_out:
        notes = [f"{left_out} {'point the AI named is' if left_out == 1 else 'points the AI named are'} not in your files, so I left {'it' if left_out == 1 else 'them'} out.", *notes]
    return "\n".join([*lines, *([""] + notes if notes else [])])
