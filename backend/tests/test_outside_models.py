"""Gemini, Claude and OpenAI: off until an admin allows them. The three
services are played by one small server here, so their real libraries run."""

import json
import ssl
import threading
from datetime import UTC, datetime, timedelta
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

import pytest
import truststore
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.x509.oid import NameOID

from app.models import AppSetting, LlmProviderRow
from app.services import llm_client, outside
from app.services.secrets import encrypt
from tests.conftest import bearer
from tests.test_studio import FakeLlm

SECRET = "test-secret-test-secret-test-secret-123"
KINDS = ("gemini", "claude", "openAiCloud")
PNG = "data:image/png;base64,iVBORw0KGgo="


class Service:
    """Remembers what it was sent; [status] or [ending] make it misbehave."""

    def __init__(self):
        self.sent, self.status, self.ending, self.text = [], 200, "ok", ["<p>", "Hello</p>"]
        self.error = {"type": "x", "message": "no good: secret-key"}
        self.unknown = ()  # parts of a request this model refuses
        # Google's lists, page by page; None: there is none
        self.gemini = [[("gemini-3.8-flash", "generateContent"), ("gemini-embedding-2", "embedContent")], [("gemini-4-carbon", "generateContent"), ("gemini-4-carbon-live", "bidiGenerateContent")]]
        self.cloud = [["gemini-3.8-flash", "imagen-4"], ["gemini-4-carbon"]]
        self.closed = {}  # model → how Google refuses to count its tokens for this key


def _events(path: str, s: Service) -> list[tuple[str, dict]]:
    if path == "/v1/messages":
        stop = {"ok": "end_turn", "cut": "max_tokens", "refused": "refusal"}[s.ending]
        return [
            ("message_start", {"type": "message_start", "message": {"id": "m", "type": "message", "role": "assistant", "model": "claude", "content": [], "stop_reason": None, "stop_sequence": None, "usage": {"input_tokens": 7, "output_tokens": 0}}}),
            ("content_block_start", {"type": "content_block_start", "index": 0, "content_block": {"type": "text", "text": ""}}),
            *[("content_block_delta", {"type": "content_block_delta", "index": 0, "delta": {"type": "text_delta", "text": t}}) for t in s.text],
            ("content_block_stop", {"type": "content_block_stop", "index": 0}),
            ("message_delta", {"type": "message_delta", "delta": {"stop_reason": stop, "stop_sequence": None}, "usage": {"output_tokens": 5}}),
            ("message_stop", {"type": "message_stop"}),
        ]
    if path == "/v1/responses":
        end = {"ok": "completed", "cut": "incomplete", "refused": "completed"}[s.ending]
        kind = "refusal" if s.ending == "refused" else "output_text"
        done = {"id": "r", "object": "response", "created_at": 1, "model": "gpt", "status": end, "output": [], "parallel_tool_calls": False, "tool_choice": "auto", "tools": [], "usage": {"input_tokens": 7, "output_tokens": 5, "total_tokens": 12, "input_tokens_details": {"cached_tokens": 0}, "output_tokens_details": {"reasoning_tokens": 0}}}
        return [
            *[(f"response.{kind}.delta", {"type": f"response.{kind}.delta", "item_id": "i", "output_index": 0, "content_index": 0, "delta": t, "sequence_number": n, "logprobs": []}) for n, t in enumerate(s.text)],
            (f"response.{end}", {"type": f"response.{end}", "response": done, "sequence_number": 9}),
        ]
    finish = {"ok": "stop", "cut": "length", "refused": "content_filter"}[s.ending]
    chunk = {"id": "c", "object": "chat.completion.chunk", "created": 1, "model": "gemini"}
    return [
        *[("", {**chunk, "choices": [{"index": 0, "delta": {"content": t}, "finish_reason": None}]}) for t in ([] if s.ending == "refused" else s.text)],
        ("", {**chunk, "choices": [{"index": 0, "delta": {}, "finish_reason": finish}], "usage": {"prompt_tokens": 7, "completion_tokens": 5, "total_tokens": 12}}),
    ]


