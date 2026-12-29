"""The design kit: which parts the AI gets, and how a page is checked against it."""

import json

from app.services import design_check, design_kit
from tests.conftest import bearer
from tests.test_plan import HTML_ANSWER, PROFILE, SeqLlm
from tests.test_screens import FILES, PLAN, Room


def part(id, kind="widget", name="", purpose="", keywords=(), html=None):
    return {"id": id, "kind": kind, "name": name or id, "purpose": purpose, "keywords": list(keywords), "html": html if html is not None else f"<div class='{id}'>{id}</div>"}


KIT = {
    "colors": [{"name": "primary", "hex": "#0A4D8C"}, {"name": "danger", "hex": "#D32F2F"}],
    "font_family": "Roboto", "type": [{"name": "title", "size": 16}, {"name": "body", "size": 14}], "spacing": [8, 16], "radii": [12],
    "widgets": [{"name": "NjAppBar", "kind": "Widget", "uses": 40, "reuse": True}, {"name": "OldCard", "kind": "Widget", "uses": 1, "reuse": False}],
    "kit": {
        "rules": "MUST use NjAppBar for the app bar. 42 of 47 screens.",
        "tokens": [{"id": "color.primary", "type": "color", "value": "#0A4D8C", "use": "buttons"}],
        "items": [
            part("nj_app_bar", name="NjAppBar", purpose="Top bar with a title"),
            part("otp_field", name="NjOtpField", purpose="Six boxes for an OTP", keywords=["otp", "login"]),
            part("emi_table", name="EmiTable", purpose="EMI rows", keywords=["emi"]),
            part("pattern_text_value", kind="pattern", name="Text value row", purpose="A label with its value"),
            part("old_card", name="OldCard", keywords=["login"]),
            part("login", kind="screen", name="Login", keywords=["login", "otp"]),
            part("list", kind="screen", name="List", keywords=["list"]),
        ],
    },
}


def parts(text):
    return [i["id"] for i in KIT["kit"]["items"] if f"class='{i['id']}'" in text]


def test_a_screen_gets_the_parts_it_needs_and_no_others():
    text = design_kit.for_build(KIT, "Login: sign in with an OTP", 20000)
    # the app bar is in the rules, the text value row is on nearly every screen, OldCard was marked "Don't reuse"
    assert parts(text) == ["nj_app_bar", "otp_field", "pattern_text_value", "login"]
    assert "MUST use NjAppBar" in text and "color.primary: #0A4D8C (buttons)" in text
    assert parts(design_kit.for_build(KIT, "EMI table", 20000)) == ["nj_app_bar", "emi_table", "pattern_text_value"]


def test_the_best_parts_come_first_when_there_is_little_room():
    big = {**KIT, "kit": {**KIT["kit"], "items": [{**i, "html": i["html"] + "x" * 900} for i in KIT["kit"]["items"]]}}
    text = design_kit.for_build(big, "Login: sign in with an OTP", 2600)
    assert len(text) <= 2600
    assert "otp_field" in parts(text) and len(parts(text)) < 4
    assert "x" * 900 in text  # a part is whole or not there


def test_an_example_that_is_a_whole_page_is_sent_without_its_wrapping():
    page = "<!DOCTYPE html><html><head><meta charset='utf-8'><title>x</title><style>.a{color:red}</style></head><body><!-- note --><p class='one'>Hi</p></body></html>"
    kit = {"kit": {"items": [part("one", name="One", keywords=["login"], html=page)]}}
    text = design_kit.for_build(kit, "login", 5000)
    assert "<style>.a{color:red}</style><p class='one'>Hi</p>" in text and "<html" not in text and "note" not in text


def test_without_a_kit_nothing_is_added():
    assert design_kit.for_build(PROFILE, "login", 20000) == design_kit.for_build(None, "login", 20000) == design_kit.overview(PROFILE) == ""


def test_the_plan_gets_the_names_and_each_screen_its_examples(client, session, admin_token, user_token):
    room = Room(client, session, admin_token, user_token)
    p = client.post("/api/projects", json={"name": "NJ kit", "profile": KIT}, headers=room.head).json()["id"]
    client.put(f"/api/chats/{room.id}/reference", json={"project_id": p}, headers=room.head)
    room.post("plan-ui", json.dumps(PLAN), prompt="Make these", files=FILES)
    asked = str(room.llm.calls[0][1]["content"])
    assert "Text value row" in asked and "NjOtpField – Six boxes for an OTP" in asked and "class='otp_field'" not in asked and "OldCard" not in asked.split("Do not use: OldCard")[1]
    plan_id = client.get(f"/api/chats/{room.id}", headers=room.head).json()["messages"][-1]["id"]
    page = "<!DOCTYPE html><html><body>1</body></html>"
    room.post("generate-ui", f"```html\n{page}\n```", *(f"<<<<<<< SEARCH\n</body></html>\n=======\n{n}</body></html>\n>>>>>>> REPLACE" for n in "23"), plan_message_id=plan_id)
    sent = [str(c[1]["content"]) for c in room.llm.calls]
    assert ["otp_field" in parts(t) for t in sent] == [True, False, False]
    assert ["emi_table" in parts(t) for t in sent] == [False, False, True]


