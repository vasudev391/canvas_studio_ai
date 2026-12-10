"""Calls the self-hosted model (OpenAI-compatible: vLLM, Ollama, LM Studio, llama.cpp).

`complete` is the default; tests and other setups can put any callable with the
same signature on `app.state.llm`.
"""

import json
import re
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
    url = provider.base_url.rstrip("/") + (s.get("chat_path") or "/chat/completions")
    try:
        r = httpx.post(url, json=body, headers=_headers(provider, key_secret), timeout=float(s.get("timeout_seconds") or 180))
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
"""

SRS_SYSTEM = """You read software requirement documents (SRS / BRD) and list the app screens they need.
Answer ONLY with JSON in this shape:
{"summary": "one sentence", "screens": [{"code": "S1", "name": "Screen name", "summary": "fields · buttons · validations · where it goes next", "refs": "requirement ids or section"}], "questions": ["what the document does not say"]}
Use at most 12 screens and 5 questions."""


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


def extract_json(answer: str) -> dict | None:
    start, end = answer.find("{"), answer.rfind("}")
    if start < 0 or end <= start:
        return None
    try:
        v = json.loads(answer[start : end + 1])
    except ValueError:
        return None
    return v if isinstance(v, dict) else None
