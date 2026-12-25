"""Calls the self-hosted model (OpenAI-compatible: vLLM, Ollama, LM Studio, llama.cpp).

`complete` is the default; tests and other setups can put any callable with the
same signature on `app.state.llm`.
"""

import json
import re
import threading
import time

import httpx

from app.models import LlmProviderRow
from app.services.secrets import decrypt


def _headers(p: LlmProviderRow, key_secret: str) -> dict[str, str]:
    s = p.settings_json or {}
    headers = dict(s.get("extra_headers") or {})
    key = decrypt(p.api_key_encrypted, key_secret) if p.api_key_encrypted else ""
    if key:
        headers[s.get("auth_header") or "Authorization"] = f"{s.get('auth_prefix', 'Bearer ')}{key}"
    return headers


_turns: dict[str, tuple[int, threading.Semaphore]] = {}
_turns_lock = threading.Lock()


def _turn(url: str, provider: LlmProviderRow) -> threading.Semaphore:
    """"Requests at once": more than that wait here, so waiting doesn't use up the model's time limit."""
    n = max(1, int((provider.settings_json or {}).get("max_parallel") or (1 if provider.kind == "ollama" else 2)))
    with _turns_lock:
        if _turns.get(url, (0,))[0] != n:
            _turns[url] = (n, threading.Semaphore(n))
        return _turns[url][1]


def doc_chars(provider: LlmProviderRow) -> int:
    """How much document text fits, leaving room for the instructions and the answer."""
    context = int((provider.settings_json or {}).get("context_window") or (16384 if provider.kind == "ollama" else 32768))
    return max(6000, min(60000, (context - 6000) * 3))


def complete(provider: LlmProviderRow, messages: list[dict], temperature: float, *, key_secret: str = "") -> tuple[str, dict]:
    """Returns (answer text, usage dict). Raises on any failure with a readable message."""
    s = provider.settings_json or {}
    body = {
        "model": provider.model,
        "messages": messages,
        "temperature": temperature,
        "max_tokens": int(s.get("max_output_tokens") or 8192),
        "stream": False,
    }
    if provider.kind == "vllm" and "qwen" in provider.model.lower():
        body["chat_template_kwargs"] = {"enable_thinking": s.get("reasoning_effort", "low") not in ("off", "low")}
    elif provider.kind == "ollama":
        # Small models can spend the whole answer thinking and never write the screen.
        effort = s.get("reasoning_effort", "low")
        body["reasoning_effort"] = "none" if effort in ("off", "low") else effort
    if s.get("json_mode", True) and "Answer ONLY with JSON" in str(messages[:1]):
        body["response_format"] = {"type": "json_object"}
    url = provider.base_url.rstrip("/") + (s.get("chat_path") or "/chat/completions")
    try:
        with _turn(url, provider):
            r = httpx.post(url, json=body, headers=_headers(provider, key_secret), timeout=float(s.get("timeout_seconds") or (600 if provider.kind == "ollama" else 180)))
    except httpx.HTTPError as e:
        raise RuntimeError(f"Couldn't reach the model server at {provider.base_url}: {e}") from e
    if r.status_code >= 400:
        raise RuntimeError(f"The model server answered {r.status_code}: {r.text[:300]}")
    data = r.json()
    text = data["choices"][0]["message"].get("content") or ""
    return strip_thinking(text), data.get("usage") or {}


def probe(provider: LlmProviderRow, *, key_secret: str = "") -> dict:
    """GET {base}{models_path}: is the server up, and does it serve the model?"""
    s = provider.settings_json or {}
    url = provider.base_url.rstrip("/") + (s.get("models_path") or "/models")
    start = time.perf_counter()
    try:
        r = httpx.get(url, headers=_headers(provider, key_secret), timeout=15)
        r.raise_for_status()
        models = [m.get("id", "") for m in r.json().get("data", [])]
    except Exception as e:  # noqa: BLE001 — any failure becomes a readable test result
        return {"ok": False, "message": f"Couldn't reach {url}: {e}", "models": [], "model_found": False}
    found = provider.model in models
    return {
        "ok": True,
        "message": "Connected." if found else f"Connected, but '{provider.model}' isn't in the server's model list.",
        "latency_ms": int((time.perf_counter() - start) * 1000),
        "models": models,
        "model_found": found,
    }


def strip_thinking(text: str) -> str:
    return re.sub(r"<think>[\s\S]*?</think>", "", text).strip()


SYSTEM = """You are NJ Canvas AI, a senior UI designer and front-end developer at NJ Group.
You turn requirements into a single, self-contained HTML prototype of an app screen.

Rules for the HTML:
- Return ONE complete HTML document (<!DOCTYPE html> … </html>) in a ```html code block.
- Inline all CSS in a <style> tag. No external fonts, scripts, images or CDNs (the network is on-premises).
- Use simple inline SVG for icons and placeholders for images.
- Design for a 360px wide phone first, and make it adapt to tablet and desktop widths.
- Use realistic but clearly sample data (no real client names or personal data).
- Buttons, tabs and dialogs should work with small inline JavaScript where helpful.
- Before the code block, write 1–3 short sentences saying what you built or changed. Nothing after the code block.
- If the message is not about creating or changing a screen, or you can't tell what to change, send no HTML: answer or ask in 1–2 sentences.
"""

