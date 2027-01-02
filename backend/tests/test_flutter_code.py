"""Flutter code of a screen: made from its HTML on request, not saved, no screen changed."""

from app.services import flutter_code
from tests.conftest import bearer
from tests.test_only_html import Says
from tests.test_studio import HTML_ANSWER, _chat, _provider

CODE = """import 'package:flutter/material.dart';

class LoginScreen extends StatelessWidget {
  const LoginScreen({super.key});

  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: Text('Login')));
}

void main() => runApp(const MaterialApp(home: LoginScreen()));"""

ANSWER = f"Here is the screen in Flutter.\n```dart\n{CODE}\n```"


def _screen(client, admin_token, user_token, title="Login page"):
    _provider(client, admin_token)
    client.app.state.llm = Says(HTML_ANSWER)
    chat = _chat(client, user_token, title)["id"]
    r = client.post("/api/generate-ui", json={"chat_id": chat, "prompt": "A login screen", "files": []}, headers=bearer(user_token))
    assert r.status_code == 200, r.text
    return chat, r.json()["revision"]["id"]


def test_code_is_made_from_the_html_of_the_screen(client, admin_token, user_token):
    chat, rev = _screen(client, admin_token, user_token)
    client.app.state.llm = llm = Says(ANSWER)
    r = client.post(f"/api/chats/{chat}/flutter-code", json={"revision": rev}, headers=bearer(user_token))
    assert r.status_code == 200, r.text
    j = r.json()
    assert j["code"] == CODE + "\n" and j["revision"] == rev and j["file_name"] == f"login_page_rev_{rev.lower()}.dart"
    system, asked = llm.calls[0]
    assert "Flutter" in system["content"] and "<h1>Login</h1>" in asked["content"] and flutter_code.ASK in asked["content"]
    # Nothing in the chat changed: no new screen, no new message.
    after = client.get(f"/api/chats/{chat}", headers=bearer(user_token)).json()
    assert len(after["revisions"]) == 1 and "import 'package" not in str(after["messages"])


def test_the_newest_screen_when_no_revision_is_named(client, admin_token, user_token):
    chat, rev = _screen(client, admin_token, user_token)
    client.app.state.llm = Says(ANSWER)
    r = client.post(f"/api/chats/{chat}/flutter-code", json={}, headers=bearer(user_token))
    assert r.status_code == 200 and r.json()["revision"] == rev


def test_a_cut_off_answer_is_continued(client, admin_token, user_token):
    chat, rev = _screen(client, admin_token, user_token)
    lines = CODE.splitlines(keepends=True)
    first, rest = "".join(lines[:6]), "".join(lines[6:])
    client.app.state.llm = llm = Says(f"```dart\n{first}", f"{rest}\n```")
    r = client.post(f"/api/chats/{chat}/flutter-code", json={"revision": rev}, headers=bearer(user_token))
    assert r.status_code == 200, r.text
    assert r.json()["code"].count("class LoginScreen") == 1 and "void main()" in r.json()["code"] and len(llm.calls) == 2


def test_an_answer_without_code_says_so(client, admin_token, user_token):
    chat, rev = _screen(client, admin_token, user_token)
    client.app.state.llm = Says("I can't do that.")
    r = client.post(f"/api/chats/{chat}/flutter-code", json={"revision": rev}, headers=bearer(user_token))
    assert r.status_code == 502 and r.json()["detail"] == flutter_code.NO_CODE


def test_no_screen_yet_and_other_peoples_chats(client, admin_token, user_token):
    _provider(client, admin_token)
    chat = _chat(client, user_token)["id"]
    assert client.post(f"/api/chats/{chat}/flutter-code", json={}, headers=bearer(user_token)).status_code == 409
    assert client.post(f"/api/chats/{chat}/flutter-code", json={"revision": "Z"}, headers=bearer(user_token)).status_code == 404
    assert client.post(f"/api/chats/{chat}/flutter-code", json={}, headers=bearer(admin_token)).status_code == 404


def test_extract_and_cut_off():
    assert flutter_code.extract(ANSWER) == CODE + "\n"
    assert flutter_code.extract(CODE) == CODE + "\n"  # without a code block
    assert flutter_code.extract(HTML_ANSWER) is None
    assert flutter_code.extract("```json\n{}\n```") is None
    assert flutter_code.cut_off(f"```dart\n{CODE[:80]}") and not flutter_code.cut_off(ANSWER)


def test_long_pages_lose_their_pictures_first():
    svg = "<svg viewBox='0 0 24 24'><path d='" + "M1 1 " * 500 + "'/></svg>"
    page, cut = flutter_code.page_for_model(f"<html><body><h1>Hi</h1>{svg}</body></html>", 200)
    assert page == "<html><body><h1>Hi</h1><svg/></body></html>" and not cut
    page, cut = flutter_code.page_for_model("<p>" + "word " * 100 + "</p>", 50)
    assert len(page) == 50 and cut


def test_file_names():
    assert flutter_code.file_name("Sales Dashboard!", "B") == "sales_dashboard_rev_b.dart"
    assert flutter_code.file_name("", "R27") == "screen_rev_r27.dart"
