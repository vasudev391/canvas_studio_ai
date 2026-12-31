"""Reading a project from Git. A real Git server runs on this computer."""

import base64
import os
import subprocess
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import pytest

from app.services import git_source

TOKEN = "made-up-token"


def _git(*args, cwd=None):
    env = {**os.environ, "GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@example.com", "GIT_COMMITTER_NAME": "t", "GIT_COMMITTER_EMAIL": "t@example.com"}
    subprocess.run(["git", *args], cwd=cwd, env=env, check=True, capture_output=True)


@pytest.fixture
def server(tmp_path, monkeypatch):
    work = tmp_path / "work"
    (work / "lib").mkdir(parents=True)
    (work / "pubspec.yaml").write_text("name: demo_app\n")
    (work / "lib" / "a.dart").write_text("const ink = Color(0xFF111111);\n")
    (work / "secret.env").write_text("PASSWORD=x\n")
    (work / "lib" / "link.dart").symlink_to("/etc/hostname")
    _git("init", "-q", "-b", "main", cwd=work)
    _git("add", "-A", cwd=work)
    _git("commit", "-qm", "one", cwd=work)
    _git("checkout", "-qb", "next", cwd=work)
    (work / "lib" / "b.dart").write_text("class B {}\n")
    for name in ("kit_index.json", "widgets/a.html", "05_screens/a.md", "other.html"):
        (work / "nj_design_kit" / name).parent.mkdir(parents=True, exist_ok=True)
        (work / "nj_design_kit" / name).write_text("[]")
    _git("add", "-A", cwd=work)
    _git("commit", "-qm", "two", cwd=work)
    _git("checkout", "-q", "main", cwd=work)
    for name in ("demo_app", "private"):
        _git("clone", "-q", "--bare", str(work), str(tmp_path / "srv" / f"{name}.git"))
    basic = "Basic " + base64.b64encode(f"oauth2:{TOKEN}".encode()).decode()

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *a):
            pass

        def _run(self):
            path, _, query = self.path.partition("?")
            if path.startswith("/moved"):
                self.send_response(302)
                self.send_header("Location", "/demo_app.git/info/refs?" + query)
                self.end_headers()
                return
            if path.startswith("/private") and self.headers.get("Authorization") != basic:
                self.send_response(401)
                self.send_header("WWW-Authenticate", 'Basic realm="x"')
                self.end_headers()
                return
            body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
            env = {
                **os.environ, "GIT_PROJECT_ROOT": str(tmp_path / "srv"), "GIT_HTTP_EXPORT_ALL": "1", "PATH_INFO": path, "QUERY_STRING": query,
                "REQUEST_METHOD": self.command, "CONTENT_TYPE": self.headers.get("Content-Type", ""), "CONTENT_LENGTH": str(len(body)),
                "HTTP_CONTENT_ENCODING": self.headers.get("Content-Encoding", ""), "GIT_PROTOCOL": self.headers.get("Git-Protocol", ""),
            }
            out = subprocess.run(["git", "http-backend"], input=body, env=env, capture_output=True).stdout
            head, _, rest = out.partition(b"\r\n\r\n")
            headers = dict(line.split(": ", 1) for line in head.decode().split("\r\n"))
            self.send_response(int(headers.pop("Status", "200").split()[0]))
            for k, v in headers.items():
                self.send_header(k, v)
            self.end_headers()
            self.wfile.write(rest)

        do_GET = do_POST = _run

    srv = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    # The rule that refuses this computer has its own test below.
    monkeypatch.setattr(git_source, "_check_address", lambda url: None)
    yield f"http://127.0.0.1:{srv.server_port}"
    srv.shutdown()


@pytest.fixture
def clone(client, user_token):
    return lambda url, **more: client.post("/api/projects/clone", json={"url": url, **more}, headers={"Authorization": f"Bearer {user_token}"})


def test_returns_the_dart_files_and_nothing_else(server, clone):
    r = clone(f"{server}/demo_app.git")
    assert r.status_code == 200, r.text
    assert r.json() == {
        "name": "demo_app",
        "files": [{"path": "lib/a.dart", "text": "const ink = Color(0xFF111111);\n"}, {"path": "pubspec.yaml", "text": "name: demo_app\n"}],
    }


