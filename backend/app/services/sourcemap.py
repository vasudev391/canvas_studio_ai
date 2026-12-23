"""Turns main.dart.js:123:456 from a release web build back into Dart files and lines.

Needs build/web/main.dart.js.map (build-web.sh makes it; the server never serves it).
"""

import json
import re
from bisect import bisect_right
from functools import lru_cache
from pathlib import Path

_B64 = {c: i for i, c in enumerate("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")}
_FRAME = re.compile(r"main\.dart\.js(?:\?[^\s:]*)?:(\d+):(\d+)")


def _numbers(segment: str) -> list[int]:
    out, value, shift = [], 0, 0
    for ch in segment:
        d = _B64[ch]
        value |= (d & 31) << shift
        if d & 32:
            shift += 5
        else:
            out.append(-(value >> 1) if value & 1 else value >> 1)
            value = shift = 0
    return out


@lru_cache(maxsize=1)
def _load(path: str, mtime: float):  # mtime: a new build is a new map
    raw = json.loads(Path(path).read_text(encoding="utf-8"))
    lines, src, line, col, name = [], 0, 0, 0, 0
    for row in raw["mappings"].split(";"):
        at, entries = 0, []
        for seg in row.split(",") if row else []:
            n = _numbers(seg)
            at += n[0]
            if len(n) >= 4:
                src, line, col = src + n[1], line + n[2], col + n[3]
                if len(n) >= 5:
                    name += n[4]
                entries.append((at, src, line, col, name if len(n) >= 5 else -1))
            else:
                entries.append((at, -1, 0, 0, -1))
        lines.append(entries)
    return raw["sources"], raw.get("names") or [], lines


def _short(source: str) -> str:
    """Keep the useful end of a path: package:app/… or lib/…"""
    for mark in ("/packages/", "/pub.dev/", "/lib/"):
        if mark in source:
            return ("lib/" if mark == "/lib/" else "") + source.rsplit(mark, 1)[1]
    return re.sub(r"^(\.\./)+", "", source)


def readable(stack: str, web_dir: str) -> str:
    path = Path(web_dir) / "main.dart.js.map"
    if not web_dir or "main.dart.js" not in stack or not path.is_file():
        return stack
    sources, names, lines = _load(str(path), path.stat().st_mtime)

    def swap(m: re.Match) -> str:
        row, col = int(m[1]) - 1, int(m[2]) - 1
        if not 0 <= row < len(lines) or not lines[row]:
            return m[0]
        i = bisect_right(lines[row], col, key=lambda e: e[0]) - 1
        if i < 0 or lines[row][i][1] < 0:
            return m[0]
        _, src, line, c, name = lines[row][i]
        label = f" {names[name]}" if 0 <= name < len(names) else ""
        return f"{_short(sources[src])}:{line + 1}:{c + 1}{label}"

    return _FRAME.sub(swap, stack)
