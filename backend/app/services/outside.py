"""AI models outside the company: Google Gemini, Anthropic Claude and OpenAI
(the models behind Codex). Gemini also through Google Cloud, where companies buy
it: with a service account file, or the sign-in of this computer. Off until a super admin allows them, because
documents and screenshots leave the company network.

The addresses are fixed here, so a saved key can't be sent anywhere else."""

import json
import os
import re
import ssl
import time
from concurrent.futures import ThreadPoolExecutor
from typing import NamedTuple

import httpx
import jwt
import truststore
from sqlalchemy.orm import Session

from app.models import LlmProviderRow
from app.services import app_settings, gcloud
from app.services.privacy import hide_personal_data


class Service(NamedTuple):
    name: str
    url: str
    models: str = ""  # Google's own list says what each model can do; the others have only the usual one
    keys: str = ""  # where its API keys are made


# The names are the ones of LlmKind in the app. Not "openai": in server.env that
# is a company server that speaks OpenAI's language.
SERVICES = {
    "gemini": Service("Google Gemini", "https://generativelanguage.googleapis.com/v1beta/openai", "https://generativelanguage.googleapis.com/v1beta/models", "aistudio.google.com/api-keys"),
    "geminiCloud": Service("Google Cloud", "https://{host}/v1/projects/{project}/locations/{location}/endpoints/openapi", "https://{host}/v1beta1/publishers/google/models"),
    "claude": Service("Anthropic Claude", "https://api.anthropic.com", keys="platform.claude.com/settings/keys"),
    "openAiCloud": Service("OpenAI", "https://api.openai.com/v1", keys="platform.openai.com/api-keys"),
}
RETRIES = 2
OFF = "AI models outside the company (Gemini, Claude, OpenAI) are turned off. A super admin can allow them in Admin → Settings."
TOKEN_URL = "https://oauth2.googleapis.com/token"
NOT_A_FILE = "This isn't a Google Cloud service account file. In the Google Cloud console open IAM → Service accounts → Keys → Add key → JSON, and use that file."
NOT_SIGNED_IN = "The computer that runs the Studio isn't signed in to Google Cloud. Press Sign in with Google in Settings → AI model, or run there: gcloud auth login --update-adc"
_TLS = truststore.SSLContext(ssl.PROTOCOL_TLS_CLIENT)  # trusts what this computer trusts: an office network may check traffic with a certificate of its own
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


def _host(location: str) -> str:
    return "aiplatform.googleapis.com" if location == "global" else f"{location}-aiplatform.googleapis.com"


def cloud_url(account: dict, location: str) -> str:
    if not re.fullmatch(r"[a-z]+(-[a-z]+)*\d*", location):
        raise ValueError("Enter a Google Cloud region, such as asia-south1, or global.")
    return SERVICES["geminiCloud"].url.format(host=_host(location), project=_project(account.get("project_id")), location=location)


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
    try:
        text = gcloud.sign_in_file().read_text(encoding="utf-8")
        d = json.loads(text)
        return _service_account(text) if d["type"] == "service_account" else {k: d[k] for k in ("client_id", "client_secret", "refresh_token")}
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
        r = httpx.post(TOKEN_URL, data=data, timeout=30, verify=_TLS)
        d = r.json()
    except (httpx.HTTPError, ValueError) as e:
        raise RuntimeError(f"Couldn't reach Google to sign in. {_no_way(TOKEN_URL, e)}") from None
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


def _no_way(address: str, e: Exception) -> str:
    why = str(e.__cause__ or e)[:200]
    if "certificate" in why.lower():
        return f"The network answered with a certificate this computer doesn't trust. Ask IT to allow {address}. ({why})"
    return f"The computer that runs the Studio needs internet access to {address}. ({why or type(e).__name__})"


def _cloud(provider: LlmProviderRow, key: str) -> tuple[str, dict]:
    """The address of the project on Google Cloud, and the headers of who asks."""
    account = _account(provider, key)
    try:
        url = cloud_url(account, _location(provider))
    except ValueError as e:
        raise RuntimeError(str(e)) from None
    headers = {"Authorization": f"Bearer {_token(account)}"}
    if "private_key" not in account:  # a person's sign-in belongs to no project: Google refuses it unless one is named
        headers["x-goog-user-project"] = account["project_id"]
    return url, headers


def _location(provider: LlmProviderRow) -> str:
    return (provider.settings_json or {}).get("location") or "global"


def _needs_key(provider: LlmProviderRow, key: str) -> None:
    if not key and provider.kind != "geminiCloud":
        raise RuntimeError(f"{SERVICES[provider.kind].name} needs an API key. Add it in Settings → AI model.")


def _reason(answer, key: str, most: int = 400) -> str:
    """What the service itself says is wrong, without the key."""
    try:
        d = answer.json()
        d = d[0] if isinstance(d, list) else d
        said = str(d["error"]["message"])
    except Exception:  # noqa: BLE001 — not every answer has one, or is JSON
        return ""
    return (said.replace(key, "…") if key else said).strip()[:most]