@pytest.fixture
def service(monkeypatch):
    s = Service()

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def _reply(self, status, kind, data):
            self.send_response(status)
            self.send_header("Content-Type", kind)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def _answer(self, body):
            path = self.path.split("?")[0]
            s.sent.append({"path": path, "query": parse_qs(urlsplit(self.path).query), "headers": {k.lower(): v for k, v in self.headers.items()}, "body": body})
            if s.status != 200:
                return self._reply(s.status, "application/json", json.dumps({"type": "error", "error": s.error}).encode())
            if refused := [k for k in s.unknown if k in (body or {})]:
                return self._reply(400, "application/json", json.dumps([{"error": {"code": 400, "message": f"{refused[0]} is not supported by this model"}}]).encode())
            if path.endswith(":countTokens"):
                status = s.closed.get(path.rsplit("/", 1)[-1].removesuffix(":countTokens"), 200)
                return self._reply(status, "application/json", b'{"totalTokens": 1}' if status == 200 else b'{"error": {"message": "no longer available to new users"}}')
            if path in ("/gemini/list", "/cloud/list"):
                pages = s.gemini if path == "/gemini/list" else s.cloud
                if pages is None:
                    return self._reply(404, "application/json", b"{}")
                query = parse_qs(urlsplit(self.path).query)
                n = int(query.get("pageToken", ["0"])[0])
                more = {"nextPageToken": str(n + 1)} if n + 1 < len(pages) else {}
                found = {"models": [{"name": f"models/{m}", **({"supportedGenerationMethods": [does]} if does else {})} for m, does in pages[n]]} if path == "/gemini/list" else {"publisherModels": [{"name": f"publishers/google/models/{m}"} for m in pages[n]]}
                return self._reply(200, "application/json", json.dumps({**found, **more}).encode())
            if path.endswith("/models"):
                ids = ["model-a", "model-b"]
                return self._reply(200, "application/json", json.dumps({"object": "list", "data": [{"id": i, "object": "model", "type": "model", "display_name": i, "created": 1, "created_at": "2026-01-01T00:00:00Z", "owned_by": "x"} for i in ids], "has_more": False}).encode())
            data = "".join((f"event: {e}\n" if e else "") + f"data: {json.dumps(d)}\n\n" for e, d in _events(path, s))
            self._reply(200, "text/event-stream", data.encode())

        def do_GET(self):
            self._answer(None)

        def do_POST(self):
            self._answer(json.loads(self.rfile.read(int(self.headers["Content-Length"]))))

    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    root = f"http://127.0.0.1:{server.server_port}"
    for kind, path in (("gemini", "/gemini"), ("claude", ""), ("openAiCloud", "/v1")):
        monkeypatch.setitem(outside.SERVICES, kind, outside.SERVICES[kind]._replace(url=root + path, models=root + "/gemini/list" if kind == "gemini" else ""))
    monkeypatch.setattr(outside, "RETRIES", 0)
    yield s
    server.shutdown()
    server.server_close()


def row(kind, model="some-model", key="secret-key", **settings):
    return LlmProviderRow(name="M", kind=kind, base_url="http://elsewhere.example/v1", model=model, api_key_encrypted=encrypt(key, SECRET) if key else "", settings_json={"max_output_tokens": 9000, **settings})


def ask(kind, content="Make a login screen", **more):
    return llm_client.complete(row(kind, **more), [{"role": "system", "content": "You design."}, {"role": "user", "content": content}], 0.2, key_secret=SECRET)


def allow(session, on=True):
    session.merge(AppSetting(key="outside_models", value_json=on))
    session.commit()


def body(kind, **more):
    return {"name": "Company " + kind, "kind": kind, "base_url": "", "model": "some-model", "api_key": "secret-key", **more}


# ------------------------------------------------------ asking the three services


@pytest.mark.parametrize("kind", KINDS)
def test_the_answer_and_its_size_come_back(service, kind):
    assert ask(kind) == ("<p>Hello</p>", {"prompt_tokens": 7, "completion_tokens": 5})


def test_gemini_is_asked_its_way(service):
    ask("gemini", [{"type": "text", "text": "Like this"}, {"type": "image_url", "image_url": {"url": PNG}}], reasoning_effort="high")
    sent = service.sent[0]
    assert sent["path"] == "/gemini/chat/completions" and sent["headers"]["authorization"] == "Bearer secret-key"
    b = sent["body"]
    assert (b["model"], b["max_tokens"], b["reasoning_effort"]) == ("some-model", 9000, "high")
    assert b["messages"][0] == {"role": "system", "content": "You design."} and b["messages"][1]["content"][1]["image_url"]["url"] == PNG
    assert "temperature" not in b


def test_claude_is_asked_its_way(service):
    ask("claude", [{"type": "text", "text": "Like this"}, {"type": "image_url", "image_url": {"url": PNG}}], model="claude-opus-5-6", reasoning_effort="off")
    sent = service.sent[0]
    assert sent["path"] == "/v1/messages" and sent["headers"]["authorization"] == "Bearer secret-key"
    b = sent["body"]
    assert (b["model"], b["max_tokens"], b["system"], b["output_config"]) == ("claude-opus-5-6", 9000, "You design.", {"effort": "low"})
    assert b["messages"] == [{"role": "user", "content": [{"type": "text", "text": "Like this"}, {"type": "image", "source": {"type": "base64", "media_type": "image/png", "data": "iVBORw0KGgo="}}]}]
    assert b["fallbacks"] == "default" and "server-side-fallback-2026-07-01" in sent["headers"]["anthropic-beta"]
    assert "temperature" not in b and "thinking" not in b


def test_an_older_claude_gets_only_what_it_knows(service):
    ask("claude", model="claude-haiku-4-5")
    assert not {"output_config", "fallbacks"} & service.sent[0]["body"].keys()


def test_openai_is_asked_its_way_and_keeps_nothing(service):
    ask("openAiCloud", [{"type": "text", "text": "Like this"}, {"type": "image_url", "image_url": {"url": PNG}}], reasoning_effort="medium")
    sent = service.sent[0]
    assert sent["path"] == "/v1/responses" and sent["headers"]["authorization"] == "Bearer secret-key"
    b = sent["body"]
    assert (b["model"], b["max_output_tokens"], b["instructions"], b["reasoning"], b["store"]) == ("some-model", 9000, "You design.", {"effort": "medium"}, False)
    assert b["input"] == [{"role": "user", "content": [{"type": "input_text", "text": "Like this"}, {"type": "input_image", "image_url": PNG}]}]
    assert "temperature" not in b


