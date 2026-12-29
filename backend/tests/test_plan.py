"""Plan before building: the model summarises the request, the attached
screenshots and documents, and asks questions. Nothing is generated until
the owner approves."""

import json

import pytest
from sqlalchemy import select

from app.config import Settings
from app.models import LlmProviderRow, UsageEvent
from app.seed import run as seed
from app.services import intake
from app.services.llm_client import PLAN_SYSTEM, READ_SYSTEM, SYSTEM, clean_plan, design_text, plan_text
from app.services.secrets import decrypt

from .conftest import bearer
from .test_studio import HTML_ANSWER, FakeLlm, _chat, _project, _provider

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


@pytest.mark.parametrize("settings_json, sent", [({}, False), ({"reasoning_effort": "high", "context_window": 8192}, True)])
def test_ollama_thinking_is_off_unless_asked_for(monkeypatch, settings_json, sent):
    import httpx
    from app.models import LlmProviderRow
    from app.services import llm_client

    seen = {}

    def post(url, json, **_):
        seen.update(json, url=url)
        return httpx.Response(200, json={"message": {"content": "ok"}, "prompt_eval_count": 7, "eval_count": 3})

    monkeypatch.setattr(httpx, "post", post)
    p = LlmProviderRow(name="q", kind="ollama", base_url="http://10.0.0.9/v1", model="qwen3.5:0.8b", settings_json=settings_json)
    messages = [{"role": "user", "content": [{"type": "text", "text": "hi"}, {"type": "image_url", "image_url": {"url": PNG}}]}]
    assert llm_client.complete(p, messages, 0.1) == ("ok", {"prompt_tokens": 7, "completion_tokens": 3})
    assert seen["think"] is sent and seen["url"] == "http://10.0.0.9/api/chat"
    # The context length goes with the request; through /v1 Ollama would keep 4096.
    assert seen["options"]["num_ctx"] == settings_json.get("context_window", 16384)
    assert seen["messages"] == [{"role": "user", "content": "hi", "images": [PNG.split(",")[1]]}]


def test_a_file_is_explained_part_by_part(client, session, admin_token, user_token):
    fake = client.app.state.llm = SeqLlm(["Login fields. - mobile", json.dumps(PLAN), json.dumps({"kind": "other", "reply": "It has two tabs."})])
    _vision(client, admin_token)
    chat, h = _chat(client, user_token)["id"], bearer(user_token)
    r = client.post("/api/read-part", json={"chat_id": chat, "title": "app.xlsx, tab Login", "text": "Field | Type", "images": [PNG]}, headers=h)
    assert r.json() == {"text": "Login fields. - mobile"}
    sent = fake.calls[0][1]["content"]
    assert "tab Login" in sent[0]["text"] and "Field | Type" in sent[0]["text"] and sent[1]["type"] == "image_url"
    assert client.get("/api/me/usage", headers=h).json()["day_used"] == 0

    found = [{"title": "Tab 1: Login", "text": "Login fields."}]
    files = [{"name": "app.xlsx", "mime": "x", "text": "Login fields.\n\nField | Type"}]
    r = client.post("/api/plan-ui", json={"chat_id": chat, "prompt": "Here is the file", "files": files, "findings": found}, headers=h).json()
    assert r["plan"]["findings"] == found
    r = client.post("/api/plan-ui", json={"chat_id": chat, "prompt": "How many tabs does it have?", "findings": found}, headers=h).json()
    assert r["plan"] is None and r["reply"] == f"**Tab 1: Login**\nLogin fields.\n\nIt has two tabs.\n\n{intake.NEXT_SCREEN}"
    assert "Field | Type" in str(fake.calls[2])  # it still knows the file


def test_only_a_few_pictures_go_in_one_request(client, admin_token, user_token):
    fake = client.app.state.llm = SeqLlm([json.dumps(PLAN)])
    _vision(client, admin_token)
    files = [{"name": f"{i}.png", "mime": "image/png", "data_url": f"{PNG[:-4]}{i}{i}{i}="} for i in range(5)]
    client.post("/api/plan-ui", json={"chat_id": _chat(client, user_token)["id"], "prompt": "Loan screen", "files": files}, headers=bearer(user_token))
    sent = fake.calls[0][1]["content"]
    assert sum(p["type"] == "image_url" for p in sent) == 3 and "5 pictures were attached" in sent[0]["text"]


