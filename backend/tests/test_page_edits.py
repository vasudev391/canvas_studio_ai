"""Changing a page that is there already: the model sends only what changes, a
long answer is continued, and the app never says "done" when nothing changed."""

import json

import pytest

from app.models import LlmProviderRow
from app.routers.studio import _content
from app.schemas.studio import FileIn
from app.services import llm_client, page_edits

from .conftest import bearer
from .test_plan import PLAN, SeqLlm
from .test_studio import _chat, _provider

PAGE = """<!DOCTYPE html>
<html><head><style>
/* ===== Login ===== */
.btn { color: red; }
</style></head><body>
<section id="login">
  <h1>Login</h1>
  <button class="btn">Continue</button>
</section>
</body></html>"""
BUILT = f"Built it.\n```html\n{PAGE}\n```"


def edit(find, put):
    return f"<<<<<<< SEARCH\n{find}\n=======\n{put}\n>>>>>>> REPLACE\n"


GREEN = "Made it green.\n" + edit(".btn { color: red; }", ".btn { color: green; }")


# ---------------------------------------------------------------- the blocks


def test_only_the_named_place_changes():
    page, missed = page_edits.apply(PAGE, GREEN)
    assert page == PAGE.replace("color: red", "color: green") and missed == []


def test_several_blocks_and_adding_and_removing():
    answer = edit("  <h1>Login</h1>", "  <h1>Login</h1>\n  <p>Welcome</p>") + edit('  <button class="btn">Continue</button>', "")
    page, missed = page_edits.apply(PAGE, answer)
    assert missed == [] and "<h1>Login</h1>\n  <p>Welcome</p>" in page and "<button" not in page


def test_other_spaces_and_line_ends_still_match():
    page, missed = page_edits.apply(PAGE.replace("\n", "\r\n"), edit('<section id="login">\n<h1>Login</h1>', '<section id="login">\n<h1>Sign in</h1>'))
    assert missed == [] and "Sign in" in page


def test_a_place_that_is_not_there_or_not_unique_is_left_alone():
    page, missed = page_edits.apply(PAGE, edit("<h1>Dashboard</h1>", "<h1>X</h1>") + edit("section", "div") + edit("", "x"))
    assert page == PAGE and len(missed) == 3


def test_a_comment_with_equal_signs_does_not_split_a_block():
    page, missed = page_edits.apply(PAGE, edit("/* ===== Login ===== */", "/* ===== Sign in ===== */"))
    assert missed == [] and "/* ===== Sign in ===== */" in page


# -------------------------------------------------------- one answer, in parts


def test_an_answer_goes_on_where_it_stopped():
    assert page_edits.join("<p>one</p>\n<p>tw", "<p>two</p>\n</html>") == "<p>one</p>\n<p>two</p>\n</html>"
    assert page_edits.join("<p>one</p>\n", "```html\n<p>two</p>\n```") == "<p>one</p>\n<p>two</p>\n```"


def test_lines_said_twice_are_kept_once():
    first = "<div>\n<p>The first long paragraph</p>\n<p>The second long paragraph</p>\n"
    assert page_edits.join(first, "<p>The first long paragraph</p>\n<p>The second long paragraph</p>\n</div>") == first + "</div>"
    assert page_edits.join("<div><div>\n</div>\n", "</div>\n</html>") == "<div><div>\n</div>\n</div>\n</html>"  # not a repeat


# --------------------------------------------------------------- in the chat


@pytest.fixture
def studio(client, admin_token, user_token):
    """send(prompt, answers…) → the response, and what the model was sent."""
    pid = _provider(client, admin_token)
    chat = _chat(client, user_token)

    def send(prompt, *answers, path="/api/generate-ui", **body):
        fake = client.app.state.llm = SeqLlm(answers)
        r = client.post(path, json={"chat_id": chat["id"], "prompt": prompt, "provider_id": pid, **body}, headers=bearer(user_token))
        return r, fake.calls

    send.chat = lambda: client.get(f"/api/chats/{chat['id']}", headers=bearer(user_token)).json()
    return send


