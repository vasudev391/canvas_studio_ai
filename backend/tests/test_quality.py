"""The repeatable test of the real model, here with a stand-in for it."""

import json

import pytest

import quality_test as q
from tests.test_design_kit import KIT
from tests.test_plan import SeqLlm

CASE = q.Case("Login", "Login screen with a mobile number and an OTP.", screens=["login"], words=["mobile", "OTP", "Resend"])
PLAN = json.dumps({"kind": "ui", "summary": "Login", "sections": ["Mobile number"], "questions": [{"question": "Which logo?", "options": ["NJ", "None"]}], "screens": [{"name": "Login", "purpose": "Mobile and OTP", "from": "Login.txt"}]})
MODEL = {"name": "Qwen", "kind": "vllm", "base_url": "http://10.0.0.5:8000/v1", "model": "qwen-test", "api_key_encrypted": "", "settings_json": {}}


def page(body):
    return f"Done.\n```html\n<!DOCTYPE html><html><body style='color:#d42e30'>{body}</body></html>\n```"


def run(tmp_path, *answers, cases=(CASE,), **more):
    llm = SeqLlm(answers)
    return q.run(list(cases), MODEL, tmp_path, llm=llm, say=lambda *_: None, **more), llm


def test_a_good_answer_passes_and_the_screen_is_kept(tmp_path):
    result, llm = run(tmp_path, PLAN, page("Mobile OTP Resend"))
    case = result["cases"][0]
    assert case["checks"] == {"plan": True, "screens": True, "few questions": True, "built": True, "finished": True, "words": True}
    assert (result["model"], result["passed"], result["of"]) == ("qwen-test", 6, 6)
    assert "Login screen with a mobile number" in str(llm.calls[0])
    folder = tmp_path / result["folder"]
    assert "Resend" in (folder / "Login.html").read_text() and (folder / "report.md").exists() and (folder / "results.json").exists()
    assert folder.stat().st_mode & 0o077 == 0


def test_what_is_wrong_is_named(tmp_path):
    case = run(tmp_path, PLAN, page("Mobile"))[0]["cases"][0]
    assert not case["checks"]["words"] and case["missing"] == ["OTP", "Resend"]
    case = run(tmp_path, "nonsense", "nonsense", "nonsense")[0]["cases"][0]
    assert not case["checks"]["plan"] and not case["checks"]["built"] and case["error"]


def test_a_run_is_compared_with_the_last_one(tmp_path):
    run(tmp_path, PLAN, page("Mobile"))
    result, _ = run(tmp_path, PLAN, page("Mobile OTP Resend"))
    report = (tmp_path / result["folder"] / "report.md").read_text()
    assert "Last time: 5 of 6" in report and "better: words" in report


def test_with_a_reference_the_design_counts_too(tmp_path):
    result, llm = run(tmp_path, PLAN, page("Mobile OTP Resend"), reference=("NJ kit", KIT))
    assert result["cases"][0]["checks"]["design"] is False and result["cases"][0]["design"][0]["value"] == "#d42e30"
    assert "class='otp_field'" in str(llm.calls[1])


def test_own_files_need_no_expectations(tmp_path):
    (tmp_path / "in").mkdir()
    (tmp_path / "in" / "Loan form.txt").write_text("Loan form with amount")
    (tmp_path / "in" / "photo.png").write_bytes(b"x")
    cases = q.from_folder(tmp_path / "in")
    assert [(c.name, c.text, c.screens) for c in cases] == [("Loan form", "Loan form with amount", [])]
    (tmp_path / "none").mkdir()
    with pytest.raises(SystemExit, match="txt"):
        q.from_folder(tmp_path / "none")


def test_the_built_in_cases_are_complete():
    assert len(q.CASES) == 5 and len({c.name for c in q.CASES}) == 5
    assert all(c.text and c.screens and c.words for c in q.CASES)


def test_the_model_and_project_come_from_the_real_database_without_changing_it(client, session, admin_token, tmp_path):
    from tests.conftest import bearer
    from tests.test_studio import _provider

    _provider(client, admin_token)
    client.post("/api/projects", json={"name": "NJ kit", "profile": KIT}, headers=bearer(admin_token))
    model, reference = q.from_database(session, "nj KIT")
    assert (model["model"], model["base_url"]) == ("qwen3", "http://qwen:8000/v1") and reference == ("NJ kit", KIT)
    assert q.from_database(session, None)[1] is None
    with pytest.raises(SystemExit, match="NJ kit"):  # says which there are
        q.from_database(session, "other")


def test_an_outside_model_is_tested_only_when_the_app_allows_it(client, session, admin_token, tmp_path):
    from app.models import AppSetting, LlmProviderRow

    session.add(LlmProviderRow(name="Gemini", kind="gemini", base_url="", model="gemini-4-carbon", settings_json={}, is_active=True))
    session.commit()
    with pytest.raises(SystemExit, match="turned off"):
        q.from_database(session, None)
    session.merge(AppSetting(key="outside_models", value_json=True))
    session.commit()
    model, _ = q.from_database(session, None)
    result = q.run([CASE], model, tmp_path, llm=SeqLlm([PLAN, page("Mobile OTP Resend")]), say=lambda *_: None)
    assert (result["passed"], result["of"]) == (6, 6)
