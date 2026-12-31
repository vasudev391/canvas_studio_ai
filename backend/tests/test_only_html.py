"""Models that know the company builds Flutter apps like to answer with Dart.
The Studio shows HTML, so they are told, and asked once more."""

import json

import pytest

from app.services import llm_client
from app.services.llm_client import extract_html
from tests.conftest import bearer
from tests.test_page_edits import BUILT
from tests.test_screens import Room, adds
from tests.test_studio import HTML_ANSWER, _chat, _provider

DART = """Here is the complete Flutter implementation for the Sales Dashboard.

### Prerequisites
```yaml
dependencies:
  flutter_svg: ^2.0.0
```

### Main Dart File (`main.dart`)

```dart
import 'package:flutter/material.dart';

void main() => runApp(const App());
```
"""


class Says:
    """Gives these answers one after another; the last one again and again."""

    def __init__(self, *answers):
        self.answers, self.calls = list(answers), []

    def __call__(self, provider, messages, temperature):
        self.calls.append(messages)
        a = self.answers.pop(0) if len(self.answers) > 1 else self.answers[0]
        return a, {"prompt_tokens": 10, "completion_tokens": 20}


@pytest.fixture
def build(client, admin_token, user_token):
    _provider(client, admin_token)

    def go(*answers, prompt="Create the Flutter UI of a sales dashboard", chat=None):
        client.app.state.llm = llm = Says(*answers)
        chat = chat or _chat(client, user_token)["id"]
        r = client.post("/api/generate-ui", json={"chat_id": chat, "prompt": prompt, "files": []}, headers=bearer(user_token))
        return r, llm, chat

    return go


def test_after_flutter_code_it_asks_for_the_screen(build):
    r, llm, _ = build(DART, HTML_ANSWER)
    assert r.status_code == 200 and "<html" in r.json()["revision"]["html"]
    assert len(llm.calls) == 2
    assert "HTML" in llm.calls[1][-1]["content"] and llm.calls[1][-2]["role"] == "assistant"


def test_twice_flutter_code_is_said_in_plain_words_without_the_code(build, client, user_token):
    r, llm, chat = build(DART)
    assert r.status_code == 502 and len(llm.calls) == 2
    said = r.json()["detail"]
    assert "code instead of a screen" in said and "import" not in said and "```" not in said
    saved = client.get(f"/api/chats/{chat}", headers=bearer(user_token))
    assert "runApp" not in saved.text


def test_a_change_answered_with_flutter_code_is_asked_again(build):
    _, _, chat = build(HTML_ANSWER)
    r, llm, _ = build(DART, HTML_ANSWER.replace("Login", "Sign in"), prompt="Make the heading say Sign in", chat=chat)
    assert r.status_code == 200 and r.json()["revision"] and len(llm.calls) == 2


def test_who_asks_for_code_hears_that_only_html_is_made(build):
    _, _, chat = build(HTML_ANSWER)
    r, llm, _ = build(DART, "I only make HTML screens for now.", prompt="Show me the Flutter code for this screen", chat=chat)
    assert (r.status_code, r.json()["reply"], r.json()["revision"]) == (200, "I only make HTML screens for now.", None) and len(llm.calls) == 2
    r, _, _ = build(DART, prompt="Show me the Flutter code for this screen", chat=chat)
    assert r.status_code == 502 and "import" not in r.text


def test_code_in_the_reply_before_a_build_is_not_shown_either(client, admin_token, user_token):
    _provider(client, admin_token)
    client.app.state.llm = Says(json.dumps({"kind": "other", "reply": "Sure:\n" + DART}))
    r = client.post("/api/plan-ui", json={"chat_id": _chat(client, user_token)["id"], "prompt": "Give me the Flutter code of a login page", "files": []}, headers=bearer(user_token))
    assert r.status_code == 200 and "import" not in r.text and "only make HTML" in r.json()["reply"]


def test_a_new_screen_ends_with_the_reminder_but_a_question_about_one_does_not(build):
    _, llm, chat = build(HTML_ANSWER)
    assert llm.calls[0][-1]["content"].endswith(llm_client.ONLY_HTML)
    _, llm, _ = build("The blue is #1155CC.", prompt="Which blue is that?", chat=chat)
    assert not llm.calls[0][-1]["content"].endswith(llm_client.ONLY_HTML)


def test_words_and_tables_are_no_code():
    assert llm_client.other_code(DART) and llm_client.other_code(DART.rsplit("```", 1)[0])
    assert not llm_client.other_code(HTML_ANSWER) and not llm_client.other_code("Which screen do you want?")
    assert not llm_client.other_code("The plan:\n```\nLogin -> Home\n```")


def test_the_plan_is_not_made_for_flutter():
    assert "Flutter UI designer" not in llm_client.PLAN_SYSTEM
    assert "Flutter" in llm_client.SYSTEM  # says not to write it


def test_the_page_is_found_behind_another_block():
    html, note = extract_html("First:\n```yaml\na: 1\n```\nThen:\n```html\n<div>Hi</div>\n```")
    assert html and "<div>Hi</div>" in html


def test_each_screen_of_a_plan_is_asked_again_too(client, session, admin_token, user_token):
    room = Room(client, session, admin_token, user_token)
    p = room.plan()
    r = room.build(p["message_id"], BUILT, DART, adds("Loan form"), adds("EMI table"))
    assert r.status_code == 200, r.text
    assert "<section>Loan form</section>" in r.json()["revision"]["html"] and len(room.llm.calls) == 4
