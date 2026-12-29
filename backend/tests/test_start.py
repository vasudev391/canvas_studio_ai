"""Who can open the app: only this PC, unless --office is asked for."""

import json
import os
import sys

import pytest

import local
import start


class Started(Exception):
    pass


@pytest.fixture
def run(tmp_path, monkeypatch):
    monkeypatch.setattr(local, "DATA", tmp_path)
    monkeypatch.setattr(local, "SERVER_ENV", tmp_path / "server.env")
    monkeypatch.setattr(local, "ACCOUNTS_ENV", tmp_path / "none.env")
    monkeypatch.setattr(local, "use_venv", lambda: None)
    monkeypatch.setattr(local, "migrate", lambda env: None)
    monkeypatch.setattr(start, "_office_address", lambda: "192.168.1.20")
    monkeypatch.setattr(os, "chdir", lambda p: None)
    for name in ("STUDIO_HOST", "APP_URL"):
        monkeypatch.delenv(name, raising=False)
    running = {"state": "", "stopped": 0}
    monkeypatch.setattr(start, "_running", lambda port: running["state"])

    def stop(port):
        running["stopped"] += 1

    monkeypatch.setattr(start, "_stop_ours", stop)

    def execve(python, args, env):
        raise Started(args[args.index("--host") + 1], env["APP_URL"])

    monkeypatch.setattr(os, "execve", execve)

    def go(*args):
        monkeypatch.setattr(sys, "argv", ["start.py", *args])
        try:
            start.main()
        except Started as s:
            return s.args
        return None

    go.running, go.data = running, tmp_path
    return go


def test_only_this_pc_unless_asked(run, capsys):
    assert run() == ("127.0.0.1", "http://localhost:8100")
    assert "192.168" not in capsys.readouterr().out
    assert run("--office") == ("0.0.0.0", "http://192.168.1.20:8100")
    said = capsys.readouterr().out
    assert "http://192.168.1.20:8100" in said and "not encrypted" in said


def test_server_env_can_keep_it_on(run):
    (run.data / "server.env").write_text("STUDIO_HOST=0.0.0.0\n")
    assert run()[0] == "0.0.0.0"


def test_a_running_server_is_restarted_only_when_something_changes(run):
    run()
    run.running["state"] = "studio"
    assert run() is None and run.running["stopped"] == 0
    assert run("--office")[0] == "0.0.0.0" and run.running["stopped"] == 1  # it was for this PC only
    assert run("--office") is None and run() is None  # a developer's start doesn't shut colleagues out
    note = run.data / "server-8100.json"
    note.write_text(json.dumps({**json.loads(note.read_text()), "version": "old"}))
    assert run()[0] == "0.0.0.0" and run.running["stopped"] == 2
    note.write_text(json.dumps({"pid": 1, "version": local.code_version()}))  # written before there was an office mode
    assert run() is None