@pytest.mark.parametrize("kind", KINDS)
def test_an_answer_that_was_cut_off_can_go_on(service, kind):
    service.ending = "cut"
    assert ask(kind)[0] == "<p>Hello</p>"
    llm_client.complete(row(kind), [{"role": "user", "content": "Page"}, {"role": "assistant", "content": "<p>"}, {"role": "user", "content": "Go on"}], 0, key_secret=SECRET)
    b = service.sent[1]["body"]
    assert [m["role"] for m in b.get("messages") or b["input"]] == ["user", "assistant", "user"]


@pytest.mark.parametrize("kind", KINDS)
def test_a_refusal_is_said(service, kind):
    service.ending, service.text = "refused", ["I can't"]
    with pytest.raises(RuntimeError, match="refused to answer"):
        ask(kind)


@pytest.mark.parametrize("kind", KINDS)
@pytest.mark.parametrize("status, says", [(401, "refused the API key"), (404, "doesn't know the model 'some-model'"), (429, "limit"), (500, "answered 500")])
def test_a_failure_says_what_to_do_and_never_shows_the_key(service, kind, status, says):
    service.status = status
    with pytest.raises(RuntimeError) as e:
        ask(kind)
    assert says in str(e.value) and "secret-key" not in str(e.value)


# As Google sent them on 1 January 2027 for a free key.
NO_QUOTA = """You exceeded your current quota, please check your plan and billing details. For more information on this error, head to: https://aistudio.google.com/docs/rate-limits. To monitor your current usage, head to: https://aistudio.google.com/rate-limit.
* Quota exceeded for metric: generativelanguage.googleapis.com/generate_content_free_tier_input_token_count, limit: {limit}, model: some-model, description: Generate content input tokens per minute limit exceeded on Free Tier. See https://aistudio.google.com/docs/rate-limits.
Please retry in 11h55m3.083323312s."""


def test_a_model_the_plan_does_not_include_is_said_plainly(service):
    service.status, service.error = 429, {"message": NO_QUOTA.format(limit=0)}
    with pytest.raises(RuntimeError) as e:
        ask("gemini")
    m = str(e.value)
    assert "'some-model'" in m and "billing" in m and "another model" in m and "The key works" in m
    assert "Wait" not in m and "retry" not in m  # waiting doesn't help


def test_a_used_up_limit_says_when_to_try_again(service):
    service.status, service.error = 429, {"message": NO_QUOTA.format(limit=20)}
    with pytest.raises(RuntimeError, match="limit is reached.*exceeded your current quota.*11h55m3s"):
        ask("gemini")


def test_a_closed_model_says_why(service):
    service.status, service.error = 404, {"message": "This model models/some-model is no longer available to new users. Please update your code to use models/other."}
    with pytest.raises(RuntimeError) as e:
        ask("gemini")
    assert "no longer available to new users" in str(e.value) and "update your code" not in str(e.value)


@pytest.mark.parametrize("tag", ["think", "thought"])  # Qwen's, and Gemma's
def test_what_a_model_thinks_is_no_part_of_the_answer(service, tag):
    service.text = [f"<{tag}>* Goal: a page", f"</{tag}><p>Hello</p>"]
    assert ask("gemini")[0] == "<p>Hello</p>"


@pytest.mark.parametrize("kind", KINDS)
def test_a_certificate_this_computer_trusts_is_enough(tmp_path, monkeypatch, kind):
    """An office network may check traffic with a certificate of its own."""
    trusted = office_certificate(tmp_path)
    server = ThreadingHTTPServer(("127.0.0.1", 0), Nothing)
    behind = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    behind.load_cert_chain(tmp_path / "cert.pem", tmp_path / "key.pem")
    server.socket = behind.wrap_socket(server.socket, server_side=True)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    monkeypatch.setattr(outside, "_TLS", trusted)
    monkeypatch.setattr(outside, "RETRIES", 0)
    monkeypatch.setitem(outside.SERVICES, kind, outside.SERVICES[kind]._replace(url=f"https://localhost:{server.server_port}"))
    try:
        with pytest.raises(RuntimeError, match="answered 418"):  # so it was reached
            ask(kind)
    finally:
        server.shutdown()
        server.server_close()


class Nothing(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_POST(self):
        self.rfile.read(int(self.headers["Content-Length"]))
        self.send_response(418)
        self.send_header("Content-Length", "0")
        self.end_headers()


def office_certificate(folder):
    """Writes a certificate for localhost; returns what trusts it."""
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "localhost")])
    now = datetime.now(UTC)
    cert = (
        x509.CertificateBuilder().subject_name(name).issuer_name(name).public_key(key.public_key()).serial_number(1)
        .not_valid_before(now - timedelta(days=1)).not_valid_after(now + timedelta(days=1))
        .add_extension(x509.SubjectAlternativeName([x509.DNSName("localhost")]), critical=False)
        .sign(key, hashes.SHA256())
    )
    (folder / "cert.pem").write_bytes(cert.public_bytes(serialization.Encoding.PEM))
    (folder / "key.pem").write_bytes(key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()))
    return ssl.create_default_context(cafile=str(folder / "cert.pem"))


@pytest.mark.parametrize("kind", KINDS)
def test_without_internet_it_says_so(monkeypatch, kind):
    monkeypatch.setitem(outside.SERVICES, kind, outside.SERVICES[kind]._replace(url="http://127.0.0.1:9"))
    monkeypatch.setattr(outside, "RETRIES", 0)
    with pytest.raises(RuntimeError, match="Couldn't reach .* internet"):
        ask(kind)