def css(style, more=""):
    return f"<!DOCTYPE html><html><head><style>{style}</style></head><body>{more}</body></html>"


def found(html, profile=KIT):
    return [(i["kind"], i["value"], i["count"], i["near"]) for i in design_check.check(html, profile)]


def test_values_that_are_not_in_the_design_are_found_with_the_nearest_one():
    page = css("a{color:#D42E30;background:#0a4d8c;font-size:15.4px;padding:8px 13px;border-radius:10px;font-family:Arial, sans-serif} b{color:#d42e30}")
    assert found(page) == [
        ("colour", "#d42e30", 2, "#D32F2F"), ("text size", "15.4px", 1, "16px"), ("spacing", "13px", 1, "16px"),
        ("corner", "10px", 1, "12px"), ("font", "Arial", 1, "Roboto"),
    ]


def test_every_way_to_write_a_colour_is_read():
    page = css("a{color:rgb(212, 46, 48);border:1px solid rgba(212,46,48,.5)}", '<b style="color:crimson">x</b><path fill="#d42e30"/>')
    assert found(page) == [("colour", v, 1, "#D32F2F") for v in ("rgb(212, 46, 48)", "rgba(212,46,48,.5)", "crimson", "#d42e30")]
    assert len(found(css("a{color:hsl(359, 66%, 51%)}"))) == 1


def test_what_is_no_design_value_is_left_alone():
    page = css(
        "#fab{color:#0A4D8CFF;background:#fff} .red:hover{color:var(--red);fill:url(#d42e30)} i{color:inherit;font-family:inherit;box-shadow:0 1px 3px rgba(0,0,0,.2)}"
        "p{border-radius:50%;padding:0 1px;margin:120px auto;font-size:1em} u{border-radius:999px;font-family:'Roboto', Arial}",
        '<a href="#d42e30">red</a><script>const c = "#d42e30"</script>&#123456;',
    )
    assert found(page) == []


def test_a_scanned_project_knows_only_its_most_used_sizes_so_only_colours_and_font_count():
    page = css("a{color:#ff0000;font-size:15px;padding:13px}")
    assert found(page, PROFILE) == [("colour", "#ff0000", 1, "")]
    assert found(page, None) == found(page, {}) == []


def test_the_fix_puts_the_nearest_value_there_and_nothing_else_changes():
    page = css("a{color:#D42E30;border:1px solid rgba(212,46,48,.5);font-size:15.4px;padding:8px 13px;font-family:Arial}", '<a href="#D42E30" style="border-radius:10px">#D42E30</a>')
    html = design_check.fix(page, KIT)
    assert html == css("a{color:#D32F2F;border:1px solid rgba(211,47,47,.5);font-size:16px;padding:8px 16px;font-family:'Roboto', Arial}", '<a href="#D42E30" style="border-radius:12px">#D42E30</a>')
    assert found(html) == [] and design_check.fix(html, KIT) == html


def test_a_size_from_the_kits_own_examples_is_right():
    kit = {**KIT, "kit": {**KIT["kit"], "items": [part("chip", html="<b style='padding:0 13px;font-size:15px'>x</b>")], "tokens": [{"id": "s", "type": "spacing", "value": "4.5"}]}}
    assert found(css("a{padding:13px;gap:4.5px;font-size:15px}"), kit) == []
    assert found(css("a{padding:15px}"), kit) == [("spacing", "15px", 1, "16px")]


def test_a_kit_with_only_rules_still_reaches_the_plan(client, session, admin_token, user_token):
    room = Room(client, session, admin_token, user_token)
    p = client.post("/api/projects", json={"name": "NJ kit", "profile": {"kit": {"rules": "MUST be green."}}}, headers=room.head).json()["id"]
    client.put(f"/api/chats/{room.id}/reference", json={"project_id": p}, headers=room.head)
    room.post("plan-ui", json.dumps(PLAN), prompt="Make these")
    assert "MUST be green." in str(room.llm.calls[0][1]["content"])


