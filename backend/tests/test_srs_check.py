"""After a build: which requirements of the attached files are in the screens."""

import json

import pytest

from app.models import LlmProviderRow, Message
from app.schemas.studio import FileIn
from app.services import running, srs_check

from .conftest import bearer
from .test_plan import SeqLlm
from .test_screens import FILES, PLAN, Room

SRS = """The user signs in with a mobile number and an OTP.
Show an error message when the PAN is wrong.
The dashboard lists the active loans."""
PAGE = """<!DOCTYPE html><html><head><style>.secret{color:red}</style></head><body>
<section data-screen="Login"><h1>Sign in</h1><input placeholder="Mobile number"><button onclick="ask()">Get OTP</button></section>
<script>const wrong = 'Enter a valid mobile number';</script></body></html>"""
OTP = {"text": "Sign in with a mobile number and an OTP", "status": "done", "screen": "Login", "proof": "Mobile number"}
PAN = {"text": "Show an error message when the PAN is wrong", "status": "missing", "screen": "Login", "proof": ""}
LOANS = {"text": "The dashboard lists the active loans", "status": "not made", "screen": "Dashboard", "proof": ""}


def answer(*items):
    return json.dumps({"requirements": list(items)})


@pytest.fixture()
def room(client, session, admin_token, user_token):
    r = Room(client, session, admin_token, user_token)
    p = r.plan({**PLAN, "files": [], "screens": PLAN["screens"][:1]}, files=[{"name": "Login.docx", "mime": "text/plain", "text": SRS}])
    assert r.build(p["message_id"], f"Built.\n```html\n{PAGE}\n```").status_code == 200
    return r


def check(room, *answers, **body):
    return room.post(f"chats/{room.id}/check-requirements", *answers, **body)


def test_says_what_is_in_the_screens_and_what_is_missing(room):
    r = check(room, answer(OTP, PAN, LOANS))
    assert r.status_code == 200, r.text
    assert r.json()["reply"].splitlines() == [
        "Requirement check of REV A: 1 of 2 done.",
        "✗ Show an error message when the PAN is wrong — Login",
        "✓ Sign in with a mobile number and an OTP — Login",
        "○ The dashboard lists the active loans — Dashboard",
    ]
    last = room.chat()["messages"][-1]
    assert last["text"] == r.json()["reply"] and last["id"] == r.json()["message_id"] and not last["error"]


def test_the_model_gets_the_file_and_the_page_without_its_looks(room):
    check(room, answer(OTP))
    sent = room.llm.calls[0][1]["content"]
    assert "when the PAN is wrong" in sent and 'data-screen="Login"' in sent and "Enter a valid mobile number" in sent
    assert ".secret" not in sent


def test_done_without_proof_on_the_page_is_not_believed(room):
    text = check(room, answer({**OTP, "proof": "Welcome back"}, {**PAN, "status": "done", "proof": ""})).json()["reply"]
    assert text.startswith("Requirement check of REV A: 0 of 2 done.")
    assert text.count("\n? ") == 2 and "✓" not in text


def test_a_requirement_that_is_in_no_file_is_left_out_and_said(room):
    text = check(room, answer(OTP, {"text": "Users pay with a credit card through Stripe", "status": "missing"})).json()["reply"]
    assert "Stripe" not in text and "1 of 1 done" in text
    assert "1 point the AI named is not in your files, so I left it out." in text


def test_it_does_not_use_up_a_generation(room):
    before = room.uses()
    check(room, answer(OTP))
    assert room.uses() == before


def test_an_answer_that_was_cut_off_still_gives_what_is_there(room):
    text = check(room, answer(OTP, PAN)[:-30]).json()["reply"]
    assert "1 of 1 done" in text and "may be more" in text


def test_no_list_is_an_error_and_nothing_is_saved(room):
    n = len(room.chat()["messages"])
    r = check(room, "I think it looks good!")
    assert r.status_code == 502 and "list" in r.json()["detail"]
    assert len(room.chat()["messages"]) == n