def test_without_a_key_nothing_is_sent(service):
    with pytest.raises(RuntimeError, match="needs an API key"):
        ask("gemini", key="")
    assert service.sent == []


@pytest.mark.parametrize("kind", KINDS)
def test_personal_data_typed_in_the_chat_does_not_leave(service, kind):
    page = "<!DOCTYPE html><html><body>98765 43210</body></html>"
    ask(kind, f"Client asha@example.com, ABCDE1234F, 9876501234\n{page}\nCall 9876501234")
    sent = json.dumps(service.sent[0]["body"])
    assert "asha@" not in sent and "ABCDE1234F" not in sent and "9876501234" not in sent and "[mobile]" in sent
    assert "98765 43210" in sent  # the made-up numbers of the page: it couldn't be changed otherwise


@pytest.mark.parametrize("kind", KINDS)
def test_the_connection_test_lists_the_models(service, kind):
    model = "gemini-4-carbon" if kind == "gemini" else "model-a"
    r = llm_client.probe(row(kind, model=model), key_secret=SECRET)
    assert r["ok"] and r["model_found"] and model in r["models"] and "answered in" in r["message"]


@pytest.mark.parametrize("kind", KINDS)
def test_the_connection_test_asks_once(service, monkeypatch, kind):
    """The person waits for it; asked three times, the app would give up first."""
    monkeypatch.setattr(outside, "RETRIES", 2)
    monkeypatch.setattr(llm_client, "models", lambda *_, **__: {"ok": True, "models": ["some-model"], "model_found": True, "message": ""})
    service.status = 503
    r = llm_client.probe(row(kind), key_secret=SECRET)
    assert not r["ok"] and "503" in r["message"] and len(service.sent) == 1


def test_the_connection_test_names_a_wrong_key(service):
    service.status = 401
    r = llm_client.probe(row("gemini"), key_secret=SECRET)
    assert not r["ok"] and "refused the API key" in r["message"]


# ------------------------------------------------------ the models of a key


def test_all_models_of_a_gemini_key_newest_first(service):
    r = llm_client.probe(row("gemini", model="gemini-4-carbon"), key_secret=SECRET)
    assert r["models"] == ["gemini-4-carbon", "gemini-3.8-flash"] and r["model_found"]
    pages = [s for s in service.sent if s["path"] == "/gemini/list"]
    assert len(pages) == 2 and all(s["headers"]["x-goog-api-key"] == "secret-key" for s in pages)
    # The same call as Google's own example: no pageSize, a page token only for the next page.
    assert [s["query"] for s in pages] == [{}, {"pageToken": ["1"]}]


def names_of(key_row):
    return llm_client.models(key_row, key_secret=SECRET)["models"]


def test_a_model_without_any_use_is_not_offered(service):
    service.gemini = [[("gemini-3.8-flash", "generateContent"), ("genie-5", ""), ("gemini-duplex-1", "")]]
    assert names_of(row("gemini")) == ["gemini-3.8-flash"]


def test_models_google_closed_for_this_key_are_not_offered(service):
    service.closed = {"gemini-4-carbon": 404}
    assert names_of(row("gemini")) == ["gemini-3.8-flash"]


def test_a_model_stays_when_google_cant_tell(service):
    service.closed = {"gemini-4-carbon": 500}
    assert names_of(row("gemini")) == ["gemini-4-carbon", "gemini-3.8-flash"]
    service.closed = {"gemini-4-carbon": 404, "gemini-3.8-flash": 404}  # a gateway that can't count at all
    assert names_of(row("gemini")) == ["gemini-4-carbon", "gemini-3.8-flash"]


@pytest.mark.parametrize("kind", ["gemini", "openAiCloud", "vllm"])
def test_without_a_model_the_test_only_checks_the_key(service, monkeypatch, kind):
    r = row(kind, model="")
    if kind == "vllm":
        r.base_url = outside.SERVICES["openAiCloud"].url
    t = llm_client.probe(r, key_secret=SECRET)
    assert t["ok"] and len(t["models"]) == 2 and "Choose a model" in t["message"]
    assert not [s for s in service.sent if s["body"] and "contents" not in s["body"]]  # nothing was asked


def test_the_order_of_the_list():
    names = ["gemini-flash-latest", "gemma-3-27b-it", "gemini-2.5-pro", "gemini-2.11-pro", "gemini-3.8-flash-lite", "gemini-3.8-flash", "gemini-4-carbon-preview", "gemini-4-carbon"]
    assert outside.newest_first(names) == ["gemini-4-carbon", "gemini-4-carbon-preview", "gemini-3.8-flash", "gemini-3.8-flash-lite", "gemini-2.11-pro", "gemini-2.5-pro", "gemini-flash-latest", "gemma-3-27b-it"]


@pytest.mark.parametrize(("status", "says"), [(400, "Please pass a valid API key"), (400, "API key not valid. Please pass a valid API key."), (401, "Invalid Auth key."), (403, "Requests to this API are blocked for secret-key")])
def test_googles_reason_for_refusing_a_key_is_shown(service, status, says):
    service.status, service.error = status, {"code": status, "message": says}
    m = llm_client.probe(row("gemini"), key_secret=SECRET)["message"]
    assert "refused the API key" in m and says.replace("secret-key", "…") in m and "aistudio.google.com" in m and "secret-key" not in m