def test_reads_pdf_pages(client, user_token):
    import base64
    import io

    from pypdf import PdfWriter

    out, w = io.BytesIO(), PdfWriter()
    w.add_blank_page(72, 72)
    w.write(out)
    url = "data:application/pdf;base64," + base64.b64encode(out.getvalue()).decode()
    assert client.post("/api/read-pdf", json={"data_url": url}, headers=bearer(user_token)).json() == {"pages": [""]}
    r = client.post("/api/read-pdf", json={"data_url": "data:application/pdf;base64,aGVsbG8="}, headers=bearer(user_token))
    assert r.status_code == 422 and "couldn't be read" in r.json()["detail"]


PROFILE = {
    "colors": [{"name": "primary", "hex": "#0A4D8C"}], "font_family": "Roboto",
    "type": [{"name": "title", "size": 16.0, "weight": 400}], "spacing": [8, 16], "radii": [12],
    "widgets": [{"name": "AppTextValue", "kind": "Widget", "uses": 9, "reuse": True}, {"name": "OldCard", "kind": "Card", "uses": 1, "reuse": False}],
}


def test_design_text_has_everything():
    assert design_text(PROFILE) == (
        "Colours (use only these): primary #0A4D8C\nFont: Roboto\nText sizes: title 16px\n"
        "Spacing scale: 8, 16 px\nCorner radius: 12 px\n"
        "Existing widgets to imitate: AppTextValue (Widget)\nDo not use: OldCard"
    )
    assert design_text({}) == design_text(None) == design_text({"font_family": "Roboto", "spacing": [8]}) == ""


def test_design_text_stays_short_enough_for_a_small_model():
    many = {"colors": [{"name": f"c{i}", "hex": "#000000"} for i in range(60)], "widgets": [{"name": f"W{i}", "kind": "Widget", "uses": i} for i in range(60)]}
    text = design_text(many)
    assert "c39 " in text and "c40 " not in text
    assert "W59 (" in text and "W20 (" in text and "W19 (" not in text  # the 40 most used


def test_plan_and_build_both_get_the_design(client, admin_token, user_token):
    fake = client.app.state.llm = SeqLlm([json.dumps(PLAN), HTML_ANSWER])
    _provider(client, admin_token)
    h, chat = bearer(user_token), _chat(client, user_token)["id"]
    client.put(f"/api/chats/{chat}/reference", json={"project_id": _project(client, user_token, PROFILE)}, headers=h)
    plan_id = _plan(client, user_token, chat).json()["message_id"]
    client.post("/api/generate-ui", json={"chat_id": chat, "prompt": "", "plan_message_id": plan_id}, headers=h)
    assert 'The screens must follow the reference "Demo App":\nColours' in str(fake.calls[0][1]["content"]).replace("\\n", "\n")
    assert all("Spacing scale: 8, 16 px" in str(call) for call in fake.calls) and len(fake.calls) == 2


def test_a_new_plan_has_few_questions_and_says_what_it_assumed():
    data = {"summary": "x", "questions": [{"question": f"q{i}"} for i in range(6)], "assumptions": ["Mobile first", "", None, "Sample data", "y" * 300, *"abcdef"]}
    plan = clean_plan(data)
    assert [q["question"] for q in plan["questions"]] == ["q0", "q1", "q2"]
    assert plan["assumptions"] == ["Mobile first", "Sample data", "y" * 200, "a", "b", "c"]
    assert clean_plan({"assumptions": "Mobile first"})["assumptions"] == ["Mobile first"]
    assert clean_plan({})["assumptions"] == []
    assert "Assumptions: Mobile first; Sample data" in plan_text({"assumptions": ["Mobile first", "Sample data"]})
    assert "Ask 0 to 3 questions." in PLAN_SYSTEM and "3 to 6" not in PLAN_SYSTEM


def test_an_old_plan_keeps_all_its_answers():
    old = {"summary": "x", "questions": [{"question": f"q{i}"} for i in range(6)], "answers": [f"a{i}" for i in range(6)]}
    assert "q5 → a5" in plan_text(old)


def test_the_model_is_told_to_leave_out_what_is_crossed_out():
    for prompt in (READ_SYSTEM, PLAN_SYSTEM, SYSTEM):
        assert "crossed out in a picture" in prompt
