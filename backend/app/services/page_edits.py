"""Changing a page without writing it again.

A model that has to send the whole page for every change runs out of room as
the page grows, and changes things nobody asked for. So it sends blocks that
say what to replace, and the rest of the page stays as it is, letter by letter.
Also here: putting a long answer together from several parts."""

import re

RULES = """- The current prototype is given. Do not send it again. Send only what changes, as one or more blocks in exactly this form:
<<<<<<< SEARCH
lines copied exactly from the current prototype
=======
the lines that take their place
>>>>>>> REPLACE
- Copy the SEARCH lines letter by letter, 1 to 10 of them, enough that they are in the prototype only once. To add something, search for the line next to it and repeat that line together with the new ones. To remove something, leave the second part empty.
- Changes in several places need several blocks. Everything you don't mention stays as it is.
- A new screen goes next to the screens that are there, in the same style, with a way to reach it. Never remove a screen unless asked.
- Only when nearly the whole page changes, send ONE complete HTML document (<!DOCTYPE html> … </html>) in a ```html code block instead."""

GO_ON = "Your answer was cut off. Go on exactly where it stops, starting with the next line. Do not repeat anything, do not start again and do not explain."

_BLOCK = re.compile(r"^<{5,9} ?\w*[ \t]*\r?\n(.*?)^={5,9}[ \t]*\r?\n(.*?)^>{5,9} ?\w*[ \t]*$", re.M | re.S)
_OPENS, _CLOSES = re.compile(r"^<{5,9} ?\w*[ \t]*$", re.M), re.compile(r"^>{5,9} ?\w*[ \t]*$", re.M)
_DOCUMENT = re.compile(r"<!DOCTYPE html|<html", re.I)
_CLAIM = re.compile(r"\b(changed|updated|added|made|removed|moved|replaced|fixed|adjusted|applied)\b", re.I)


def has_blocks(answer: str) -> bool:
    return _BLOCK.search(answer) is not None


def open_block(answer: str) -> bool:
    """The answer stopped in the middle of a block."""
    return len(_OPENS.findall(answer)) > len(_CLOSES.findall(answer))


def note(answer: str) -> str:
    """What the model said next to its blocks."""
    return re.sub(r"\n{3,}", "\n\n", re.sub(r"^```\w*[ \t]*$", "", _BLOCK.sub("", answer), flags=re.M)).strip()[:600]


def apply(page: str, answer: str) -> tuple[str, list[str]]:
    """The page with the blocks of [answer] applied, and the SEARCH lines that
    are not on the page exactly once: those change nothing."""
    missed = []
    for m in _BLOCK.finditer(answer):
        find, put = m[1].rstrip("\r\n"), m[2].rstrip("\r\n")
        if (at := _place(page, find)) is not None:
            page = page[: at[0]] + put + page[at[1] :]
        elif not (put.strip() and put in page):  # else it was done already
            missed.append(find)
    return page, missed


def _place(page: str, find: str) -> tuple[int, int] | None:
    if not (words := find.split()):
        return None
    if page.count(find) == 1:
        start = page.index(find)
        return start, start + len(find)
    # Models are careless with spaces and line ends.
    found = [m.span() for _, m in zip(range(2), re.finditer(r"\s+".join(map(re.escape, words)), page))]
    return found[0] if len(found) == 1 else None


def same(a: str, b: str) -> bool:
    return a.split() == b.split()


def only_claims(asked: str, answer: str) -> bool:
    """Says it changed something, but sent nothing to change. A question gets
    an answer in words, and so does "explain this": those are longer."""
    return "?" not in asked + answer and len(answer) < 300 and _CLAIM.search(answer) is not None


def whole_lines(part: str) -> str:
    """Without the line that was cut, so the next part can start with a new
    line. A page that is all one line is kept as it is."""
    end = part.rfind("\n") + 1
    return part[:end] if 0 < end and len(part) - end < 2000 else part


def join(part: str, more: str) -> str:
    """[more] goes on where [part] stopped."""
    if _DOCUMENT.search(part) and _DOCUMENT.search(more):
        return more  # it started again
    part = whole_lines(part)
    more = re.sub(r"\A\s*```\w*[ \t]*\n", "", more)
    if open_block(part) and re.match(r"\s*<{5,9}", more):
        part = part[: list(_OPENS.finditer(part))[-1].start()]
    said, new = part.splitlines(), more.splitlines(keepends=True)
    for n in range(min(len(said), len(new), 40), 0, -1):
        again = [line.strip() for line in new[:n]]
        if [line.strip() for line in said[-n:]] == again and len("".join(again)) >= 30:  # a lone </div> is no repeat
            return part + "".join(new[n:])
    return part + more
