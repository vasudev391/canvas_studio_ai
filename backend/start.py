"""Starts the backend with this PC's one database (see local.py).

    python3 backend/start.py [--port 8100] [--web-port 8090] [--office]

Only this PC can open the app, unless --office lets the office network in
(or STUDIO_HOST=0.0.0.0 in studio-data/server.env, to keep it that way).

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


def _read_note(port: int) -> dict:
    try:
        note = json.loads(_note(port).read_text())
        return note if isinstance(note, dict) else {}
    except (OSError, ValueError):
        return {}


def _stop_ours(port: int) -> None:
    """Stops the server the note tells of, once it is surely ours."""
    pid = _read_note(port).get("pid")
    command = subprocess.run(["ps", "-ww", "-p", str(pid), "-o", "command="], capture_output=True, text=True).stdout if isinstance(pid, int) and pid > 1 else ""
    if "app.main:app" not in command or f"--port {port} " not in command:
        sys.exit(f"An older version of the backend is still running on port {port}. Stop it, then start again:\n  fuser -k {port}/tcp")
    os.kill(pid, signal.SIGTERM)
    for _ in range(75):
        if not _running(port):
            return
        time.sleep(0.2)
    sys.exit(f"The old backend on port {port} doesn't stop. Stop it with: fuser -k {port}/tcp")


def _office_address() -> str:
    """This PC's address on the office network. Nothing is sent to find it."""
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        try:
            s.connect(("10.255.255.255", 1))
            return s.getsockname()[0]
        except OSError:
            return socket.gethostname()


def main() -> None:
    p = argparse.ArgumentParser(description="Start the NJ Canvas AI backend.")
    p.add_argument("--port", type=int, default=8100)
    p.add_argument("--web-port", type=int, default=8090, help="port `flutter run` uses, so the browser may call this server")
    p.add_argument("--office", action="store_true", help="let colleagues on the office network open the app")
    a = p.parse_args()
    env = local.settings_env()
    host = "0.0.0.0" if a.office else env.get("STUDIO_HOST") or "127.0.0.1"
    state = _running(a.port)
    if state == "studio":
        note = _read_note(a.port)
        if note.get("host") == "0.0.0.0":
            host = "0.0.0.0"  # colleagues are using it: a start without --office doesn't shut them out
        if note.get("version") == local.code_version() and (note.get("host") or "127.0.0.1") == host:
            print(f"The backend is already running on port {a.port}.")
            return
        print("The code or the settings have changed. Restarting the backend …", flush=True)
        _stop_ours(a.port)
    if state == "other":
        sys.exit(f"Port {a.port} is used by another program. Pick another: API_PORT=8101 bash run.sh")

    local.use_venv()
    office = host not in ("127.0.0.1", "localhost")
    env.setdefault("CORS_ORIGINS", json.dumps([f"http://localhost:{a.web_port}", f"http://127.0.0.1:{a.web_port}"]))
    env.setdefault("APP_URL", f"http://{_office_address() if office else 'localhost'}:{a.port}")
    env.setdefault("WEB_DIR", str(local.ROOT / "flutter_app" / "build" / "web"))
    env.setdefault("LOG_FILE", str(local.DATA / "logs" / "server.log"))
    local.migrate(env)
    where = env["DATABASE_URL"] if env["DATABASE_URL"].startswith("sqlite") else "PostgreSQL"
    print(f"Database: {where.removeprefix('sqlite:///')}", flush=True)
    _note(a.port).write_text(json.dumps({"pid": os.getpid(), "version": local.code_version(), "host": host}))  # execve keeps the pid
    if office:
        print(f"Colleagues on the office network open: http://{_office_address()}:{a.port}\n"
              f"If it doesn't open for them, ask IT to allow port {a.port} on this PC.\n"
              "Passwords and screens are not encrypted on the way (plain http), so use this only on the office network.", flush=True)
    os.chdir(local.BACKEND)
    os.execve(sys.executable, [sys.executable, "-m", "uvicorn", "app.main:app", "--host", host, "--port", str(a.port), "--log-level", "warning", "--timeout-graceful-shutdown", "5"], env)


if __name__ == "__main__":
    main()
