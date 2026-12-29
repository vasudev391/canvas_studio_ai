"""No client personal data goes into a prompt. The app hides it before sending;
the server does it again, for whoever calls it another way.

Names can't be told apart from other words, so they stay. The same patterns are
in flutter_app/lib/services/document_reader.dart."""

import re

_PATTERNS = (
    (re.compile(r"(?<![\w.+-])[\w.+-]{1,64}@[\w-]{1,63}\.[\w.]*\w"), "[e-mail]"),
    (re.compile(r"\b[A-Z]{5}\d{4}[A-Z]\b"), "[PAN]"),
    (re.compile(r"(?<![\d.])(?:\+?91[ -]?)?[6-9]\d{4}[ -]?\d{5}(?!\d|\.\d)"), "[mobile]"),
    (re.compile(r"(?<![\d.])(?:\d{4}[ -]\d{4}[ -]\d{4}|[2-9]\d{11})(?!\d|\.\d)"), "[Aadhaar]"),
)


def hide_personal_data(text: str) -> str:
    for pattern, shown in _PATTERNS:
        text = pattern.sub(shown, text)
    return text