def test_a_change_keeps_the_rest_of_the_page(studio):
    studio("A login screen", BUILT)
    r, calls = studio("Make the button green", GREEN)
    assert r.json()["revision"]["html"] == PAGE.replace("color: red", "color: green")
    assert r.json()["reply"] == "Made it green."
    assert "<<<<<<< SEARCH" in calls[0][0]["content"] and "Return ONE complete HTML document" not in calls[0][0]["content"]


def test_the_model_may_still_send_the_whole_page(studio):
    studio("A login screen", BUILT)
    r, _ = studio("Start over with a dashboard", "New.\n```html\n<!DOCTYPE html><html><body>Dashboard</body></html>\n```")
    assert "Dashboard" in r.json()["revision"]["html"]


def test_a_change_after_a_change_knows_what_was_said(studio):
    studio("A login screen", BUILT)
    studio("Make the button green", GREEN)
    r, calls = studio("No, darker", "Darker.\n" + edit(".btn { color: green; }", ".btn { color: darkgreen; }"))
    sent = calls[0][1]["content"]
    assert "Make the button green" in sent and "color: green" in sent and sent.rstrip().endswith("No, darker")
    assert "darkgreen" in r.json()["revision"]["html"]


@pytest.mark.parametrize("useless", [BUILT, "I have updated the button to green.", GREEN.replace("color: red", "color: blue")])
def test_when_nothing_changed_it_asks_again(studio, useless):
    studio("A login screen", BUILT)
    r, calls = studio("Make the button green", useless, GREEN)
    assert len(calls) == 2 and "color: green" in r.json()["revision"]["html"]


def test_when_nothing_changed_twice_it_says_so(studio):
    studio("A login screen", BUILT)
    r, _ = studio("Make the button green", BUILT, BUILT)
    assert r.status_code == 502 and "didn't change" in r.json()["detail"]
    chat = studio.chat()
    assert len(chat["revisions"]) == 1 and chat["messages"][-1]["error"]


def test_a_part_that_found_no_place_is_asked_for_again_and_reported(studio):
    studio("A login screen", BUILT)
    lost = edit("<h1>Dashboard</h1>", "<h1>Home</h1>")
    r, calls = studio("Green button, new title", GREEN + lost, lost)
    assert len(calls) == 2 and "<h1>Dashboard</h1>" in str(calls[1])
    assert "color: green" in r.json()["revision"]["html"] and "1 part" in r.json()["reply"]


def test_a_question_is_still_an_answer(studio):
    studio("A login screen", BUILT)
    r, calls = studio("Change the button", "Which colour should the button have?")
    assert len(calls) == 1 and r.json() == {"reply": "Which colour should the button have?", "revision": None}


def test_a_long_answer_in_words_is_shown_whole(studio):
    long = "Why does this happen? " + "Because of the limit. " * 80 + "THE-END"
    r, _ = studio("Why did it fail?", long)
    assert r.json()["reply"].endswith("THE-END")


def test_a_cut_off_screen_is_finished_in_parts(studio):
    whole = BUILT
    a, b = whole.index("<section") + 5, whole.index("<button") + 8
    # Each part starts again at the line that was cut.
    parts = [whole[:a], whole[whole.rindex("\n", 0, a) + 1 : b], whole[whole.rindex("\n", 0, b) + 1 :]]
    r, calls = studio("A login screen", *parts)
    assert r.status_code == 200, r.text
    assert r.json()["revision"]["html"] == PAGE and len(calls) == 3
    assert [m["role"] for m in calls[1]] == ["system", "user", "assistant", "user"]


def test_cut_off_blocks_are_finished_too(studio):
    studio("A login screen", BUILT)
    at = GREEN.index("green; }") + 3
    r, _ = studio("Make the button green", GREEN[:at], GREEN[GREEN.rindex("\n", 0, at) + 1 :])
    assert "color: green" in r.json()["revision"]["html"]


def test_it_gives_up_when_the_end_never_comes(studio):
    start = "```html\n<!DOCTYPE html>\n<html><body>\n"
    r, calls = studio("A login screen", start, *[f"<p>Another long paragraph, number {i}</p>\n" for i in range(50)])
    assert r.status_code == 502 and "Max output tokens" in r.json()["detail"] and len(calls) < 12


# ------------------------------------------------------------- files that fit