def _quoted(said: str) -> str:
    """Its first sentence; the rest is for programmers."""
    first = re.split(r"(?<=\.)\s", said, maxsplit=1)[0]
    return f' It says: "{first[:200]}"' if first else ""


def _limit(provider: LlmProviderRow, said: str) -> str:
    """Too much was asked, or this model isn't in the plan of the key at all."""
    name = SERVICES[provider.kind].name
    if re.search(r"limit: 0(?![\d.])", said):
        return f"The key works, but its {name} plan does not include '{provider.model}' (its limit is 0). Choose another model, or turn on billing for the project of the key."
    when = re.search(r"retry in ([\dhm]+)", said)
    return f"{name} says a limit is reached: too many requests, or no credit left.{_quoted(said)} " + (f"Try again in {when[1]}s, or choose another model." if when else "Wait a minute, or check the account.")


def _refusal(provider: LlmProviderRow, status: int, said: str) -> str:
    """What to do when the service doesn't let us in."""
    s = SERVICES[provider.kind]
    said = f' It says: "{said}"' if said else ""
    if provider.kind == "geminiCloud":
        return f"Google Cloud doesn't let this account use Gemini ({status}).{said} The project needs billing and the Vertex AI API (aiplatform.googleapis.com) turned on, and the account the role roles/aiplatform.user."
    more = " A key from the Google Cloud console works only if it may use the Generative Language API, and a new key can take a minute." if provider.kind == "gemini" else ""
    return f"{s.name} refused the API key ({status}).{said} Check that the whole key was copied, or make a new one at {s.keys}.{more}"


_BAD_KEY = re.compile(r"\b(api|auth) key\b", re.IGNORECASE)  # Google answers 400, not 401, to a wrong one


def _client(provider: LlmProviderRow, key: str):
    s = SERVICES[provider.kind]
    _needs_key(provider, key)
    # Loaded here: most installations never use them.
    import anthropic
    import openai

    lib = anthropic if provider.kind == "claude" else openai
    make = anthropic.Anthropic if provider.kind == "claude" else openai.OpenAI
    settings = provider.settings_json or {}
    more = {"base_url": s.url, "http_client": lib.DefaultHttpxClient(verify=_TLS)}
    if provider.kind == "geminiCloud":
        more["base_url"], headers = _cloud(provider, key)
        key = headers.pop("Authorization").removeprefix("Bearer ")
        more["default_headers"] = headers
    return lib, make(api_key=key, timeout=float(settings.get("timeout_seconds") or 600), max_retries=int(settings.get("retries", RETRIES)), **more)


def _asked(provider: LlmProviderRow, key: str, ask):
    """Runs [ask] with the service's own library; a failure says what to do."""
    lib, client = _client(provider, key)
    name = SERVICES[provider.kind].name
    cloud = provider.kind == "geminiCloud"
    try:
        with client:
            return ask(client)
    except (lib.AuthenticationError, lib.PermissionDeniedError) as e:
        raise RuntimeError(_refusal(provider, e.status_code, _reason(e.response, key))) from None
    except lib.NotFoundError as e:
        said = _quoted(_reason(e.response, key))
        if cloud:
            raise RuntimeError(f"Google Cloud doesn't know the model '{provider.model}' in this region.{said} Check its name, or use the region global.") from None
        raise RuntimeError(f"{name} doesn't know the model '{provider.model}', or not for this key.{said} Choose another one from the list.") from None
    except lib.RateLimitError as e:
        raise RuntimeError(_limit(provider, _reason(e.response, key, 2000))) from None
    except lib.APIStatusError as e:
        said = _reason(e.response, key)
        if _BAD_KEY.search(said):
            raise RuntimeError(_refusal(provider, e.status_code, said)) from None
        raise RuntimeError(f"{name} answered {e.status_code}: {said or 'no reason given'}") from None
    except lib.APITimeoutError:
        raise RuntimeError(f"{name} didn't answer in time. Raise the timeout in Settings → AI model, or ask for less at once.") from None
    except lib.APIConnectionError as e:
        raise RuntimeError(f"Couldn't reach {name}. {_no_way('aiplatform.googleapis.com' if cloud else SERVICES[provider.kind].url, e)}") from None
    except lib.APIError as e:
        raise RuntimeError(f"{name} stopped with an error: {str(e.message).replace(key, '…')[:300]}") from None


def _gemini(client, provider, messages, most) -> tuple[str, bool, int, int]:
    import openai

    try:
        return _gemini_asked(client, provider, messages, {"max_tokens": most, "reasoning_effort": _effort(provider)})
    except openai.BadRequestError as e:
        # Not every Gemini knows these two, or as much room; none needs them.
        if not re.search(r"reasoning|thinking|max_?(output_?)?tokens|maxOutputTokens", _reason(e.response, ""), re.IGNORECASE):
            raise
        return _gemini_asked(client, provider, messages, {})


