"""The design kit of the company's own app: exact values, rules, and HTML
examples of its widgets, patterns and screens. The app reads it from the kit's
folder and keeps it in the design profile under "kit".

A kit is much bigger than what a model can read, so each screen gets the rules
and only the parts it needs."""

import re

_WORD = re.compile(r"[a-z0-9]{3,}")
_COMMON = {"the", "and", "for", "with", "from", "screen", "page", "new", "add", "make", "change", "show", "see", "app", "nj", "widget", "pattern"}
_KINDS = {"screen": "Screen types", "pattern": "Patterns", "widget": "Widgets"}


def _words(text) -> set[str]:
    # "NjOtpField" and "otp_field" hold the same words.
    text = re.sub(r"(?<=[a-z0-9])(?=[A-Z])", " ", str(text or ""))
    return {w.removesuffix("s") if len(w) > 3 else w for w in _WORD.findall(text.lower().replace("_", " "))} - _COMMON


def _items(profile: dict | None) -> list[dict]:
    p = profile or {}
    avoid = {w.get("name") for w in p.get("widgets") or [] if not w.get("reuse", True)}
    return [i for i in (p.get("kit") or {}).get("items") or [] if i.get("name") not in avoid]


def _line(i: dict) -> str:
    return f"{i.get('name')}" + (f" – {i['purpose']}" if i.get("purpose") else "")


def overview(profile: dict | None, room: int = 6000) -> str:
    """For the plan: the rules, and what the app has, by name."""
    kit, items = (profile or {}).get("kit") or {}, _items(profile)
    if not kit:
        return ""
    out = []
    if kit.get("rules"):
        out.append("Rules of the design:\n" + kit["rules"][: room // 2])
    for kind, title in _KINDS.items():
        if lines := [_line(i)[:160] for i in items if i.get("kind") == kind]:
            out.append(f"{title} the app has: " + "; ".join(lines[:60]))
    return "\n".join(out)[:room]


def _example(html: str) -> str:
    """An example without the page around it."""
    html = re.sub(r"<!--[\s\S]*?-->|<!DOCTYPE[^>]*>|<title>[\s\S]*?</title>|<meta[^>]*>|</?(?:html|head|body)\b[^>]*>", "", html, flags=re.I)
    return re.sub(r"\n\s*\n+", "\n", html).strip()


def _chosen(profile: dict, about: str) -> list[dict]:
    """The parts [about] needs, the best first. At most one whole screen."""
    wanted, rules = _words(about), str(profile["kit"].get("rules") or "")
    scored = []
    for at, i in enumerate(_items(profile)):
        score = 3 * len(wanted & _words(" ".join(i.get("keywords") or []))) + 2 * len(wanted & _words(i.get("name"))) + len(wanted & _words(i.get("purpose")))
        if i.get("kind") != "screen":
            score += 2 * any(n and re.search(rf"(?<!\w){re.escape(n)}(?!\w)", rules) is not None for n in (i.get("name"), i.get("id")))
            score += i.get("kind") == "pattern"
        if score and i.get("html"):
            scored.append((-score, at, i))
    best = [i for _, _, i in sorted(scored, key=lambda s: s[:2])]
    screen = next((i for i in best if i.get("kind") == "screen"), None)
    return [i for i in best if i.get("kind") != "screen" or i is screen]


def for_build(profile: dict | None, about: str, room: int) -> str:
    """For one screen: rules, values, and the examples that fit into [room] letters."""
    kit = (profile or {}).get("kit") or {}
    if not kit:
        return ""
    out = []
    if kit.get("rules"):
        out.append("Rules of the design:\n" + kit["rules"][: room // 4])
    if kit.get("tokens"):
        lines = [f"{t.get('id')}: {t.get('value')}" + (f" ({t['use']})" if t.get("use") else "") for t in kit["tokens"]]
        values = ""
        for line in lines:
            if len(values) + len(line) > room // 5:
                break
            values += line + "\n"
        out.append("Exact values:\n" + values.strip())
    intro = "Parts of the real app. Where the screen needs one, copy its HTML and CSS exactly and change only the texts:"
    text, first = "\n\n".join(out), True
    for i in _chosen(profile, about):
        piece = f"--- {_line(i)} ({i.get('kind')}) ---\n{_example(i['html'])}"
        if first:
            piece = f"{intro}\n{piece}"
        if len(text) + len(piece) + 2 <= room:
            text, first = f"{text}\n\n{piece}" if text else piece, False
    return text
