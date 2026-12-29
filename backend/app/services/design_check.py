"""Compares a page with the design it should follow: colours, font, and with a
design kit also text sizes, spacing and corners. Reads only the page's CSS and
drawing colours; texts, links and scripts are never touched."""

import colorsys
import re
from collections.abc import Callable

_STYLE = re.compile(r"(<style\b[^>]*>)([\s\S]*?)(</style>)|(\sstyle\s*=\s*)(\"[^\"]*\"|'[^']*')|(\s(?:fill|stroke|stop-color)\s*=\s*[\"'])([^\"']*)", re.I)
_SCRIPT = re.compile(r"(<script\b[\s\S]*?</script>|<!--[\s\S]*?-->)", re.I)
_DECLARATION = re.compile(r"(?<![\w-])(-{0,2}[a-z][\w-]*)(\s*:\s*)([^;{}]*)(?=[;}]|$)", re.I)
_NAMED = {
    "red": "#FF0000", "green": "#008000", "blue": "#0000FF", "orange": "#FFA500", "yellow": "#FFFF00", "purple": "#800080", "pink": "#FFC0CB",
    "crimson": "#DC143C", "gray": "#808080", "grey": "#808080", "lightgray": "#D3D3D3", "lightgrey": "#D3D3D3", "darkgray": "#A9A9A9", "darkgrey": "#A9A9A9",
    "dimgray": "#696969", "silver": "#C0C0C0", "gainsboro": "#DCDCDC", "whitesmoke": "#F5F5F5", "darkgreen": "#006400", "lightgreen": "#90EE90",
    "darkblue": "#00008B", "navy": "#000080", "lightblue": "#ADD8E6", "skyblue": "#87CEEB", "steelblue": "#4682B4", "royalblue": "#4169E1", "teal": "#008080",
    "tomato": "#FF6347", "coral": "#FF7F50", "salmon": "#FA8072", "gold": "#FFD700", "brown": "#A52A2A", "maroon": "#800000", "indigo": "#4B0082",
    "violet": "#EE82EE", "darkred": "#8B0000", "darkorange": "#FF8C00", "seagreen": "#2E8B57",
}
_COLOUR = re.compile(rf"url\([^)]*\)|var\([^)]*\)|(?<![\w&-])(?:#[0-9a-f]{{3,8}}\b|(?:rgb|hsl)a?\([^)]*\)|(?:{'|'.join(_NAMED)})(?![\w-]))", re.I)
_COLOUR_PROPS = re.compile(r"^(--.*|.*color|background(-image)?|border(-(top|right|bottom|left))?|outline|fill|stroke|box-shadow|text-shadow)$", re.I)
_PX = re.compile(r"(?<![\w.#-])(\d+(?:\.\d+)?|\.\d+)(px|rem)\b", re.I)
_GENERIC = {"inherit", "initial", "unset", "revert", "serif", "sans-serif", "monospace", "system-ui", "cursive", "ui-monospace"}
_SHOWN = 8
_CLOSE = 90  # how far apart two colours may be to pass for the same one; black and white are 765 apart

Found = Callable[[str, str, str, str], str]  # (kind, value, nearest, replacement) -> what to write


def _rgb(value: str) -> tuple[int, int, int] | None:
    v = value.strip().lower()
    v = _NAMED.get(v, v)
    if v.startswith("#"):
        h = v[1:]
        if len(h) in (3, 4):
            h = "".join(c * 2 for c in h)
        return (int(h[:2], 16), int(h[2:4], 16), int(h[4:6], 16)) if len(h) in (6, 8) else None
    n = re.findall(r"-?\d*\.?\d+", v)
    if len(n) < 3:
        return None
    a, b, c = (float(x) for x in n[:3])
    if v.startswith("hsl"):
        return tuple(round(x * 255) for x in colorsys.hls_to_rgb(a % 360 / 360, c / 100, b / 100))
    k = 2.55 if "%" in v else 1
    return tuple(min(255, max(0, round(x * k))) for x in (a, b, c))


def _px(m: re.Match) -> float:
    return float(m[1]) * (16 if m[2].lower() == "rem" else 1)


def _size_kind(prop: str) -> str | None:
    if prop == "font-size":
        return "text size"
    if re.fullmatch(r"border(-\w+)*-radius", prop):
        return "corner"
    return "spacing" if re.fullmatch(r"(padding|margin)(-\w+)*|(row-|column-)?gap", prop) else None


class _Design:
    def __init__(self, profile: dict | None):
        p = profile or {}
        kit = p.get("kit") or {}
        self.colours = {rgb: c for c in p.get("colors") or [] if (rgb := _rgb(str(c.get("hex") or ""))) is not None}
        self.fine = {*self.colours, (255, 255, 255), (0, 0, 0)}
        # The kit's own examples and gradients are right by definition.
        for text in [str(t.get("value")) for t in kit.get("tokens") or []] + [i.get("html") or "" for i in kit.get("items") or []]:
            self.fine |= {rgb for m in _COLOUR.finditer(text) if not m[0].lower().startswith(("url", "var")) and (rgb := _rgb(m[0])) is not None}
        self.font = str(p.get("font_family") or "")
        # A scan of the code keeps only the most used sizes, so others may be right too.
        self.used = {"text size": set(), "spacing": set(), "corner": set()}
        for text in [i.get("html") or "" for i in kit.get("items") or []]:
            for m in _DECLARATION.finditer(text):
                if kind := _size_kind(m[1].lower()):
                    self.used[kind] |= {_px(n) for n in _PX.finditer(m[3])}
        for t in kit.get("tokens") or []:
            about = f"{t.get('type')} {t.get('id')}".lower()
            kind = "corner" if re.search("radius|corner", about) else "text size" if re.search("text|font|typo", about) else "spacing"
            self.used[kind] |= {float(n) for n in re.findall(r"\d+(?:\.\d+)?", str(t.get("value")))}
        self.sizes = sorted({float(t.get("size") or 0) for t in p.get("type") or []} - {0}) if kit else []
        self.spacing = sorted({float(v) for v in p.get("spacing") or []}) if kit else []
        self.radii = sorted({float(v) for v in p.get("radii") or []}) if kit else []

    def near(self, rgb) -> dict | None:
        """The design's colour that looks almost the same. A pale grey has no
        business becoming red only because the design has no other light colour."""
        def distance(other):  # close to how different two colours look
            mean = (rgb[0] + other[0]) / 2
            r, g, b = (x - y for x, y in zip(rgb, other))
            return ((2 + mean / 256) * r * r + 4 * g * g + (2 + (255 - mean) / 256) * b * b) ** 0.5

        best = min(self.colours, key=distance)
        return self.colours[best] if distance(best) <= _CLOSE else None


