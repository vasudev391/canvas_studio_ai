"""AI models outside the company: Google Gemini, Anthropic Claude and OpenAI
(the models behind Codex). Gemini also through Google Cloud, where companies buy
it: with a service account file, or the sign-in of this computer. Off until a super admin allows them, because
documents and screenshots leave the company network.

The addresses are fixed here, so a saved key can't be sent anywhere else."""

import json
import os
import re
import time
from pathlib import Path
from typing import NamedTuple

import httpx
import jwt
from sqlalchemy.orm import Session

from app.models import LlmProviderRow
from app.services import app_settings
from app.services.privacy import hide_personal_data


class Service(NamedTuple):
    name: str
    url: str


# The names are the ones of LlmKind in the app. Not "openai": in server.env that
# is a company server that speaks OpenAI's language.
SERVICES = {
    "gemini": Service("Google Gemini", "https://generativelanguage.googleapis.com/v1beta/openai"),
    "geminiCloud": Service("Google Cloud", "https://{host}/v1/projects/{project}/locations/{location}/endpoints/openapi"),
    "claude": Service("Anthropic Claude", "https://api.anthropic.com"),
    "openAiCloud": Service("OpenAI", "https://api.openai.com/v1"),
}
RETRIES = 2
OFF = "AI models outside the company (Gemini, Claude, OpenAI) are turned off. A super admin can allow them in Admin → Settings."
TOKEN_URL = "https://oauth2.googleapis.com/token"
NOT_A_FILE = "This isn't a Google Cloud service account file. In the Google Cloud console open IAM → Service accounts → Keys → Add key → JSON, and use that file."
NOT_SIGNED_IN = "This computer isn't signed in to Google Cloud. On the computer that runs the Studio server, run: gcloud auth application-default login"
ROOMY = {"max_output_tokens": 32000, "context_window": 200000, "timeout_seconds": 900}  # as in the app's form
OWN_WAY = ("chat_path", "models_path", "auth_header", "auth_prefix", "extra_headers")  # for the company's own servers only

_PAGE = re.compile(r"(<!DOCTYPE html[\s\S]*?</html>)", re.IGNORECASE)
# These can decline a harmless request by mistake; Anthropic then lets another Claude model answer it.
_WITH_FALLBACK = {"claude-opus-5", "claude-opus-5-5", "claude-opus-5-6", "claude-sonnet-5-5", "claude-sonnet-5-6", "claude-fable-5-1", "claude-fable-5-2"}
_WITHOUT_EFFORT = ("claude-haiku-4", "claude-sonnet-4-5")


def shown_url(kind: str) -> str:
    """Its address, for people to see; the one of Google Cloud depends on the project."""
    return "https://aiplatform.googleapis.com" if kind == "geminiCloud" else SERVICES[kind].url


def allowed(session: Session) -> bool:
    return bool(app_settings.get(session, "outside_models"))


def _hidden(text: str) -> str:
    """Without personal data, except in a page being changed: its made-up phone
    numbers must stay, or the model's changes wouldn't match the page."""
    return "".join(p if i % 2 else hide_personal_data(p) for i, p in enumerate(_PAGE.split(text)))


def _clean(messages: list[dict]) -> list[dict]:
    out = []
    for m in messages:
        c = m["content"]
        if m["role"] == "user":
            c = [{**p, "text": _hidden(p["text"])} if p["type"] == "text" else p for p in c] if isinstance(c, list) else _hidden(c)
        out.append({"role": m["role"], "content": c})
    return out


def _apart(messages: list[dict]) -> tuple[str, list[dict]]:
    """The instructions, and the conversation."""
    return "\n\n".join(m["content"] for m in messages if m["role"] == "system"), [m for m in messages if m["role"] != "system"]


def _effort(provider: LlmProviderRow) -> str:
    """None of them can turn thinking off on every model, so "off" is the least they all know."""
    e = (provider.settings_json or {}).get("reasoning_effort", "low")
    return e if e in ("medium", "high") else "low"


