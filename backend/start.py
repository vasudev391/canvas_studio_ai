"""Starts the backend with this PC's one database (see local.py).

    python3 backend/start.py [--port 8100] [--web-port 8090]

It also serves the Flutter web build, if there is one, at the same address.
If it is already running on that port, this does nothing: `flutter run` and the
web build then share one server and one database.
"""

import argparse
import json
import os
import socket
import sys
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


def main() -> None:
    p = argparse.ArgumentParser(description="Start the NJ Canvas AI backend.")
    p.add_argument("--port", type=int, default=8100)
    p.add_argument("--web-port", type=int, default=8090, help="port `flutter run` uses, so the browser may call this server")
    a = p.parse_args()
    state = _running(a.port)
    if state == "studio":
        print(f"The backend is already running on port {a.port}.")
        return
    if state:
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
    os.chdir(local.BACKEND)
    os.execve(sys.executable, [sys.executable, "-m", "uvicorn", "app.main:app", "--host", "127.0.0.1", "--port", str(a.port), "--log-level", "warning", "--timeout-graceful-shutdown", "5"], env)


if __name__ == "__main__":
    main()