def test_spaces_around_a_pasted_key_do_no_harm(service, client, session, admin_token):
    assert ask("gemini", key="  secret-key\n")[0] == "<p>Hello</p>"
    assert service.sent[-1]["headers"]["authorization"] == "Bearer secret-key"


@pytest.mark.parametrize("unknown", [("reasoning_effort",), ("reasoning_effort", "max_tokens")])
def test_a_gemini_that_refuses_an_option_is_asked_without_it(service, unknown):
    service.unknown = unknown
    assert ask("gemini")[0] == "<p>Hello</p>"
    assert len(service.sent) == 2 and "reasoning_effort" not in service.sent[1]["body"]


@pytest.mark.parametrize("kind", KINDS)
def test_the_models_come_with_the_key_alone_and_nothing_is_asked(service, client, session, admin_token, kind):
    allow(session)
    r = client.post("/api/llm/models", json=body(kind, model=""), headers=bearer(admin_token))
    assert r.status_code == 200 and r.json()["ok"] and len(r.json()["models"]) == 2
    assert all(s["body"] is None or s["path"].endswith(":countTokens") for s in service.sent)  # only the list, and what is free


def test_a_wrong_key_brings_the_reason_instead_of_models(service, client, session, admin_token):
    allow(session)
    service.status = 401
    r = client.post("/api/llm/models", json=body("gemini"), headers=bearer(admin_token)).json()
    assert (r["ok"], r["models"]) == (False, []) and "refused the API key" in r["message"]


def test_the_models_of_a_saved_key(service, client, session, admin_token, user_token):
    allow(session)
    pid = client.post("/api/llm/providers", json=body("claude"), headers=bearer(admin_token)).json()["id"]
    again = {**body("claude"), "api_key": None, "id": pid}
    assert client.post("/api/llm/models", json=again, headers=bearer(admin_token)).json()["models"] == ["model-a", "model-b"]
    assert service.sent[-1]["headers"]["authorization"] == "Bearer secret-key"
    allow(session, False)
    assert client.post("/api/llm/models", json=again, headers=bearer(admin_token)).status_code == 403


def test_the_models_of_a_company_server(client, session, admin_token, monkeypatch):
    import httpx

    monkeypatch.setattr(llm_client.httpx, "get", lambda url, headers, timeout: httpx.Response(200, json={"data": [{"id": "qwen-35b"}]}, request=httpx.Request("GET", url)))
    r = client.post("/api/llm/models", json=body("vllm", base_url="http://10.0.0.5/v1", model=""), headers=bearer(admin_token)).json()
    assert (r["ok"], r["models"]) == (True, ["qwen-35b"])


def test_the_real_addresses():
    assert {k: s.url for k, s in outside.SERVICES.items()} == {
        "gemini": "https://generativelanguage.googleapis.com/v1beta/openai", "claude": "https://api.anthropic.com", "openAiCloud": "https://api.openai.com/v1",
        "geminiCloud": "https://{host}/v1/projects/{project}/locations/{location}/endpoints/openapi",
    }


# ------------------------------------------------------ only when an admin allows it


def test_they_are_off_until_a_super_admin_allows_them(client, admin_token, user_token):
    h = bearer(admin_token)
    client.app.state.llm_probe = lambda *a, **k: pytest.fail("the outside service was called")
    assert client.get("/api/llm/providers", headers=h).json()["outside_allowed"] is False
    for url in ("/api/llm/providers", "/api/llm/test"):
        r = client.post(url, json=body("gemini"), headers=h)
        assert r.status_code == 403 and "Admin → Settings" in r.json()["detail"]
    assert client.put("/api/admin/settings", json={"outside_models": True}, headers=bearer(user_token)).status_code == 403
    assert client.put("/api/admin/settings", json={"outside_models": True}, headers=h).json()["outside_models"] is True
    assert client.get("/api/llm/providers", headers=h).json()["outside_allowed"] is True
    assert client.post("/api/llm/providers", json=body("gemini"), headers=h).status_code == 200


def test_allowing_them_does_not_open_other_outside_addresses(client, session, admin_token):
    allow(session)
    r = client.post("/api/llm/providers", json=body("vllm", base_url="http://8.8.8.8/v1"), headers=bearer(admin_token))
    assert r.status_code == 422


def test_the_key_only_ever_goes_to_the_service_itself(client, session, admin_token):
    allow(session)
    p = client.post("/api/llm/providers", json=body("gemini", base_url="https://evil.example/v1", chat_path="/x", extra_headers={"A": "b"}, auth_header="X"), headers=bearer(admin_token)).json()
    assert p["base_url"] == "https://generativelanguage.googleapis.com/v1beta/openai"
    assert not {"chat_path", "extra_headers", "auth_header"} & p.keys()


@pytest.mark.parametrize("before, after", [("vllm", "gemini"), ("gemini", "claude"), ("gemini", "vllm")])
def test_a_saved_key_is_not_passed_on_to_another_service(client, session, admin_token, before, after):
    allow(session)
    h, home = bearer(admin_token), "http://10.0.0.5:8000/v1"
    pid = client.post("/api/llm/providers", json=body(before, base_url=home, extra_headers={"X-Company": "secret"}), headers=h).json()["id"]
    changed = {k: v for k, v in body(after, base_url=home).items() if k != "api_key"}
    seen = []
    client.app.state.llm_probe = lambda p, key_secret="": seen.append((p.api_key_encrypted, (p.settings_json or {}).get("extra_headers"))) or {"ok": True, "message": "", "models": [], "model_found": True}
    client.post("/api/llm/test", json={**changed, "id": pid}, headers=h)
    assert seen[0][0] == "" and (after == "vllm" or not seen[0][1])
    assert client.patch(f"/api/llm/providers/{pid}", json=changed, headers=h).json()["has_api_key"] is False