def _walk(html: str, design: _Design, found: Found) -> str:
    def colours(value: str) -> str:
        def one(m: re.Match) -> str:
            v = m[0]
            if v.lower().startswith(("url", "var")) or not design.colours or (rgb := _rgb(v)) is None or rgb in design.fine:
                return v
            near = design.near(rgb)
            if near is None:
                return found("colour", v.lower(), "", v)
            to = str(near["hex"]).upper()
            r, g, b = _rgb(to)
            new = to
            if v.startswith("#") and len(v) in (5, 9):  # with see-through
                new += (v[4] * 2 if len(v) == 5 else v[7:]).upper()
            elif "(" in v and len(parts := re.split(r"[,/\s]+", v[v.index("(") + 1 : -1].strip())) == 4:
                new = f"rgba({r},{g},{b},{parts[3]})"
            return found("colour", v.lower(), f"{near.get('name') or ''} {to}".strip(), new)

        return _COLOUR.sub(one, value)

    def sizes(kind: str, value: str, allowed: list[float], most: float) -> str:
        def one(m: re.Match) -> str:
            px = _px(m)
            if not allowed or px <= 1 or px > most or any(abs(px - a) < 0.05 for a in (*allowed, *design.used[kind])):
                return m[0]
            best = min(allowed, key=lambda a: (abs(a - px), a))
            if abs(best - px) > max(2, 0.35 * px):
                return found(kind, m[0], "", m[0])
            return found(kind, m[0], f"{best:g}px", f"{best:g}px")

        return value if re.search(r"calc|var\(|clamp|env\(", value, re.I) else _PX.sub(one, value)

    def font(value: str) -> str:
        first = value.split(",")[0].replace("&quot;", "").strip(" \n\t'\"")
        plain = first.lower().replace(" ", "")
        if not design.font or not first or "(" in first or plain in _GENERIC or first.startswith("-") or plain == design.font.lower().replace(" ", ""):
            return value
        return found("font", first, design.font, f"'{design.font}', {value.strip()}")

    def css(text: str) -> str:
        def one(m: re.Match) -> str:
            prop, value = m[1].lower(), m[3]
            if prop == "font-family":
                value = font(value)
            elif kind := _size_kind(prop):
                allowed, most = {"text size": (design.sizes, 100), "corner": (design.radii, 60), "spacing": (design.spacing, max(design.spacing, default=0))}[kind]
                value = sizes(kind, value, allowed, most)
            elif _COLOUR_PROPS.match(prop):
                value = colours(value)
            return m[1] + m[2] + value

        return _DECLARATION.sub(one, text)

    def region(m: re.Match) -> str:
        if m[1]:
            return m[1] + css(m[2]) + m[3]
        if m[4]:
            quote, before = m[5][0], m[5][1:-1]
            after = css(before)
            # A style in single quotes can't hold a font name in single quotes.
            return m[4] + quote + (after.replace("'", "") if quote == "'" else after) + quote
        return m[6] + colours(m[7])

    # Scripts and comments are cut out first; style blocks can't hold them.
    return "".join(part if n % 2 else _STYLE.sub(region, part) for n, part in enumerate(_SCRIPT.split(html)))


def check(html: str, profile: dict | None) -> list[dict]:
    """The values that are not in the design, in the order they are on the page.
    [near]: the design's nearest value, '' when none is close."""
    out: dict[tuple[str, str], dict] = {}

    def found(kind, value, near, new):
        i = out.setdefault((kind, value), {"kind": kind, "value": value, "count": 0, "near": near.split()[-1] if near and kind == "colour" else near, "name": near})
        i["count"] += 1
        return value

    _walk(html, _Design(profile), found)
    return list(out.values())


def fix(html: str, profile: dict | None) -> str:
    """The page with the nearest value of the design in each of those places."""
    return _walk(html, _Design(profile), lambda kind, value, near, new: new)


def can_check(profile: dict | None) -> bool:
    return bool(_Design(profile).colours)


def told(issue: dict) -> str:
    return f"nearest {issue['name']}" if issue["near"] else "nothing close to it in the design"


def report(html: str, profile: dict | None, name: str | None) -> str:
    """For the chat. '' without a design to compare with."""
    if not can_check(profile):
        return ""
    issues = check(html, profile)
    if not issues:
        return f"Design check: everything matches {name}."
    lines = [f"• {i['kind']} {i['value']} ({i['count']}×), {told(i)}" for i in sorted(issues, key=lambda i: not i["near"])[:_SHOWN]]
    if len(issues) > _SHOWN:
        lines.append(f"• and {len(issues) - _SHOWN} more")
    return "\n".join([f"Design check: {len(issues)} {'value is' if len(issues) == 1 else 'values are'} not in {name}.", *lines])
