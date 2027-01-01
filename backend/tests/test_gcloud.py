"""Signing this computer in to Google Cloud from the Studio, with a pretend gcloud."""

import json
import time

import pytest

from app.services import gcloud, outside
from tests.conftest import bearer
from tests.test_outside_models import allow

GOOD = """#!/bin/sh
echo "$@" >> "$CLOUDSDK_CONFIG/said"
case "$1 $2" in
  "auth login") echo '{"type":"authorized_user","client_id":"i","client_secret":"s","refresh_token":"r"}' > "$CLOUDSDK_CONFIG/application_default_credentials.json";;
  "projects list") echo '[{"projectId":"nj-ui-123","name":"NJ UI"},{"projectId":"other-456","name":"Other"}]';;
esac
"""
BAD = "#!/bin/sh\necho 'Please open the page' >&2\necho 'ERROR: (gcloud.auth.login) The user said no' >&2\nexit 1\n"


@pytest.fixture
def pc(tmp_path, monkeypatch, session):
    """A computer; install(script) puts gcloud on it."""
    allow(session)
    (tmp_path / "bin").mkdir()
    (tmp_path / "config").mkdir()
    monkeypatch.setenv("PATH", str(tmp_path / "bin"))  # only: this computer may have the real one, as GitHub's has
    monkeypatch.setattr(gcloud, "PLACES", ())
    monkeypatch.setenv("CLOUDSDK_CONFIG", str(tmp_path / "config"))
    monkeypatch.delenv("GOOGLE_APPLICATION_CREDENTIALS", raising=False)

    def install(script=GOOD):
        f = tmp_path / "bin" / "gcloud"
        f.write_text(script)
        f.chmod(0o755)

    install.config = tmp_path / "config"
    yield install
    gcloud.stop()


def status(client, token):
    return client.get("/api/llm/google", headers=bearer(token)).json()


def finished(client, token):
    for _ in range(100):
        if not (s := status(client, token))["busy"]:
            return s
        time.sleep(0.05)
    raise AssertionError("still busy")


def test_without_gcloud_it_says_so(client, admin_token, pc):
    s = status(client, admin_token)
    assert (s["installed"], s["signed_in"], s["projects"]) == (False, False, [])
    r = client.post("/api/llm/google/sign-in", headers=bearer(admin_token))
    assert r.status_code == 422 and "install" in r.json()["detail"].lower()


def test_signing_in_then_the_projects_can_be_picked(client, admin_token, pc):
    pc()
    assert status(client, admin_token)["installed"]
    assert client.post("/api/llm/google/sign-in", headers=bearer(admin_token)).status_code == 200
    s = finished(client, admin_token)
    assert s["signed_in"] and s["error"] == ""
    assert s["projects"] == [{"id": "nj-ui-123", "name": "NJ UI"}, {"id": "other-456", "name": "Other"}]
    assert (pc.config / "said").read_text().startswith("auth login --update-adc --brief")
    assert outside._pc_sign_in()["refresh_token"] == "r"  # the same place


def test_a_sign_in_that_failed_says_why(client, admin_token, pc):
    pc(BAD)
    client.post("/api/llm/google/sign-in", headers=bearer(admin_token))
    s = finished(client, admin_token)
    assert not s["signed_in"] and "The user said no" in s["error"]


def test_pressing_again_starts_again(client, admin_token, pc):
    pc("#!/bin/sh\nexec /bin/sleep 60\n")
    client.post("/api/llm/google/sign-in", headers=bearer(admin_token))
    assert status(client, admin_token)["busy"]
    pc()
    client.post("/api/llm/google/sign-in", headers=bearer(admin_token))
    assert finished(client, admin_token)["signed_in"]


def test_only_an_admin_and_only_when_allowed(client, session, admin_token, user_token, pc):
    pc()
    assert client.get("/api/llm/google", headers=bearer(user_token)).status_code == 403
    assert client.post("/api/llm/google/sign-in", headers=bearer(user_token)).status_code == 403
    allow(session, False)
    assert client.post("/api/llm/google/sign-in", headers=bearer(admin_token)).status_code == 403


def test_the_sign_in_is_in_the_audit_log(client, session, admin_token, pc):
    from app.models import AuditLog

    pc()
    client.post("/api/llm/google/sign-in", headers=bearer(admin_token))
    assert session.query(AuditLog).filter_by(action="model.google_sign_in").count() == 1


def signed_in_before(pc, projects: str):
    """The sign-in is there; [projects] is what gcloud does when asked for them."""
    pc(f'#!/bin/sh\n{projects}\n')
    (pc.config / "application_default_credentials.json").write_text("{}")


def test_when_the_projects_cannot_be_read_it_says_why(client, admin_token, pc):
    signed_in_before(pc, "echo 'ERROR: (gcloud.projects.list) You do not currently have an active account selected.' >&2; exit 1")
    s = status(client, admin_token)
    assert s["projects"] == [] and "active account" in s["error"] and "Sign in again" in s["error"]


def test_an_account_without_a_project_is_told_so(client, admin_token, pc):
    signed_in_before(pc, "echo '[]'")
    s = status(client, admin_token)
    assert s["projects"] == [] and "no Google Cloud project" in s["error"] and "API key" in s["error"]


def test_with_projects_there_is_nothing_to_say(client, admin_token, pc):
    signed_in_before(pc, """echo '[{"projectId":"nj-ui-123","name":"NJ UI"}]'""")
    s = status(client, admin_token)
    assert s["error"] == "" and s["projects"] == [{"id": "nj-ui-123", "name": "NJ UI"}]