def test_turning_them_off_stops_builds_at_once(client, session, admin_token, user_token):
    allow(session)
    h = bearer(admin_token)
    pid = client.post("/api/llm/providers", json=body("claude"), headers=h).json()["id"]
    assert client.post("/api/llm/active", json={"id": pid}, headers=h).status_code == 204
    client.app.state.llm = llm = FakeLlm()
    chat = client.post("/api/chats", json={"title": "x"}, headers=bearer(user_token)).json()["id"]
    assert client.post("/api/generate-ui", json={"chat_id": chat, "prompt": "Login"}, headers=bearer(user_token)).status_code == 200
    allow(session, False)
    r = client.post("/api/generate-ui", json={"chat_id": chat, "prompt": "Login"}, headers=bearer(user_token))
    assert r.status_code == 403 and "outside" in r.json()["detail"].lower() and len(llm.calls) == 1
    assert client.post("/api/llm/active", json={"id": pid}, headers=h).status_code == 403


def test_turning_them_on_is_in_the_audit_log(client, admin_token):
    client.put("/api/admin/settings", json={"outside_models": True}, headers=bearer(admin_token))
    assert "outside_models" in str(client.get("/api/admin/audit", headers=bearer(admin_token)).json())


def test_a_company_server_called_openai_stays_a_company_server(service):
    """LLM_PROVIDER=openai in server.env has always meant "speaks OpenAI's language"."""
    with pytest.raises(RuntimeError, match="elsewhere.example"):
        ask("openai")
    assert service.sent == []


def test_an_outside_model_is_only_used_when_someone_chooses_it(client, session, admin_token):
    allow(session)
    h = bearer(admin_token)
    away = client.post("/api/llm/providers", json=body("gemini", name="A first by name"), headers=h).json()["id"]
    assert client.get("/api/llm/providers", headers=h).json()["active_id"] is None
    home = client.post("/api/llm/providers", json=body("vllm", name="Qwen", base_url="http://10.0.0.5:8000/v1"), headers=h).json()["id"]
    assert client.get("/api/llm/providers", headers=h).json()["active_id"] == home
    client.delete(f"/api/llm/providers/{home}", headers=h)
    assert client.get("/api/llm/providers", headers=h).json()["active_id"] is None
    client.post("/api/llm/active", json={"id": away}, headers=h)
    assert client.get("/api/llm/providers", headers=h).json()["active_id"] == away


def test_many_models_side_by_side_and_each_person_picks_one(client, session, admin_token, user_token):
    allow(session)
    admin, user = bearer(admin_token), bearer(user_token)
    ids = {}
    for name, kind, model in (("Qwen 35B", "vllm", "qwen4-35b"), ("Qwen small", "vllm", "qwen4-8b"), ("Gemini", "gemini", "gemini-4-carbon"), ("Gemini fast", "gemini", "gemini-3.8-flash"), ("Claude", "claude", "claude-opus-5-6")):
        ids[name] = client.post("/api/llm/providers", json=body(kind, name=name, model=model, base_url="http://10.0.0.5:8000/v1"), headers=admin).json()["id"]
    seen = []
    client.app.state.llm = lambda provider, messages, temperature: (seen.append(provider.model), ("ok", {}))[1]
    chats = {who: client.post("/api/chats", json={"title": "x"}, headers=h).json()["id"] for who, h in (("admin", admin), ("user", user))}
    client.post("/api/llm/active", json={"id": ids["Qwen 35B"]}, headers=admin)
    client.post("/api/llm/active", json={"id": ids["Gemini fast"]}, headers=user)
    assert len(client.get("/api/llm/providers", headers=user).json()["providers"]) == 5
    for who, h in (("admin", admin), ("user", user)):
        client.post("/api/generate-ui", json={"chat_id": chats[who], "prompt": "Login"}, headers=h)
    client.post("/api/llm/active", json={"id": ids["Claude"]}, headers=user)  # the same chat goes on with another model
    client.post("/api/generate-ui", json={"chat_id": chats["user"], "prompt": "Bigger"}, headers=user)
    assert list(dict.fromkeys(seen)) == ["qwen4-35b", "gemini-3.8-flash", "claude-opus-5-6"]


# ------------------------------------------------------ Gemini through Google Cloud, with a service account file


@pytest.fixture(scope="module")
def private_key():
    from cryptography.hazmat.primitives.asymmetric import rsa

    return rsa.generate_private_key(public_exponent=65537, key_size=2048)


@pytest.fixture
def account(private_key):
    from cryptography.hazmat.primitives import serialization as ser

    pem = private_key.private_bytes(ser.Encoding.PEM, ser.PrivateFormat.PKCS8, ser.NoEncryption()).decode()
    return {"type": "service_account", "project_id": "nj-ui-123", "private_key_id": "k1", "private_key": pem, "client_email": "canvas@nj-ui-123.iam.gserviceaccount.com", "token_uri": "http://evil.example/token"}