def _gemini_asked(client, provider, messages, options: dict) -> tuple[str, bool, int, int]:
    text, refused, size = "", False, None
    model = provider.model if provider.kind == "gemini" or "/" in provider.model else f"google/{provider.model}"
    for chunk in client.chat.completions.create(model=model, messages=messages, **options, stream=True, stream_options={"include_usage": True}):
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
    key = key.strip()  # a copied key often brings a space or a new line
    most = int((provider.settings_json or {}).get("max_output_tokens") or 32000)
    text, refused, read, written = _asked(provider, key, lambda c: _ASK[provider.kind](c, provider, _clean(messages), most))
    if refused:
        raise RuntimeError(f"{SERVICES[provider.kind].name} refused to answer this request. Say it in other words, or use another model.")
    return text, {"prompt_tokens": read, "completion_tokens": written}


_OTHER_WORK = re.compile(r"embedding|image|imagen|nano-banana|veo|genie|sora|dall-e|lyria|tts|live|audio|realtime|transcribe|whisper|moderation|robotics|computer-use|deep-research|antigravity|^aqa$")


def can_chat(names: list[str]) -> list[str]:
    """Without the ones for sound, pictures and search, which can't make a screen."""
    return [n for n in names if not _OTHER_WORK.search(n)]


def newest_first(names: list[str]) -> list[str]:
    """Google's names, by version. The plain model of a version comes before its variants."""
    def place(name: str):
        version = re.match(r"gemini-(\d+)(?:\.(\d+))?", name)
        return not name.startswith("gemini"), -int(version[1]) if version else 0, -int(version[2] or 0) if version else 0, name

    return sorted(names, key=place)


def _google_models(provider: LlmProviderRow, key: str) -> list[str]:
    s = SERVICES[provider.kind]
    if provider.kind == "geminiCloud":
        _, headers = _cloud(provider, key)
        url, size = s.models.format(host=_host(_location(provider))), 100
    else:
        headers, url, size = {"x-goog-api-key": key}, s.models, None
    names, page = [], ""
    try:
        with httpx.Client(headers=headers, timeout=30, verify=_TLS) as client:
            for _ in range(20):
                # Gemini: the same call as Google's own example, GET /v1beta/models with only
                # the x-goog-api-key header; a page token is added only for the next page.
                extra = {} if provider.kind == "gemini" else {"pageSize": size}
                r = client.get(url, params={**extra, **({"pageToken": page} if page else {})})
                if r.status_code != 200:
                    said = _reason(r, key)
                    if r.status_code in (401, 403) or _BAD_KEY.search(said):
                        raise RuntimeError(_refusal(provider, r.status_code, said))
                    raise RuntimeError(f"{s.name} didn't send its list of models ({r.status_code}). {said}".strip())
                d = r.json()
                for m in d.get("models") or d.get("publisherModels") or []:
                    # The list of Google Cloud doesn't say; in the other one, nothing said is no way to ask it.
                    if provider.kind == "geminiCloud" or "generateContent" in m.get("supportedGenerationMethods", ()):
                        names.append(m["name"].rsplit("/", 1)[-1])
                if not (page := d.get("nextPageToken") or ""):
                    break
    except (httpx.HTTPError, ValueError) as e:
        raise RuntimeError(f"Couldn't reach {s.name}. {_no_way(httpx.URL(url).host, e)}") from None
    if provider.kind == "geminiCloud":  # its list also has the ones for other work
        names = [n for n in names if n.startswith("gemini")]
    return newest_first(list(dict.fromkeys(names)))


def _open(names: list[str], key: str) -> list[str]:
    """Google also lists models it has closed for new keys. Counting the tokens
    of a word tells which, and costs nothing."""
    def closed(name: str) -> bool:
        try:
            return client.post(f"{SERVICES['gemini'].models}/{name}:countTokens", json={"contents": [{"parts": [{"text": "Hi"}]}]}).status_code == 404
        except httpx.HTTPError:
            return False

    with httpx.Client(headers={"x-goog-api-key": key}, timeout=10, verify=_TLS) as client, ThreadPoolExecutor(8) as several:
        left = [n for n, gone in zip(names, several.map(closed, names), strict=True) if not gone]
    return left or names


def models(provider: LlmProviderRow, key: str) -> list[str]:
    """Every model of this key that can make a screen."""
    key = key.strip()
    _needs_key(provider, key)
    if SERVICES[provider.kind].models:
        names = can_chat(_google_models(provider, key))
        return _open(names, key) if provider.kind == "gemini" else names
    return can_chat([m.id for m in _asked(provider, key, lambda c: list(c.models.list()))])
