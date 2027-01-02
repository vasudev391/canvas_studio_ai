"""Calls the self-hosted model (OpenAI-compatible: vLLM, Ollama, LM Studio, llama.cpp),
or one of the services in outside.py when an admin allowed them.

`complete` is the default; tests and other setups can put any callable with the
same signature on `app.state.llm`.
"""

import json
import re
import threading
import time

import httpx

from app.models import LlmProviderRow
from app.services import addresses, outside, page_edits
from app.services.secrets import decrypt


def _key(p: LlmProviderRow, key_secret: str) -> str:
    return decrypt(p.api_key_encrypted, key_secret) if p.api_key_encrypted else ""


def _headers(p: LlmProviderRow, key_secret: str) -> dict[str, str]:
    s = p.settings_json or {}
    headers = dict(s.get("extra_headers") or {})
    if key := _key(p, key_secret):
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


def _check_address(provider: LlmProviderRow, url: str) -> None:
    """Checked before every call, for everyone's models: the name may lead
    somewhere else by now."""
    if why := addresses.problem(url):
        raise RuntimeError(why)


def doc_chars(provider: LlmProviderRow) -> int:
    """How much document text fits, leaving room for the instructions, the
    answer, and going on with an answer that was cut off."""
    s = provider.settings_json or {}
    context = int(s.get("context_window") or (16384 if provider.kind == "ollama" else 32768))
    answers = min(2 * int(s.get("max_output_tokens") or 8192), context // 2)
    return max(6000, (context - answers - 3000) * 3)


def _ollama_native(provider: LlmProviderRow) -> bool:
    """Ollama's own API is the only one that takes the context length with the
    request; through /v1 it keeps the server's default (4096), which is too
    small for a document or a screen. Not for a gateway with its own paths."""
    s = provider.settings_json or {}
    return provider.kind == "ollama" and provider.base_url.rstrip("/").endswith("/v1") and (s.get("chat_path") or "/chat/completions") == "/chat/completions"


def _ollama_body(provider: LlmProviderRow, messages: list[dict], temperature: float, as_json: bool) -> dict:
    s = provider.settings_json or {}
    out = []
    for m in messages:
        parts = m["content"] if isinstance(m["content"], list) else [{"type": "text", "text": m["content"]}]
        msg = {"role": m["role"], "content": "\n".join(p["text"] for p in parts if p["type"] == "text")}
        if images := [p["image_url"]["url"].split(",", 1)[-1] for p in parts if p["type"] == "image_url"]:
            msg["images"] = images
        out.append(msg)
    return {
        "model": provider.model,
        "messages": out,
        "stream": False,
        "keep_alive": "30m",  # loading it again takes longer than most answers; Ollama's own limit is 5 minutes
        # Small models can spend the whole answer thinking and never write the screen.
        "think": s.get("reasoning_effort", "low") not in ("off", "low"),
        "options": {"temperature": temperature, "num_ctx": int(s.get("context_window") or 16384), "num_predict": int(s.get("max_output_tokens") or 8192)},
        **({"format": "json"} if as_json else {}),
    }


def complete(provider: LlmProviderRow, messages: list[dict], temperature: float, *, key_secret: str = "") -> tuple[str, dict]:
    """Returns (answer text, usage dict). Raises on any failure with a readable message."""
    s = provider.settings_json or {}
    if provider.kind in outside.SERVICES:
        with _turn(outside.SERVICES[provider.kind].url, provider):
            text, usage = outside.complete(provider, messages, _key(provider, key_secret))
        return strip_thinking(text), usage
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
    as_json = s.get("json_mode", True) and "Answer ONLY with JSON" in str(messages[:1])
    if as_json:
        body["response_format"] = {"type": "json_object"}
    url = provider.base_url.rstrip("/") + (s.get("chat_path") or "/chat/completions")
    native = _ollama_native(provider)
    if native:
        url = provider.base_url.rstrip("/").removesuffix("/v1") + "/api/chat"
        body = _ollama_body(provider, messages, temperature, as_json)
    _check_address(provider, url)
    try:
        with _turn(url, provider):
            r = httpx.post(url, json=body, headers=_headers(provider, key_secret), timeout=float(s.get("timeout_seconds") or (600 if provider.kind == "ollama" else 180)))
    except httpx.HTTPError as e:
        raise RuntimeError(f"Couldn't reach the model server at {provider.base_url}: {e}") from e
    if r.status_code >= 400:
        raise RuntimeError(f"The model server answered {r.status_code}: {r.text[:300]}")
    data = r.json()
    if native:
        return strip_thinking(data["message"].get("content") or ""), {"prompt_tokens": data.get("prompt_eval_count", 0), "completion_tokens": data.get("eval_count", 0)}
    text = data["choices"][0]["message"].get("content") or ""
    return strip_thinking(text), data.get("usage") or {}


def models(provider: LlmProviderRow, *, key_secret: str = "") -> dict:
    """The models this address and key give, without asking one anything."""
    result = {"ok": False, "models": [], "model_found": False}
    url = provider.base_url.rstrip("/") + ((provider.settings_json or {}).get("models_path") or "/models")
    try:
        if provider.kind in outside.SERVICES:
            names = outside.models(provider, _key(provider, key_secret))
        else:
            _check_address(provider, url)
            r = httpx.get(url, headers=_headers(provider, key_secret), timeout=15)
            if r.status_code in (401, 403):
                return {**result, "message": f"The server is there, but it refused the API key ({r.status_code})."}
            try:  # a gateway may have no model list
                names = [m.get("id", "") for m in r.json().get("data") or []] if r.status_code == 200 else []
            except (ValueError, AttributeError):
                names = []
    except httpx.HTTPError as e:
        return {**result, "message": f"Couldn't reach {url}: {e or type(e).__name__}"}
    except RuntimeError as e:
        return {**result, "message": str(e)}
    return {"ok": True, "models": names, "model_found": provider.model in names, "message": f"{len(names)} models" if names else "There is no list of models here. Type the model name."}


def probe(provider: LlmProviderRow, *, key_secret: str = "") -> dict:
    """The list of models, then a one-word question: is the server up, is the
    key good, and does this model really answer?"""
    s = provider.settings_json or {}
    away = provider.kind in outside.SERVICES
    listing = models(provider, key_secret=key_secret)
    if not provider.model.strip():
        return {**listing, "message": "Connected. Choose a model."} if listing["models"] else listing
    if not listing["ok"] and provider.kind != "geminiCloud":  # there the question still tells
        return listing
    result = {"ok": False, "models": listing["models"], "model_found": False}
    listed = provider.model in result["models"]
    short = LlmProviderRow(
        owner_id=provider.owner_id, name=provider.name, kind=provider.kind, base_url=provider.base_url, model=provider.model, api_key_encrypted=provider.api_key_encrypted,
        settings_json={**s, "max_output_tokens": 1024 if away else 16, "timeout_seconds": 60, "retries": 0},  # outside ones think before they answer
    )
    start = time.perf_counter()
    try:
        complete(short, [{"role": "user", "content": "Answer with the word OK."}], 0, key_secret=key_secret)
    except Exception as e:  # noqa: BLE001 — any failure becomes a readable test result
        if result["models"] and not listed:
            return {**result, "ok": True, "message": f"Connected, but '{provider.model}' isn't in the server's model list. Pick one below."}
        return {**result, "model_found": listed, "message": f"The model didn't answer: {e}"}
    seconds = time.perf_counter() - start
    return {**result, "ok": True, "model_found": True, "latency_ms": int(seconds * 1000), "message": f"Connected. The model answered in {seconds:.1f} s."}


def strip_thinking(text: str) -> str:
    # Without an end the model was still thinking when it had to stop.
    return re.sub(r"<(think|thought)>[\s\S]*?(</\1>|\Z)", "", text).strip()


_WHOLE_PAGE = "- Return ONE complete HTML document (<!DOCTYPE html> … </html>) in a ```html code block."

SYSTEM = """You are NJ Canvas AI, a senior UI designer and front-end developer at NJ Group.
You turn requirements into a single, self-contained HTML prototype of an app screen.

Rules for the HTML:
- Return ONE complete HTML document (<!DOCTYPE html> … </html>) in a ```html code block.
- Never write Flutter, Dart, React or other program code, even if the request or a file names it: the screen is always HTML. Its Flutter code is made from it later, in the Code tab. Asked for such code itself, say in one sentence that it is in the Code tab, under Flutter.
- Inline all CSS in a <style> tag. No external fonts, scripts, images or CDNs (the network is on-premises).
- Use simple inline SVG for icons and placeholders for images.
- Design for a 360px wide phone first, and make it adapt to tablet and desktop widths.
- Use realistic but clearly sample data (no real client names or personal data).
- Buttons, tabs and dialogs should work with small inline JavaScript where helpful.
- Text or a part of a screen crossed out in a picture was removed: leave it out and don't mention it. Only an old price next to a new one is part of the design.
- Before the code block, write 1–3 short sentences saying what you built or changed. Nothing after the code block.
- If the message is not about creating or changing a screen, or you can't tell what to change, send no HTML: answer or ask in 1–2 sentences.
"""

SRS_SYSTEM = """You read software requirement documents (SRS / BRD) and list the app screens they need.
Answer ONLY with JSON in this shape:
{"summary": "one sentence", "screens": [{"code": "S1", "name": "Screen name", "summary": "fields · buttons · validations · where it goes next", "refs": "requirement ids or section"}], "questions": ["what the document does not say"]}
Use at most 12 screens and 5 questions."""


READ_SYSTEM = """You read one part of a file for a UI designer: a tab of an Excel workbook, some pages of a document, or a picture. Do not design anything yet.
Answer in plain text, at most 180 words, in this shape:
One sentence saying what this part is about.
- one short bullet for each screen, field (with its type or choices), button, rule or next step it describes. For a table of data: its columns and what one row is.
If a picture shows a screen or a wireframe, write "Wireframe:" and describe it from top to bottom, with every label exactly as written, and where each thing sits.
A picture of the tab and its text show the same thing: describe it once.
Text or a part of a screen crossed out in a picture was removed: leave it out and don't mention it. Only an old price next to a new one is part of the design.
Say only what is there. If something can't be read, say so. Never repeat names, phone numbers or other personal data of real people."""


PLAN_SYSTEM = """You are a senior app UI designer at NJ Group. Do not design yet. The result will be a clickable HTML prototype, whatever technology the message or the files name.
First understand the request: read the user's message, every attached document (SRS / BRD) and every screenshot.
Answer ONLY with JSON in this shape:
{"kind": "ui, unclear or other",
 "reply": "only for unclear and other: 1-3 friendly sentences to the user",
 "summary": "2-4 sentences, spoken to the user: what you understood they want and who it is for",
 "files": [{"name": "file name exactly as given", "summary": "1-3 sentences: what this file asks for"}],
 "from_docs": "what the documents say together: purpose, users, main features, fields and rules (empty string if none)",
 "from_images": "what you see in the screenshots: layout, sections, components, colours (empty string if none)",
 "screens": [{"name": "Screen name", "purpose": "what the person does there", "from": "name of the file it comes from, empty if none"}],
 "approach": "2-4 sentences: how you will design it (layout, navigation, components, style), without naming a programming language or framework",
 "assumptions": ["short statement of something you decided yourself"],
 "questions": [{"question": "a question whose answer changes the design", "options": ["short option", "short option"]}]}
The user's latest message comes last and decides what you do. Choose "kind" first:
- "ui": the message, document or screenshot tells you which app screen is wanted. A short request such as "login page" is enough: the rest goes in "assumptions" or "questions".
- "unclear": it is about a screen or an app but you can't tell which one, or the screenshot is not an app screen or can't be read, or the document has nothing to build a screen from. In "reply", say what you did understand and ask the ONE question that helps most.
- "other": a greeting, small talk, or a question they want answered, also about their files or the plan. In "reply", answer it like a helpful colleague from the conversation and the files. A message that asks for information ("which tab…?", "what does…?") is always "other". If no plan is waiting, also ask what screen they need.
This is a conversation. Read all of it together: once the messages so far say which screen is wanted, choose "ui". Never ask again what they already told you.
Never write program code in a reply. Asked for Flutter code, say that the screen is made in HTML first, and that its Flutter code is then in the Code tab, under Flutter. Other code isn't made.
For "unclear" and "other" fill in only "kind" and "reply", in the language the user writes in. Never invent a screen the user did not ask for.
Ask 0 to 3 questions. Ask only when the answer would change the screen and nobody can guess it. No questions is a good answer when the request is clear.
Before each question, check the messages, files, picked answers and reference: if they answer it, don't ask. When a reference is given, never ask about branding, colours, fonts or style.
Text or a part of a screen crossed out in a picture was removed: leave it out and don't mention it. Only an old price next to a new one is part of the design.
For everything else choose what a sensible designer would and list it in "assumptions", so the user can correct it.
With two or more documents, put every one of them in "files", also one with nothing to build from. When two files disagree, say so and ask which one is right.
When the files describe several screens and the user hasn't picked one, list all of them in "screens", in the order a person meets them, each screen once. When the user names one screen or tab, plan only that one, from its own notes. Give each question 2 to 4 short options. Use at most 20 screens. Never invent client names or personal data."""


def plan_text(plan: dict) -> str:
    """The agreed plan, written into the build request."""
    lines = ["Agreed design plan (follow it):", f"Summary: {plan.get('summary', '')}"]
    if plan.get("from_docs"):
        lines.append(f"From the document: {plan['from_docs']}")
    if plan.get("from_images"):
        lines.append(f"From the screenshots: {plan['from_images']}")
    screens = [f"{s.get('name', '')}{_source(s)} – {s.get('purpose', '')}" for s in plan.get("screens") or [] if isinstance(s, dict)]
    if screens:
        lines.append("Screens: " + "; ".join(screens))
    if plan.get("approach"):
        lines.append(f"Approach: {plan['approach']}")
    if plan.get("assumptions"):
        lines.append("Assumptions: " + "; ".join(plan["assumptions"]))
    answers = plan.get("answers") or []
    qa = [f"- {q.get('question', '')} → {answers[i]}" for i, q in enumerate(plan.get("questions") or []) if i < len(answers) and answers[i].strip()]
    if qa:
        lines.append("Answers to your questions:")
        lines += qa
    return "\n".join(lines)


def _source(screen: dict) -> str:
    return f" (from {screen['from']})" if screen.get("from") else ""


def one_screen(plan: dict, i: int, built: list[int]) -> str:
    """The agreed plan, written into the request for its screen number [i]."""
    screens = plan["screens"]
    s = screens[i]
    ready = [screens[n]["name"] for n in built]
    later = [x["name"] for n, x in enumerate(screens) if n != i and n not in built]
    lines = [plan_text({**plan, "screens": []}), "", f"The app is built one screen at a time. Make now only this screen: {s['name']}{_source(s)} – {s['purpose']}"]
    if ready:
        lines.append("On the prototype already, keep them as they are: " + ", ".join(ready))
    if later:
        lines.append("They come later, so don't make them yet: " + ", ".join(later))
    lines.append(
        'It is one app: every screen is a <section data-screen="name">, only one shows at a time, and all share the same colours, fonts, spacing and components. '
        "People reach every screen from a simple menu, or from the button where it belongs. A button to a screen that isn't there yet does nothing."
    )
    return "\n".join(lines)


def as_list(v) -> list:
    """Small models forget the brackets around a single item."""
    return v if isinstance(v, list) else [v] if v and isinstance(v, (str, dict)) else []


def clean_plan(data: dict) -> dict:
    """Keeps only the fields the app shows, with safe types."""
    def s(v, n=2000):
        return str(v or "")[:n]

    questions = []
    for q in as_list(data.get("questions"))[:3]:
        if isinstance(q, dict) and q.get("question"):
            questions.append({"question": s(q["question"], 300), "options": [s(o, 80) for o in as_list(q.get("options"))[:4] if str(o).strip()]})
        elif isinstance(q, str) and q.strip():
            questions.append({"question": s(q, 300), "options": []})
    screens = [{"name": x} if isinstance(x, str) else x for x in as_list(data.get("screens"))]
    return {
        "summary": s(data.get("summary")),
        "files": [{"name": s(x["name"], 255), "summary": s(x.get("summary"), 1000)} for x in as_list(data.get("files"))[:20] if isinstance(x, dict) and x.get("name")],
        "from_docs": s(data.get("from_docs"), 4000),
        "from_images": s(data.get("from_images")),
        "screens": [{"name": s(x.get("name"), 120), "purpose": s(x.get("purpose"), 300), **({"from": s(x["from"], 255)} if x.get("from") else {})} for x in screens[:20] if isinstance(x, dict)],
        "approach": s(data.get("approach")),
        "assumptions": [s(a, 200) for a in as_list(data.get("assumptions")) if a and str(a).strip()][:6],
        "questions": questions,
        "status": "waiting",
        "answers": [],
    }


def design_text(profile: dict | None) -> str:
    """The design to follow, for the plan and the build ('' = nothing to follow).
    DesignProfile.toPrompt in the app writes the same text."""
    p = profile or {}
    if not (p.get("colors") or p.get("type") or p.get("widgets")):
        return ""

    def px(values) -> str:
        return ", ".join(f"{float(v):g}" for v in values)

    lines = []
    if p.get("colors"):
        lines.append("Colours (use only these): " + ", ".join(f"{c.get('name')} {c.get('hex')}" for c in p["colors"][:40]))
    if p.get("font_family"):
        lines.append(f"Font: {p['font_family']}")
    if p.get("type"):
        lines.append("Text sizes: " + ", ".join(f"{t.get('name')} {px([t.get('size') or 0])}px" for t in p["type"][:40]))
    if p.get("spacing"):
        lines.append(f"Spacing scale: {px(p['spacing'][:40])} px")
    if p.get("radii"):
        lines.append(f"Corner radius: {px(p['radii'][:40])} px")
    widgets = sorted(p.get("widgets") or [], key=lambda w: -(w.get("uses") or 0))
    if reuse := [f"{w.get('name')} ({w.get('kind', '')})" for w in widgets if w.get("reuse", True)][:40]:
        lines.append("Existing widgets to imitate: " + ", ".join(reuse))
    if avoid := [str(w.get("name")) for w in widgets if not w.get("reuse", True)][:40]:
        lines.append("Do not use: " + ", ".join(avoid))
    return "\n".join(lines)


def system_prompt(profile: dict | None, project_name: str | None, change: bool = False) -> str:
    """[change]: there is a page already; only what changes is sent back."""
    base = SYSTEM.replace(_WHOLE_PAGE, page_edits.RULES) if change else SYSTEM
    design = design_text(profile)
    if not design:
        return base + "- No reference project is selected: use a clean, neutral, professional style."
    return base + f'Reference project "{project_name}" — follow its design system exactly:\n{design}'


def extract_html(answer: str) -> tuple[str | None, str]:
    # Other code (JSON, Dart) is no screen.
    fence = next((m for m in re.finditer(r"```(?:html)?\s*([\s\S]*?)```", answer, re.IGNORECASE) if m[1].startswith("<")), None)
    html = fence.group(1).strip() if fence else None
    if not html:
        doc = re.search(r"(<!DOCTYPE html[\s\S]*</html>|<html[\s\S]*</html>)", answer, re.IGNORECASE)
        html = doc.group(1).strip() if doc else None
    if html and "<html" not in html.lower():
        html = f'<!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"></head><body>{html}</body></html>'
    note = answer.replace(fence.group(0), "") if fence else answer
    note = re.sub(r"<!DOCTYPE html[\s\S]*</html>", "", note, flags=re.IGNORECASE).strip()
    if html:  # setup steps and other code next to it are not for here
        note = re.sub(r"```[\s\S]*?(```|\Z)", "", note).strip()
    # Next to a screen a short note is enough; an answer in words is shown whole.
    return html, (note[:600] + "…") if html and len(note) > 600 else note[:4000]


# The last line of a request for a new screen: a model follows best what it reads last.
ONLY_HTML = "The screen must be one complete HTML document (<!DOCTYPE html> … </html>). Never write Flutter, Dart, React or other code, even if the request or a file names it."
NOT_THIS_CODE = "That is program code, and the Studio can only show HTML. Make the same screen now, with the same content and look, as HTML with its CSS and JavaScript inside. No other code and no setup steps. If they asked for the code itself and not for a screen, only say in one sentence that the Studio makes the screen in HTML, and that its Flutter code is in the Code tab, under Flutter."
HTML_FOR_NOW = "I make the screen in HTML first. Once it's there, its Flutter code is in the Code tab: choose Flutter and press Make Flutter code. Tell me which screen you need, and I'll plan it."
ONLY_CODE = (
    "The AI wrote program code instead of a screen, twice, so nothing was changed. Press Resend to try again. "
    "If it keeps happening, leave out words like Flutter, or choose another model."
)
_CODE = re.compile(r"^\s*(import\s|from \S+ import|class \w+|void main|@override|package \S+;|export (default|const|function)|(const|final|var|let) \w+ ?=|function \w+|def \w+\(|#include)", re.M)


def other_code(answer: str) -> bool:
    """Flutter or other program code, and no screen."""
    blocks = re.findall(r"```[^\n]*\n([\s\S]*?)(?:```|\Z)", answer)
    return extract_html(answer)[0] is None and any(_CODE.search(b) for b in blocks)


CUT_OFF = (
    "The AI stopped before the screen was finished, so nothing was changed. Ask for one screen at a time. "
    "If it keeps happening, raise Max output tokens in Settings → AI model."
)
NO_ANSWER = (
    "The AI sent an empty answer, so nothing was changed. It may have used all its room for thinking: "
    "set Reasoning effort to Off, or raise Max output tokens, in Settings → AI model."
)
NOT_CHANGED = (
    "The AI answered, but the page didn't change, so I kept your screen as it was. "
    'Say which screen and which part to change, for example: "On Login, make the Continue button green."'
)


class NoScreen(RuntimeError):
    """The model works, but its answer is no use. The message says what to do."""


def cut_off(answer: str) -> bool:
    """The answer starts an HTML document, or a change to one, but never finishes it."""
    return page_edits.open_block(answer) or not page_edits.has_blocks(answer) and extract_html(answer)[0] is None and re.search(r"```html|<!DOCTYPE html|<html", answer, re.IGNORECASE) is not None


def extract_json(answer: str) -> dict | None:
    start, end = answer.find("{"), answer.rfind("}")
    if start < 0 or end <= start:
        return None
    try:
        v = json.loads(answer[start : end + 1])
    except ValueError:
        return None
    return v if isinstance(v, dict) else None