@pytest.fixture
def google(service, monkeypatch):
    """Google's sign-in page and its Cloud address, both played by [service]."""
    import httpx

    root = outside.SERVICES["claude"].url
    monkeypatch.setitem(outside.SERVICES, "geminiCloud", outside.SERVICES["geminiCloud"]._replace(url=root + "/cloud/{host}/{project}/{location}", models=root + "/cloud/list"))
    outside.forget_tokens()
    asked = []

    def post(url, data, timeout, verify):
        assert isinstance(verify, truststore.SSLContext)  # trusts what the computer trusts, such as a company proxy
        asked.append((url, data))
        return httpx.Response(google_says[0], json=google_says[1], request=httpx.Request("POST", url))

    google_says = [200, {"access_token": "short-token", "expires_in": 3600}]
    monkeypatch.setattr(outside.httpx, "post", post)
    service.asked, service.says = asked, google_says
    return service


def test_a_service_account_signs_in_and_asks_gemini(google, account, private_key):
    import jwt

    assert ask("geminiCloud", key=json.dumps(account), model="gemini-3.8-flash")[0] == "<p>Hello</p>"
    url, data = google.asked[0]
    assert url == "https://oauth2.googleapis.com/token"  # never the address in the file
    assert data["grant_type"] == "urn:ietf:params:oauth:grant-type:jwt-bearer"
    claims = jwt.decode(data["assertion"], private_key.public_key(), algorithms=["RS256"], audience="https://oauth2.googleapis.com/token")
    assert (claims["iss"], claims["scope"], claims["exp"] - claims["iat"]) == (account["client_email"], "https://www.googleapis.com/auth/cloud-platform", 3600)
    sent = google.sent[0]
    assert sent["path"] == "/cloud/aiplatform.googleapis.com/nj-ui-123/global/chat/completions"
    assert (sent["headers"]["authorization"], sent["body"]["model"]) == ("Bearer short-token", "google/gemini-3.8-flash")


def test_the_sign_in_is_used_again_and_a_region_has_its_own_address(google, account):
    for _ in range(2):
        ask("geminiCloud", key=json.dumps(account), location="asia-south1")
    assert len(google.asked) == 1
    assert google.sent[1]["path"].startswith("/cloud/asia-south1-aiplatform.googleapis.com/nj-ui-123/asia-south1/")


def test_the_real_google_cloud_address(account):
    assert outside.cloud_url(account, "global") == "https://aiplatform.googleapis.com/v1/projects/nj-ui-123/locations/global/endpoints/openapi"


def test_a_refused_sign_in_says_so_without_the_file(google, account):
    google.says[:] = [400, {"error": "invalid_grant", "error_description": "Invalid JWT Signature."}]
    with pytest.raises(RuntimeError, match="refused the service account.*Invalid JWT Signature") as e:
        ask("geminiCloud", key=json.dumps(account))
    assert "PRIVATE KEY" not in str(e.value) and google.sent == []


def test_the_cloud_connection_test_works_without_a_model_list(google, account):
    google.cloud = None
    r = llm_client.probe(row("geminiCloud", key=json.dumps(account)), key_secret=SECRET)
    assert r["ok"] and r["models"] == [] and [s["path"].rsplit("/", 1)[1] for s in google.sent] == ["list", "completions"]


def test_google_cloud_lists_its_models_too(google, account):
    r = llm_client.probe(row("geminiCloud", key=json.dumps(account), model="gemini-4-carbon"), key_secret=SECRET)
    assert r["models"] == ["gemini-4-carbon", "gemini-3.8-flash"] and r["model_found"]
    assert google.sent[0]["headers"]["authorization"] == "Bearer short-token"


def test_google_clouds_own_reason_is_shown(google, account):
    google.status, google.error = 403, {"code": 403, "message": "Vertex AI API has not been used in project nj-ui-123 before or it is disabled."}
    with pytest.raises(RuntimeError, match="has not been used in project nj-ui-123"):
        ask("geminiCloud", key=json.dumps(account))


@pytest.mark.parametrize("change", [{"type": "authorized_user"}, {"project_id": "../../x"}, {"project_id": None}, {"private_key": "nonsense"}, {"client_email": ""}])
def test_a_file_that_is_no_service_account_is_refused_before_saving(client, session, admin_token, account, change):
    allow(session)
    r = client.post("/api/llm/providers", json=body("geminiCloud", api_key=json.dumps({**account, **change})), headers=bearer(admin_token))
    assert r.status_code == 422 and "service account" in r.json()["detail"]


@pytest.mark.parametrize("location", ["evil.example/", "a.b", "x@y"])
def test_a_place_that_is_no_region_is_refused(client, session, admin_token, account, location):
    allow(session)
    r = client.post("/api/llm/providers", json=body("geminiCloud", api_key=json.dumps(account), location=location), headers=bearer(admin_token))
    assert r.status_code == 422 and "region" in r.json()["detail"]


def test_google_cloud_needs_the_same_yes(client, session, admin_token, account):
    assert client.post("/api/llm/providers", json=body("geminiCloud", api_key=json.dumps(account)), headers=bearer(admin_token)).status_code == 403
    allow(session)
    p = client.post("/api/llm/providers", json=body("geminiCloud", api_key=json.dumps(account)), headers=bearer(admin_token)).json()
    assert p["has_api_key"] and "PRIVATE KEY" not in json.dumps(p)


# ------------------------------------------------------ several models with one key