def test_quotes_around_a_font_never_break_the_page():
    assert design_check.fix("<b style='font-family:Arial'>x</b>", KIT) == "<b style='font-family:Roboto, Arial'>x</b>"
    assert design_check.fix('<b style="font-family:&quot;Arial&quot;">x</b>', KIT) == """<b style="font-family:'Roboto', &quot;Arial&quot;">x</b>"""
    quattro = {**KIT, "font_family": "Quattro"}
    assert found(css("a{font-family:'Quattro'}"), quattro) == []


def test_a_value_with_nothing_close_in_the_design_is_told_but_never_replaced():
    page = css("a{background:#f5f7fa;color:#666;border-radius:28px;padding:13px}")
    assert found(page) == [("colour", "#f5f7fa", 1, ""), ("colour", "#666", 1, ""), ("corner", "28px", 1, ""), ("spacing", "13px", 1, "16px")]
    assert design_check.fix(page, KIT) == css("a{background:#f5f7fa;color:#666;border-radius:28px;padding:16px}")
    report = design_check.report(page, KIT, "NJ kit")
    assert "• colour #666 (1×), nothing close to it in the design" in report and "• spacing 13px (1×), nearest 16px" in report


def test_nothing_is_saved_when_nothing_can_be_replaced(client, session, admin_token, user_token):
    room = Room(client, session, admin_token, user_token)
    with_reference(client, room)
    room.post("generate-ui", f"Built it.\n```html\n{css('a{color:#666}')}\n```", prompt="Build a login")
    r = client.post(f"/api/chats/{room.id}/fix-design", headers=room.head)
    assert r.status_code == 409 and len(client.get(f"/api/chats/{room.id}", headers=room.head).json()["revisions"]) == 1


def with_reference(client, room, profile=KIT):
    p = client.post("/api/projects", json={"name": "NJ kit", "profile": profile}, headers=room.head).json()["id"]
    client.put(f"/api/chats/{room.id}/reference", json={"project_id": p}, headers=room.head)


def test_the_answer_says_what_differs_and_one_click_repairs_it(client, session, admin_token, user_token):
    room = Room(client, session, admin_token, user_token)
    with_reference(client, room)
    r = room.post("generate-ui", f"Built it.\n```html\n{css('a{color:#d42e30}')}\n```", prompt="Build a login").json()
    assert r["reply"] == "Built it.\n\nDesign check: 1 value is not in NJ kit.\n• colour #d42e30 (1×), nearest danger #D32F2F"
    fixed = client.post(f"/api/chats/{room.id}/fix-design", headers=room.head)
    assert fixed.status_code == 200, fixed.text
    assert fixed.json()["revision"]["id"] == "B" and "#D32F2F" in fixed.json()["revision"]["html"]
    assert fixed.json()["reply"] == "Replaced 1 value with the nearest one from NJ kit. Undo brings the old screen back.\n\nDesign check: everything matches NJ kit."
    messages = client.get(f"/api/chats/{room.id}", headers=room.head).json()["messages"]
    assert [(m["sender"], m["revision"]) for m in messages[-2:]] == [("ai", "A"), ("ai", "B")]
    assert client.post(f"/api/chats/{room.id}/fix-design", headers=room.head).status_code == 409  # nothing left to repair
    assert len(room.llm.calls) == 1


def test_several_screens_are_checked_together_and_without_a_reference_nothing_is_claimed(client, session, admin_token, user_token):
    room = Room(client, session, admin_token, user_token)
    r = room.post("generate-ui", HTML_ANSWER, prompt="Build a login").json()
    assert "Design check" not in r["reply"]
    assert client.post(f"/api/chats/{room.id}/fix-design", headers=room.head).status_code == 409


def test_only_the_owner_can_repair_a_chat(client, session, admin_token, user_token):
    room = Room(client, session, admin_token, user_token)
    assert client.post(f"/api/chats/{room.id}/fix-design", headers=bearer(admin_token)).status_code == 404


def test_the_kit_stays_when_a_widget_is_marked(client, user_token):
    h = bearer(user_token)
    p = client.post("/api/projects", json={"name": "NJ kit", "profile": KIT}, headers=h).json()["id"]
    assert client.patch(f"/api/projects/{p}/widgets/NjAppBar", json={"reuse": False}, headers=h).status_code == 204
    profile = client.get(f"/api/projects/{p}/profile", headers=h).json()
    assert profile["kit"] == KIT["kit"]
    assert "nj_app_bar" not in parts(design_kit.for_build(profile, "Login", 20000))