def test_the_files_of_a_design_kit_come_too(server, clone):
    paths = [f["path"] for f in clone(f"{server}/demo_app.git", branch="next").json()["files"]]
    assert [p for p in paths if p.startswith("nj_design_kit")] == ["nj_design_kit/kit_index.json", "nj_design_kit/widgets/a.html"]


def test_reads_another_branch(server, clone):
    assert "lib/b.dart" in [f["path"] for f in clone(f"{server}/demo_app.git", branch="next").json()["files"]]
    r = clone(f"{server}/demo_app.git", branch="nope")
    assert (r.status_code, r.json()["detail"]) == (422, "There is no branch “nope” in that repository.")


def test_a_private_repository_needs_its_token(server, clone):
    r = clone(f"{server}/private.git")
    assert r.status_code == 403
    assert "access token" in r.json()["detail"]
    assert clone(f"{server}/private.git", token="wrong").status_code == 403
    assert clone(f"{server}/private.git", token=TOKEN).status_code == 200


def test_a_redirect_is_not_followed(server, clone):
    assert clone(f"{server}/moved.git").status_code == 422


def test_an_unknown_repository_is_said_plainly(server, clone):
    r = clone(f"{server}/none.git")
    assert r.status_code in (403, 422)
    assert "127.0.0.1" not in r.json()["detail"] and "fatal" not in r.json()["detail"]


def test_leaves_nothing_behind(server, clone, tmp_path, monkeypatch):
    spot = tmp_path / "tmp"
    spot.mkdir()
    monkeypatch.setattr(git_source.tempfile, "tempdir", str(spot))
    clone(f"{server}/demo_app.git")
    clone(f"{server}/none.git")
    assert list(spot.iterdir()) == []


@pytest.mark.parametrize("url", [
    "file:///etc", "/etc", "ssh://git@example.com/x.git", "git@example.com:x/y.git", "ext::sh -c id", "--upload-pack=id", "https://", "",
    "http://127.0.0.1/x.git", "http://localhost/x.git", "http://[::1]/x.git", "http://169.254.169.254/x.git", "http://0.0.0.0/x.git",
    "http://8.8.8.8/x.git",  # outside the company network only https
])
def test_refuses_unsafe_addresses(clone, url):
    assert clone(url).status_code == 422


def test_refuses_a_password_in_the_address(clone):
    r = clone("https://me:secret@example.com/x.git")
    assert r.status_code == 422
    assert "secret" not in r.text


def test_refuses_a_branch_that_is_an_option(server, clone):
    assert clone(f"{server}/demo_app.git", branch="--upload-pack=id").status_code == 422


def test_needs_a_sign_in(client):
    assert client.post("/api/projects/clone", json={"url": "https://example.com/x.git"}).status_code == 401


def test_a_published_style_does_not_carry_the_repository_address(client, user_token):
    h = {"Authorization": f"Bearer {user_token}"}
    profile = {"colors": [], "widgets": [], "git_url": "https://git.example.com/a.git", "git_branch": "main"}
    p = client.post("/api/projects", json={"name": "x", "profile": profile}, headers=h).json()
    assert client.get(f"/api/projects/{p['id']}/profile", headers=h).json()["git_url"] == "https://git.example.com/a.git"
    s = client.post("/api/styles", json={"name": "x", "source_project_id": p["id"]}, headers=h)
    assert s.status_code < 300, s.text
    assert "git" not in str(s.json()["profile"])


@pytest.mark.parametrize(("said", "status"), [
    ("fatal: unable to access 'http://git.nj:40359/app.git/': The requested URL returned error: 302", 422),
    ("fatal: unable to access 'http://git.nj/loan-401.git/': Could not resolve host: git.nj", 422),
    ("fatal: unable to access 'http://git.nj/app.git/': The requested URL returned error: 403", 403),
    ("fatal: unable to access 'http://git.nj/app.git/': The requested URL returned error: 401", 403),
])
def test_a_number_in_the_address_is_no_refusal(said, status):
    assert git_source._explain(said, "").status_code == status