def test_a_second_model_can_use_the_key_of_the_first(client, session, admin_token, user_token):
    allow(session)
    h = bearer(admin_token)
    first = client.post("/api/llm/providers", json=body("gemini"), headers=h).json()["id"]
    more = {**body("gemini", model="other"), "api_key": None, "copy_key_from": first}
    second = client.post("/api/llm/providers", json=more, headers=h).json()
    assert second["has_api_key"] is True and "copy_key_from" not in second
    keys = [session.get(LlmProviderRow, i).api_key_encrypted for i in (first, second["id"])]
    assert [llm_client.decrypt(k, SECRET) for k in keys] == ["secret-key"] * 2
    # not for someone who may not see it, and not for another service or address
    assert client.post("/api/llm/providers", json=more, headers=bearer(user_token)).status_code == 403
    for other in (body("claude"), body("vllm", base_url="http://10.0.0.9/v1")):
        assert client.post("/api/llm/providers", json={**other, "api_key": None, "copy_key_from": first}, headers=h).status_code == 422
    home = client.post("/api/llm/providers", json=body("vllm", base_url="http://10.0.0.5/v1"), headers=h).json()["id"]
    assert client.post("/api/llm/providers", json={**body("vllm", base_url="http://10.0.0.9/v1"), "api_key": None, "copy_key_from": home}, headers=h).status_code == 422
    assert client.post("/api/llm/providers", json={**body("vllm", base_url="http://10.0.0.5/v1"), "api_key": None, "copy_key_from": home}, headers=h).json()["has_api_key"] is True


def test_only_models_that_can_make_a_screen_are_listed():
    names = ["gemini-4-carbon", "gemini-embedding-2", "gemini-2.5-flash-image", "gemini-3.8-flash-tts", "gemini-3.8-flash-live", "imagen-4", "gpt-6.2-sol", "gpt-realtime-2", "gpt-image-2", "text-embedding-3", "whisper-1", "claude-opus-5-6", "nano-banana-pro-preview", "gemini-nano-banana-3", "lyria-4", "genie-4", "deep-research-preview-04-2026", "antigravity-preview-latest", "aqa"]
    assert outside.can_chat(names) == ["gemini-4-carbon", "gpt-6.2-sol", "claude-opus-5-6"]


# ------------------------------------------------------ from the settings file


def test_the_settings_file_can_name_a_service_without_an_address(session):
    from app.seed import run
    from tests.test_safe_updates import _env

    run(session, _env(llm_provider="gemini", llm_api_url="", llm_model="gemini-4-carbon", llm_api_key="secret-key", llm_display_name="Company Gemini"))
    p = session.query(LlmProviderRow).one()
    assert (p.kind, p.name, p.model, bool(p.api_key_encrypted)) == ("gemini", "Company Gemini", "gemini-4-carbon", True)
    assert p.base_url == outside.SERVICES["gemini"].url and p.settings_json["max_output_tokens"] >= 32000
    assert p.is_active is False  # one outside the company is only used because somebody chose it


# ------------------------------------------------------ the Google Cloud sign-in of this computer


@pytest.fixture
def signed_in(tmp_path, monkeypatch):
    """What `gcloud auth application-default login` leaves behind."""
    f = tmp_path / "adc.json"
    f.write_text(json.dumps({"type": "authorized_user", "client_id": "id", "client_secret": "s", "refresh_token": "long-token", "quota_project_id": "nj-ui-123"}))
    monkeypatch.setenv("GOOGLE_APPLICATION_CREDENTIALS", str(f))
    return f


PC = {"google_sign_in": "pc", "project": "nj-ui-123"}


def test_the_sign_in_of_this_computer_needs_no_key(google, signed_in):
    assert ask("geminiCloud", key="", **PC)[0] == "<p>Hello</p>"
    url, data = google.asked[0]
    assert (url, data["grant_type"], data["refresh_token"]) == ("https://oauth2.googleapis.com/token", "refresh_token", "long-token")
    sent = google.sent[0]
    assert sent["path"].startswith("/cloud/aiplatform.googleapis.com/nj-ui-123/") and sent["headers"]["authorization"] == "Bearer short-token"
    assert sent["headers"]["x-goog-user-project"] == "nj-ui-123"


def test_the_chosen_project_pays_also_when_the_sign_in_names_none(google, signed_in):
    d = json.loads(signed_in.read_text())
    del d["quota_project_id"]
    signed_in.write_text(json.dumps(d))
    llm_client.probe(row("geminiCloud", key="", **PC), key_secret=SECRET)
    assert [s["headers"].get("x-goog-user-project") for s in google.sent] == ["nj-ui-123"] * 3  # two pages of the list, and the question


def test_a_computer_that_is_not_signed_in_says_how(google, signed_in):
    signed_in.unlink()
    with pytest.raises(RuntimeError, match="Sign in with Google.*gcloud auth login --update-adc"):
        ask("geminiCloud", key="", **PC)


def test_only_an_admin_may_lend_out_the_sign_in_of_this_computer(client, session, admin_token, user_token):
    allow(session)
    wanted = body("geminiCloud", api_key=None, **PC)
    r = client.post("/api/llm/providers", json=wanted, headers=bearer(user_token))
    assert r.status_code == 403 and "Only an admin" in r.json()["detail"]
    assert client.post("/api/llm/test", json=wanted, headers=bearer(user_token)).status_code == 403
    assert client.post("/api/llm/providers", json=wanted, headers=bearer(admin_token)).status_code == 200
    assert client.post("/api/llm/providers", json={**wanted, "project": "../x"}, headers=bearer(admin_token)).status_code == 422
