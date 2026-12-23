"""Plan before building: the model summarises the request, the attached
screenshots and documents, and asks questions. Nothing is generated until
the owner approves."""

import json

import pytest
from sqlalchemy import select

from app.config import Settings
from app.models import LlmProviderRow, UsageEvent
from app.seed import run as seed
from app.services.secrets import decrypt

from .conftest import bearer
from .test_studio import HTML_ANSWER, FakeLlm, _chat, _provider

PNG = "data:image/png;base64,iVBORw0KGgo="
PLAN = {
    "summary": "A loan-against-funds form for partners.",
    "from_images": "Blue header, amount card, tenure chips, Continue button.",
    "screens": [{"name": "Loan form", "purpose": "Pick amount and tenure"}],
    "approach": "Single scrolling form with a sticky Continue button.",
    "questions": [
        {"question": "Which platform first?", "options": ["Mobile", "Web", "Both"]},
        {"question": "Show EMI live?", "options": ["Yes", "No"]},
    ],
}


class SeqLlm(FakeLlm):
    """Answers with each item of [answers] in turn."""

    def __init__(self, answers):
        super().__init__()
        self.answers = list(answers)

    def __call__(self, provider, messages, temperature):
        self.calls.append(messages)
        return self.answers.pop(0), {"prompt_tokens": 5, "completion_tokens": 9}


def _vision(client, admin_token):
    pid = _provider(client, admin_token)
    r = client.patch(f"/api/llm/providers/{pid}", json={"name": "Qwen VL", "kind": "vllm", "base_url": "http://qwen:8000/v1", "model": "qwen-vl", "vision": True}, headers=bearer(admin_token))
    assert r.status_code == 200, r.text
    return pid


def _plan(client, token, chat_id):
    files = [
        {"name": "screen.png", "mime": "image/png", "data_url": PNG},
        {"name": "srs.txt", "mime": "text/plain", "text": "S1 Loan form: amount, tenure, EMI."},
    ]
    return client.post("/api/plan-ui", json={"chat_id": chat_id, "prompt": "Build the loan screen", "files": files}, headers=bearer(token))


def test_plan_summarises_and_asks_without_building(client, session, admin_token, user_token):
    fake = SeqLlm([json.dumps(PLAN)])
    client.app.state.llm = fake
    _vision(client, admin_token)
    chat = _chat(client, user_token)

    r = _plan(client, user_token, chat["id"])
    assert r.status_code == 200, r.text
    plan = r.json()["plan"]
    assert plan["summary"] == PLAN["summary"]
    assert plan["questions"][0] == {"question": "Which platform first?", "options": ["Mobile", "Web", "Both"]}
    assert plan["status"] == "waiting"

    sent = fake.calls[0]
    assert "Do not design yet" in sent[0]["content"]
    parts = sent[1]["content"]
    assert any(p.get("type") == "image_url" for p in parts)  # the model saw the screenshot
    assert "S1 Loan form" in parts[0]["text"]  # and the document

    full = client.get(f"/api/chats/{chat['id']}", headers=bearer(user_token)).json()
    assert full["revisions"] == []
    assert [m["sender"] for m in full["messages"]] == ["user", "ai"]
    assert full["messages"][1]["plan"]["status"] == "waiting"
    assert session.scalar(select(UsageEvent.kind).where(UsageEvent.kind == "plan")) == "plan"


def test_plan_that_isnt_json_is_a_clear_error(client, admin_token, user_token):
    client.app.state.llm = SeqLlm(["Sure! Here is my plan in words."])
    _provider(client, admin_token)
    chat = _chat(client, user_token)
    r = _plan(client, user_token, chat["id"])
    assert r.status_code == 502
    assert r.json()["detail"] == "The model didn't send a plan. Try again, or describe the screen in other words."