SRS_SYSTEM = """You read software requirement documents (SRS / BRD) and list the app screens they need.
Answer ONLY with JSON in this shape:
{"summary": "one sentence", "screens": [{"code": "S1", "name": "Screen name", "summary": "fields · buttons · validations · where it goes next", "refs": "requirement ids or section"}], "questions": ["what the document does not say"]}
Use at most 12 screens and 5 questions."""


PLAN_SYSTEM = """You are a senior Flutter UI designer at NJ Group. Do not design yet.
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
Give each question 2 to 4 short options. Use at most 8 screens. Never invent client names or personal data."""


def plan_text(plan: dict) -> str:
    """The agreed plan, written into the build request."""
    lines = ["Agreed design plan (follow it):", f"Summary: {plan.get('summary', '')}"]
    if plan.get("from_docs"):
        lines.append(f"From the document: {plan['from_docs']}")
    if plan.get("from_images"):
        lines.append(f"From the screenshots: {plan['from_images']}")
    screens = [f"{s.get('name', '')} – {s.get('purpose', '')}" for s in plan.get("screens") or [] if isinstance(s, dict)]
    if screens:
        lines.append("Screens: " + "; ".join(screens))
    if plan.get("approach"):
        lines.append(f"Approach: {plan['approach']}")
    answers = plan.get("answers") or []
    qa = [f"- {q.get('question', '')} → {answers[i]}" for i, q in enumerate(plan.get("questions") or []) if i < len(answers) and answers[i].strip()]
    if qa:
        lines.append("Answers to your questions:")
        lines += qa
    return "\n".join(lines)


def clean_plan(data: dict) -> dict:
    """Keeps only the fields the app shows, with safe types."""
    def s(v, n=2000):
        return str(v or "")[:n]

    questions = []
    for q in (data.get("questions") or [])[:6]:
        if isinstance(q, dict) and q.get("question"):
            questions.append({"question": s(q["question"], 300), "options": [s(o, 80) for o in (q.get("options") or [])[:4] if str(o).strip()]})
        elif isinstance(q, str) and q.strip():
            questions.append({"question": s(q, 300), "options": []})
    return {
        "summary": s(data.get("summary")),
        "from_docs": s(data.get("from_docs"), 4000),
        "from_images": s(data.get("from_images")),
        "screens": [{"name": s(x.get("name"), 120), "purpose": s(x.get("purpose"), 300)} for x in (data.get("screens") or [])[:8] if isinstance(x, dict)],
        "approach": s(data.get("approach")),
        "questions": questions,
        "status": "waiting",
        "answers": [],
    }


def system_prompt(profile: dict | None, project_name: str | None) -> str:
    if not profile or not (profile.get("colors") or profile.get("widgets")):
        return SYSTEM + "- No reference project is selected: use a clean, neutral, professional style."
    lines = []
    if profile.get("colors"):
        lines.append("Colours (use only these): " + ", ".join(f"{c.get('name')} {c.get('hex')}" for c in profile["colors"]))
    if profile.get("font_family"):
        lines.append(f"Font: {profile['font_family']}")
    reuse = [f"{w['name']} ({w.get('kind', '')})" for w in profile.get("widgets", []) if w.get("reuse", True)]
    if reuse:
        lines.append("Existing widgets to imitate: " + ", ".join(reuse))
    avoid = [w["name"] for w in profile.get("widgets", []) if not w.get("reuse", True)]
    if avoid:
        lines.append("Do not use: " + ", ".join(avoid))
    return SYSTEM + f'Reference project "{project_name}" — follow its design system exactly:\n' + "\n".join(lines)


def extract_html(answer: str) -> tuple[str | None, str]:
    fence = re.search(r"```(?:html)?\s*([\s\S]*?)```", answer, re.IGNORECASE)
    html = fence.group(1).strip() if fence else None
    if not html or "<" not in html:
        doc = re.search(r"(<!DOCTYPE html[\s\S]*</html>|<html[\s\S]*</html>)", answer, re.IGNORECASE)
        html = doc.group(1).strip() if doc else None
    if html and "<html" not in html.lower():
        html = f'<!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"></head><body>{html}</body></html>'
    note = answer.replace(fence.group(0), "") if fence else answer
    note = re.sub(r"<!DOCTYPE html[\s\S]*</html>", "", note, flags=re.IGNORECASE).strip()
    return html, (note[:600] + "…") if len(note) > 600 else note


CUT_OFF = (
    "The AI ran out of room before it finished the screen, so nothing was changed. Try again with a smaller request. "
    "If it keeps happening, ask an admin to raise the model's context length (for Ollama: OLLAMA_CONTEXT_LENGTH=16384)."
)


class CutOff(RuntimeError):
    """The model stopped in the middle of the HTML."""


def cut_off(answer: str) -> bool:
    """The answer starts an HTML document but never finishes it."""
    return extract_html(answer)[0] is None and re.search(r"```html|<!DOCTYPE html|<html", answer, re.IGNORECASE) is not None


def extract_json(answer: str) -> dict | None:
    start, end = answer.find("{"), answer.rfind("}")
    if start < 0 or end <= start:
        return None
    try:
        v = json.loads(answer[start : end + 1])
    except ValueError:
        return None
    return v if isinstance(v, dict) else None
