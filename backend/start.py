"""Starts the backend with this PC's one database (see local.py).

    python3 backend/start.py [--port 8100] [--web-port 8090]

It also serves the Flutter web build, if there is one, at the same address.
If it is already running on that port, this does nothing: `flutter run` and the
web build then share one server and one database. If the code has changed since
that server started, it is stopped first and the new code takes its place.
"""

import argparse
import json
import os
import signal
import socket
import subprocess
import sys
import time
import urllib.request

import local


def _running(port: int) -> str:
    """'' = port free, 'studio' = this backend, 'other' = something else."""
    with socket.socket() as s:
        s.settimeout(1)
        if s.connect_ex(("127.0.0.1", port)) != 0:
            return ""
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{port}/api/health", timeout=3) as r:
            return "studio" if json.load(r).get("app") == "nj-canvas-ai" else "other"
    except (OSError, ValueError, AttributeError):
        return "other"


def _note(port: int):
    """Which process serves this port, and which code it started with."""
    return local.DATA / f"server-{port}.json"


def _replace_if_old(port: int) -> bool:
    """True when the running server had older code and has been stopped."""
    try:
        note = json.loads(_note(port).read_text())
        pid, version = int(note["pid"]), note["version"]
    except (OSError, ValueError, KeyError, TypeError):
        pid, version = 0, None
    if version == local.code_version():
        return False
    command = subprocess.run(["ps", "-ww", "-p", str(pid), "-o", "command="], capture_output=True, text=True).stdout if pid else ""
    if "app.main:app" not in command or f"--port {port} " not in command:  # not surely ours: don't touch it
        sys.exit(f"An older version of the backend is still running on port {port}. Stop it, then start again:\n  fuser -k {port}/tcp")
    print("The code has changed. Restarting the backend …", flush=True)
    os.kill(pid, signal.SIGTERM)
    for _ in range(75):
        if not _running(port):
            return True
        time.sleep(0.2)
    sys.exit(f"The old backend on port {port} doesn't stop. Stop it with: fuser -k {port}/tcp")


def main() -> None:
    p = argparse.ArgumentParser(description="Start the NJ Canvas AI backend.")
    p.add_argument("--port", type=int, default=8100)
    p.add_argument("--web-port", type=int, default=8090, help="port `flutter run` uses, so the browser may call this server")
    a = p.parse_args()
    state = _running(a.port)
    if state == "studio" and not _replace_if_old(a.port):
        print(f"The backend is already running on port {a.port}.")
        return
    if state == "other":
        sys.exit(f"Port {a.port} is used by another program. Pick another: API_PORT=8101 bash run.sh")

    local.use_venv()
    env = local.settings_env()
    env.setdefault("CORS_ORIGINS", json.dumps([f"http://localhost:{a.web_port}", f"http://127.0.0.1:{a.web_port}"]))
    env.setdefault("APP_URL", f"http://localhost:{a.port}")
    env.setdefault("WEB_DIR", str(local.ROOT / "flutter_app" / "build" / "web"))
    env.setdefault("LOG_FILE", str(local.DATA / "logs" / "server.log"))
    local.migrate(env)
    where = env["DATABASE_URL"] if env["DATABASE_URL"].startswith("sqlite") else "PostgreSQL"
    print(f"Database: {where.removeprefix('sqlite:///')}", flush=True)
    _note(a.port).write_text(json.dumps({"pid": os.getpid(), "version": local.code_version()}))  # execve keeps the pid
    os.chdir(local.BACKEND)
    os.execve(sys.executable, [sys.executable, "-m", "uvicorn", "app.main:app", "--host", "127.0.0.1", "--port", str(a.port), "--log-level", "warning", "--timeout-graceful-shutdown", "5"], env)


if __name__ == "__main__":
    main()