# ---------------------------------------------------------------- Google Cloud


def _project(value) -> str:
    if not re.fullmatch(r"[a-z][a-z0-9.:-]{3,60}[a-z0-9]", str(value or "")) or ".." in value:
        raise ValueError("Enter the Google Cloud project ID, such as nj-canvas-123456.")
    return value


def cloud_url(account: dict, location: str) -> str:
    if not re.fullmatch(r"[a-z]+(-[a-z]+)*\d*", location):
        raise ValueError("Enter a Google Cloud region, such as asia-south1, or global.")
    host = "aiplatform.googleapis.com" if location == "global" else f"{location}-aiplatform.googleapis.com"
    return SERVICES["geminiCloud"].url.format(host=host, project=_project(account.get("project_id")), location=location)


def _service_account(text: str) -> dict:
    """Only what is needed from the file. Its addresses are not used: they could be anybody's."""
    try:
        d = json.loads(text)
        a = {k: str(d[k] or "") for k in ("project_id", "client_email", "private_key")}
        if d["type"] != "service_account" or "@" not in a["client_email"]:
            raise ValueError
        _project(a["project_id"])
        jwt.encode({}, a["private_key"], algorithm="RS256")
    except Exception:  # the libraries raise many kinds for a damaged key
        raise ValueError(NOT_A_FILE) from None
    return a


def _pc_sign_in() -> dict:
    """Left by gcloud: https://cloud.google.com/docs/authentication/application-default-credentials"""
    file = Path(os.environ.get("GOOGLE_APPLICATION_CREDENTIALS") or Path.home() / ".config/gcloud/application_default_credentials.json")
    try:
        text = file.read_text(encoding="utf-8")
        d = json.loads(text)
        return _service_account(text) if d["type"] == "service_account" else {k: d[k] for k in ("client_id", "client_secret", "refresh_token")} | {"quota": d.get("quota_project_id")}
    except (OSError, ValueError, KeyError, TypeError):
        raise RuntimeError(NOT_SIGNED_IN) from None


def _account(provider: LlmProviderRow, key: str) -> dict:
    s = provider.settings_json or {}
    if s.get("google_sign_in") == "pc":
        return {**_pc_sign_in(), "project_id": s.get("project")}
    if not key:
        raise RuntimeError("Google Cloud needs a service account file. Add it in Settings → AI model.")
    return _service_account(key)


_tokens: dict[str, tuple[str, float]] = {}  # who → token, until


def forget_tokens() -> None:
    _tokens.clear()


def _token(a: dict) -> str:
    """A sign-in lasts an hour; it is used again until shortly before that."""
    who = a.get("private_key") or a["refresh_token"]
    token, until = _tokens.get(who, ("", 0))
    now = int(time.time())
    if until > now:
        return token
    if "private_key" in a:
        claims = {"iss": a["client_email"], "scope": "https://www.googleapis.com/auth/cloud-platform", "aud": TOKEN_URL, "iat": now, "exp": now + 3600}
        data = {"grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer", "assertion": jwt.encode(claims, a["private_key"], algorithm="RS256")}
    else:
        data = {"grant_type": "refresh_token", **{k: a[k] for k in ("client_id", "client_secret", "refresh_token")}}
    try:
        r = httpx.post(TOKEN_URL, data=data, timeout=30)
        d = r.json()
    except (httpx.HTTPError, ValueError):
        raise RuntimeError(f"Couldn't reach Google to sign in. This computer needs internet access to {TOKEN_URL}.") from None
    if r.status_code != 200 or not d.get("access_token"):
        who_was = "the service account" if "private_key" in a else "the sign-in of this computer"
        raise RuntimeError(f"Google refused {who_was}: {str(d.get('error_description') or d.get('error') or r.status_code)[:200]}")
    _tokens[who] = d["access_token"], now + int(d.get("expires_in") or 0) - 300
    return d["access_token"]