def test_needs_a_screen_and_a_file(client, session, admin_token, user_token):
    r = Room(client, session, admin_token, user_token)
    assert check(r).status_code == 409
    p = r.plan({**PLAN, "files": [], "screens": PLAN["screens"][:1]}, files=[])
    r.build(p["message_id"], f"Built.\n```html\n{PAGE}\n```")
    r = check(r)
    assert r.status_code == 409 and "Attach" in r.json()["detail"]


def test_only_my_own_chat(room, admin_token):
    assert room.client.post(f"/api/chats/{room.id}/check-requirements", json={}, headers=bearer(admin_token)).status_code == 404


def test_each_file_is_checked_and_named(client, session, admin_token, user_token):
    r = Room(client, session, admin_token, user_token)
    files = [{**FILES[0], "text": "The user signs in with an OTP."}, {**FILES[1], "text": "Show the monthly EMI."}]
    p = r.plan({**PLAN, "screens": PLAN["screens"][:1]}, files=files)
    r.build(p["message_id"], f"Built.\n```html\n{PAGE}\n```")
    text = check(r, answer({"text": "The user signs in with an OTP", "status": "done", "proof": "Get OTP"}), answer({"text": "Show the monthly EMI", "status": "missing"})).json()["reply"]
    assert len(r.llm.calls) == 2
    assert "✓ The user signs in with an OTP (Login.docx)" in text and "✗ Show the monthly EMI (Loan.docx)" in text


def test_when_one_file_fails_the_other_counts_and_it_is_said(client, session, admin_token, user_token):
    r = Room(client, session, admin_token, user_token)
    p = r.plan({**PLAN, "screens": PLAN["screens"][:1]}, files=[{**FILES[0], "text": "The user signs in with an OTP."}, FILES[1]])
    r.build(p["message_id"], f"Built.\n```html\n{PAGE}\n```")
    text = check(r, answer({"text": "The user signs in with an OTP", "status": "done", "proof": "Get OTP"}), "Sorry").json()["reply"]
    assert "1 of 1 done" in text and "couldn't check Loan.docx" in text


# ------------------------------------------------------------------ the parts


def test_a_long_file_is_read_in_parts_at_line_ends():
    text = "\n".join(f"Rule {i} of the loan form." for i in range(1000))
    parts = srs_check.parts(text, 6000)
    assert "".join(parts) == text and all(len(p) <= 6000 for p in parts) and all(p.startswith("Rule") for p in parts)
    assert "".join(srs_check.parts("x" * 9000, 4000)) == "x" * 9000


def test_the_ai_notes_on_a_file_are_not_requirements():
    assert srs_check.own_text("Notes on this file, part by part:\n[Tab 1]\nAbout loans\n\nThe file itself:\nShow the EMI.") == "Show the EMI."
    assert srs_check.own_text("Notes on this file, part by part:\n[Picture]\nA login wireframe") == "Notes on this file, part by part:\n[Picture]\nA login wireframe"


def test_proof_can_name_several_places_and_ignores_case():
    shown = srs_check.shown(PAGE)
    assert srs_check.on_page("mobile number, Get OTP", shown) and srs_check.on_page("GET otp", shown)
    assert not srs_check.on_page("secret", shown) and not srs_check.on_page("section", shown) and not srs_check.on_page(" ", shown)
    assert not srs_check.on_page("Mobile number, PAN", shown)


# What the small Qwen really answers.


def test_proof_written_as_html_counts_when_its_words_are_there():
    shown = srs_check.shown(PAGE)
    assert srs_check.on_page('<input placeholder="Mobile number"><button onclick="ask()"><span>Get OTP</span></button>', shown)
    assert not srs_check.on_page('<button class="x">Pay now</button>', shown) and not srs_check.on_page("<button></button>", shown)


def test_not_made_for_a_screen_that_is_there_means_missing(room):
    text = check(room, answer({**PAN, "status": "not made", "screen": "login screen"}, {**LOANS, "screen": "N/A"})).json()["reply"]
    assert "✗ Show an error message when the PAN is wrong — login screen" in text
    assert text.splitlines()[-1] == "○ The dashboard lists the active loans"