def test_approving_builds_with_answers_and_the_original_files(client, admin_token, user_token):
    fake = SeqLlm([json.dumps(PLAN), HTML_ANSWER])
    client.app.state.llm = fake
    _vision(client, admin_token)
    chat = _chat(client, user_token)
    plan_id = _plan(client, user_token, chat["id"]).json()["message_id"]

    r = client.post("/api/generate-ui", json={"chat_id": chat["id"], "prompt": "", "plan_message_id": plan_id, "answers": ["Mobile", "Yes"]}, headers=bearer(user_token))
    assert r.status_code == 200, r.text
    assert r.json()["revision"]["id"] == "A"

    parts = fake.calls[1][1]["content"]
    text = parts[0]["text"]
    assert "Build the loan screen" in text
    assert "Which platform first? → Mobile" in text
    assert "Single scrolling form" in text
    assert "S1 Loan form" in text  # document from the planned message
    assert any(p.get("type") == "image_url" for p in parts)  # screenshot from storage

    msgs = client.get(f"/api/chats/{chat['id']}", headers=bearer(user_token)).json()["messages"]
    assert msgs[1]["plan"]["status"] == "approved"
    assert msgs[1]["plan"]["answers"] == ["Mobile", "Yes"]

    again = client.post("/api/generate-ui", json={"chat_id": chat["id"], "prompt": "", "plan_message_id": plan_id}, headers=bearer(user_token))
    assert again.status_code == 409
    assert again.json()["detail"] == "This plan was already built."


def test_someone_elses_plan_cant_be_approved(client, admin_token, user_token):
    client.app.state.llm = SeqLlm([json.dumps(PLAN)])
    _provider(client, admin_token)
    chat = _chat(client, user_token)
    plan_id = _plan(client, user_token, chat["id"]).json()["message_id"]
    other = _chat(client, admin_token)
    r = client.post("/api/generate-ui", json={"chat_id": other["id"], "prompt": "", "plan_message_id": plan_id}, headers=bearer(admin_token))
    assert r.status_code == 404


def test_default_model_comes_from_env_and_reads_images(session):
    settings = Settings(
        _env_file=None,  # don't pick up a developer's own backend/.env
        jwt_secret="x" * 40,
        llm_display_name="Qwen on NJ server",
        llm_provider="vllm",
        llm_api_url="http://10.0.0.5:8000/v1",
        llm_model="Qwen/Qwen2.5-VL-7B-Instruct",
        llm_api_key="sk-env",
    )
    seed(session, settings)
    p = session.scalar(select(LlmProviderRow))
    assert (p.name, p.kind, p.base_url, p.model, p.is_active) == ("Qwen on NJ server", "vllm", "http://10.0.0.5:8000/v1", "Qwen/Qwen2.5-VL-7B-Instruct", True)
    assert p.settings_json["vision"] is True
    assert p.settings_json["source"] == "env"
    assert decrypt(p.api_key_encrypted, settings.key_encryption_key or settings.jwt_secret) == "sk-env"

    # Changing the env file updates the same model on the next start.
    seed(session, settings.model_copy(update={"llm_model": "qwen3-vl", "llm_reads_images": False}))
    rows = session.scalars(select(LlmProviderRow)).all()
    assert len(rows) == 1
    assert rows[0].model == "qwen3-vl"
    assert rows[0].settings_json["vision"] is False


def test_no_env_model_means_none_is_created(session):
    seed(session, Settings(_env_file=None, jwt_secret="x" * 40))
    assert session.scalar(select(LlmProviderRow)) is None


@pytest.mark.parametrize("settings_json, sent", [({}, "none"), ({"reasoning_effort": "high"}, "high")])
def test_ollama_thinking_is_off_unless_asked_for(monkeypatch, settings_json, sent):
    import httpx
    from app.models import LlmProviderRow
    from app.services import llm_client

    seen = {}

    def post(url, json, **_):
        seen.update(json)
        return httpx.Response(200, json={"choices": [{"message": {"content": "ok"}}]})

    monkeypatch.setattr(httpx, "post", post)
    p = LlmProviderRow(name="q", kind="ollama", base_url="http://x/v1", model="qwen3.5:0.8b", settings_json=settings_json)
    assert llm_client.complete(p, [], 0.1)[0] == "ok"
    assert seen["reasoning_effort"] == sent