def problem(kind: str, key: str | None, settings: dict) -> str | None:
    """What is wrong with the Google Cloud settings, before they are saved."""
    if kind != "geminiCloud":
        return None
    try:
        pc = settings.get("google_sign_in") == "pc"
        account = {"project_id": settings.get("project")} if pc else _service_account(key) if key else {"project_id": "not-known"}
        cloud_url(account, settings.get("location") or "global")
    except ValueError as e:
        return str(e)
    return None


# ---------------------------------------------------------------- asking


def _client(provider: LlmProviderRow, key: str):
    s = SERVICES[provider.kind]
    if not key and provider.kind != "geminiCloud":
        raise RuntimeError(f"{s.name} needs an API key. Add it in Settings → AI model.")
    # Loaded here: most installations never use them.
    import anthropic
    import openai

    lib = anthropic if provider.kind == "claude" else openai
    make = anthropic.Anthropic if provider.kind == "claude" else openai.OpenAI
    settings = provider.settings_json or {}
    more = {"base_url": s.url}
    if provider.kind == "geminiCloud":
        account = _account(provider, key)
        try:
            more["base_url"] = cloud_url(account, settings.get("location") or "global")
        except ValueError as e:
            raise RuntimeError(str(e)) from None
        key = _token(account)
        if account.get("quota"):
            more["default_headers"] = {"x-goog-user-project": account["quota"]}
    return lib, make(api_key=key, timeout=float(settings.get("timeout_seconds") or 600), max_retries=RETRIES, **more)


def _asked(provider: LlmProviderRow, key: str, ask):
    """Runs [ask] with the service's own library; a failure says what to do."""
    lib, client = _client(provider, key)
    name = SERVICES[provider.kind].name
    cloud = provider.kind == "geminiCloud"
    try:
        with client:
            return ask(client)
    except (lib.AuthenticationError, lib.PermissionDeniedError) as e:
        if cloud:
            raise RuntimeError(f"Google Cloud doesn't let this account use Gemini ({e.status_code}). Give it the role roles/aiplatform.user, and turn on the Vertex AI API (aiplatform.googleapis.com) in the project.") from None
        raise RuntimeError(f"{name} refused the API key ({e.status_code}). Check the key, and that it may use this model.") from None
    except lib.NotFoundError:
        if cloud:
            raise RuntimeError(f"Google Cloud doesn't know the model '{provider.model}' in this region. Check its name, or use the region global.") from None
        raise RuntimeError(f"{name} doesn't know the model '{provider.model}'. Test the connection and pick one from the list.") from None
    except lib.RateLimitError:
        raise RuntimeError(f"{name} says a limit is reached: too many requests, or no credit left. Wait a minute, or check the account.") from None
    except lib.APIStatusError as e:
        raise RuntimeError(f"{name} answered {e.status_code}: {str(e.message).replace(key, '…')[:300]}") from None
    except lib.APITimeoutError:
        raise RuntimeError(f"{name} didn't answer in time. Raise the timeout in Settings → AI model, or ask for less at once.") from None
    except lib.APIConnectionError:
        raise RuntimeError(f"Couldn't reach {name}. This computer needs internet access to {'aiplatform.googleapis.com' if cloud else SERVICES[provider.kind].url}.") from None
    except lib.APIError as e:
        raise RuntimeError(f"{name} stopped with an error: {str(e.message).replace(key, '…')[:300]}") from None


def _gemini(client, provider, messages, most) -> tuple[str, bool, int, int]:
    text, refused, size = "", False, None
    model = provider.model if provider.kind == "gemini" or "/" in provider.model else f"google/{provider.model}"
    for chunk in client.chat.completions.create(model=model, messages=messages, max_tokens=most, reasoning_effort=_effort(provider), stream=True, stream_options={"include_usage": True}):
        size = chunk.usage or size
        for c in chunk.choices[:1]:
            text += (c.delta.content if c.delta else None) or ""
            refused = refused or c.finish_reason == "content_filter"
    return text, refused, size.prompt_tokens if size else 0, size.completion_tokens if size else 0