def test_a_big_model_gets_big_files():
    big = LlmProviderRow(kind="vllm", settings_json={"context_window": 128000, "max_output_tokens": 16800})
    files = [FileIn(name=f"srs{i}.docx", text=f"START{i} " + "x" * 60000 + f" END{i}") for i in range(4)]
    sent = _content("Request", files, big)
    assert all(f"START{i}" in sent and f"END{i}" in sent for i in range(4))


def test_files_share_the_room_fairly():
    small = LlmProviderRow(kind="vllm", settings_json={"context_window": 32768, "max_output_tokens": 8192})
    files = [FileIn(name="big1", text="a" * 90000), FileIn(name="big2", text="b" * 90000), FileIn(name="small", text="c" * 2000)]
    sent = _content("Request", files, small)
    assert sent.count("c") >= 2000  # a short file always goes whole
    assert abs(sent.count("a" * 100) - sent.count("b" * 100)) < 5 and sent.count("b" * 100) > 50


def test_the_plan_says_when_a_file_does_not_fit(studio):
    files = [{"name": "srs.docx", "mime": "text/plain", "text": "word " * 40000}, {"name": "short.docx", "mime": "text/plain", "text": "Login"}]
    r, _ = studio("Build this", json.dumps(PLAN), path="/api/plan-ui", files=files[1:])
    assert not r.json()["plan"].get("findings")
    r, _ = studio("Build this", json.dumps(PLAN), path="/api/plan-ui", files=files)
    found = r.json()["plan"]["findings"][-1]
    assert "srs.docx" in found["text"] and "short.docx" not in found["text"]


def test_the_plan_sees_the_screen_that_is_there(studio):
    studio("A login screen", BUILT)
    _, calls = studio("Add this", json.dumps(PLAN), path="/api/plan-ui", files=[{"name": "srs2.docx", "mime": "text/plain", "text": "Dashboard screen"}])
    sent = str(calls[0][1]["content"])
    assert "<h1>Login</h1>" in sent and "Dashboard screen" in sent and '"New:"' in sent


def test_an_attached_page_is_changed_not_written_again(studio):
    files = [{"name": "old.html", "mime": "text/html", "text": PAGE}, {"name": "srs.docx", "mime": "text/plain", "text": "The button is green."}]
    r, _ = studio("Update my page from the SRS", json.dumps(PLAN), path="/api/plan-ui", files=files)
    r, calls = studio("", GREEN, plan_message_id=r.json()["message_id"])
    assert r.json()["revision"]["html"] == PAGE.replace("color: red", "color: green")
    assert calls[0][1]["content"].count("<h1>Login</h1>") == 1 and "The button is green." in calls[0][1]["content"]


def test_the_message_names_the_right_setting():
    assert "Max output tokens" in llm_client.CUT_OFF and "context window" not in llm_client.CUT_OFF


def test_an_answer_that_was_all_thinking_says_what_to_change(studio):
    """A reasoning model can use up its answer before it writes a word."""
    assert llm_client.strip_thinking("<think>First I look at the fields, then") == ""
    assert llm_client.strip_thinking("<think>Hm.</think>Done.") == "Done."
    r, _ = studio("A login screen", "")
    assert r.status_code == 502 and "Reasoning effort" in r.json()["detail"]
    studio("A login screen", BUILT)
    r, _ = studio("Make the button green", "")
    assert r.status_code == 502 and "Reasoning effort" in r.json()["detail"]
    assert len(studio.chat()["revisions"]) == 1


def test_a_false_claim_is_never_shown_as_the_answer(studio):
    studio("A login screen", BUILT)
    r, _ = studio("Make the button green", "I updated the page.", "I updated the page.")
    assert r.status_code == 502 and "didn't change" in r.json()["detail"]
    r, _ = studio("Move the logo", "I moved the logo.", "There is no logo on this page.")
    assert r.json() == {"reply": "There is no logo on this page.", "revision": None}


@pytest.mark.parametrize("asked, answer", [
    ("Why did you make the button red?", "I made it red because the SRS asks for it."),
    ("Explain the login screen", "The screen has a heading and a button. " * 12 + "The button was added from the SRS."),
])
def test_an_explanation_is_not_a_claim(studio, asked, answer):
    studio("A login screen", BUILT)
    r, calls = studio(asked, answer)
    assert r.json() == {"reply": answer, "revision": None} and len(calls) == 1