def _claude_content(content: list | str) -> list | str:
    if isinstance(content, str):
        return content
    out = []
    for p in content:
        if p["type"] == "text":
            out.append(p)
        else:
            head, data = p["image_url"]["url"].split(",", 1)
            out.append({"type": "image", "source": {"type": "base64", "media_type": head.removeprefix("data:").split(";")[0], "data": data}})
    return out


def _claude(client, provider, messages, most) -> tuple[str, bool, int, int]:
    system, talk = _apart(messages)
    more = {} if provider.model.startswith(_WITHOUT_EFFORT) else {"output_config": {"effort": _effort(provider)}}
    if system:
        more["system"] = system
    if provider.model in _WITH_FALLBACK:
        more |= {"betas": ["server-side-fallback-2026-07-01"], "fallbacks": "default"}
    with client.beta.messages.stream(model=provider.model, max_tokens=most, messages=[{"role": m["role"], "content": _claude_content(m["content"])} for m in talk], **more) as stream:
        r = stream.get_final_message()
    return "".join(b.text for b in r.content if b.type == "text"), r.stop_reason == "refusal", r.usage.input_tokens, r.usage.output_tokens


def _openai(client, provider, messages, most) -> tuple[str, bool, int, int]:
    system, talk = _apart(messages)
    said = [
        {"role": m["role"], "content": m["content"] if isinstance(m["content"], str) else [
            {"type": "input_text", "text": p["text"]} if p["type"] == "text" else {"type": "input_image", "image_url": p["image_url"]["url"]} for p in m["content"]
        ]}
        for m in talk
    ]
    text, refused, size = "", False, None
    # store=False: OpenAI doesn't keep the conversation for later use.
    for e in client.responses.create(model=provider.model, instructions=system or None, input=said, max_output_tokens=most, reasoning={"effort": _effort(provider)}, store=False, stream=True):
        if e.type == "response.output_text.delta":
            text += e.delta
        elif e.type == "response.refusal.delta":
            refused = True
        elif e.type in ("response.completed", "response.incomplete"):
            size = e.response.usage
        elif e.type == "response.failed":
            raise RuntimeError(f"OpenAI stopped with an error: {e.response.error.message if e.response.error else 'no reason given'}")
    return text, refused, size.input_tokens if size else 0, size.output_tokens if size else 0


_ASK = {"gemini": _gemini, "geminiCloud": _gemini, "claude": _claude, "openAiCloud": _openai}


def complete(provider: LlmProviderRow, messages: list[dict], key: str) -> tuple[str, dict]:
    """Returns (answer text, usage dict), like llm_client.complete. The answer
    is streamed, as a long one would outlast a single reply. No temperature:
    the newest models refuse one."""
    most = int((provider.settings_json or {}).get("max_output_tokens") or 32000)
    text, refused, read, written = _asked(provider, key, lambda c: _ASK[provider.kind](c, provider, _clean(messages), most))
    if refused:
        raise RuntimeError(f"{SERVICES[provider.kind].name} refused to answer this request. Say it in other words, or use another model.")
    return text, {"prompt_tokens": read, "completion_tokens": written}


_OTHER_WORK = re.compile(r"embedding|image|imagen|veo|sora|dall-e|tts|live|audio|realtime|transcribe|whisper|moderation|robotics|computer-use")


def can_chat(names: list[str]) -> list[str]:
    """Without the ones for sound, pictures and search, which can't make a screen."""
    return [n for n in names if not _OTHER_WORK.search(n)]


def models(provider: LlmProviderRow, key: str) -> list[str]:
    if provider.kind == "geminiCloud":
        return []  # Google Cloud has no such list; the question that follows tells whether it works
    return can_chat([m.id.removeprefix("models/") for m in _asked(provider, key, lambda c: list(c.models.list()))])
