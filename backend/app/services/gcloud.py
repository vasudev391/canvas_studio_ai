"""Signs the computer that runs the Studio in to Google Cloud, with gcloud,
Google's own tool: https://cloud.google.com/sdk/gcloud/reference/auth/login
Google's page opens in the browser there; the Studio never sees a password."""

import json
import os
import shutil
import subprocess
import threading
from pathlib import Path

NOT_INSTALLED = "The Google Cloud CLI (gcloud) isn't on the computer that runs the Studio. Install it from cloud.google.com/sdk/docs/install, then start the Studio again. An API key or a Google Cloud file works without it."
PLACES = ("/snap/bin", "/usr/local/bin", "/opt/homebrew/bin", str(Path.home() / "google-cloud-sdk/bin"))  # when the PATH is short, as for a service
PATIENCE = 300  # seconds to finish on Google's page

_lock = threading.Lock()
_running: subprocess.Popen | None = None
_error = ""


def _program() -> str | None:
    return shutil.which("gcloud") or shutil.which("gcloud", path=os.pathsep.join(PLACES))


def sign_in_file() -> Path:
    if own := os.environ.get("GOOGLE_APPLICATION_CREDENTIALS"):
        return Path(own)
    folder = os.environ.get("CLOUDSDK_CONFIG") or (Path(os.environ.get("APPDATA", "")) / "gcloud" if os.name == "nt" else Path.home() / ".config/gcloud")
    return Path(folder) / "application_default_credentials.json"


def sign_in() -> None:
    """Starts it and returns; [status] tells when it is done. Again, when the
    page was closed: the first one is stopped."""
    global _running, _error
    if (program := _program()) is None:
        raise RuntimeError(NOT_INSTALLED)
    stop()
    with _lock:
        _error = ""
        _running = p = subprocess.Popen([program, "auth", "login", "--update-adc", "--brief"], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True, errors="replace")
    threading.Thread(target=_wait, args=(p,), daemon=True).start()


def _wait(p: subprocess.Popen) -> None:
    global _running, _error
    try:
        said = p.communicate(timeout=PATIENCE)[1]
        why = "" if p.returncode == 0 else _last(said)
    except subprocess.TimeoutExpired:
        p.kill()
        p.communicate()
        why = "Nobody finished on Google's page in 5 minutes."
    with _lock:
        if _running is p:
            _running = None
            _error = f"The sign-in didn't work. {why} You can also run this on the computer of the Studio: gcloud auth login --update-adc" if why else ""


def stop() -> None:
    global _running
    with _lock:
        p, _running = _running, None
    if p is not None:
        p.kill()


def status() -> dict:
    program, busy = _program(), _running is not None
    signed_in = sign_in_file().is_file()
    projects, why = _projects(program) if program and signed_in and not busy else ([], "")
    return {"installed": program is not None, "busy": busy, "signed_in": signed_in, "error": _error or why, "projects": projects}


def _last(said: str) -> str:
    """What gcloud says last is what went wrong."""
    return next((x.strip() for x in reversed(said.splitlines()) if x.strip()), "gcloud gave no reason")[:300]


def _projects(program: str) -> tuple[list[dict], str]:
    """To pick from, or why there are none; the project ID can still be typed."""
    try:
        r = subprocess.run([program, "projects", "list", "--format=json(projectId,name)", "--limit=300", "--quiet"], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=40)
        if r.returncode:
            return [], f"Your projects can't be read. {_last(r.stderr)} Press Sign in again, or type the project ID."
        found = [{"id": p["projectId"], "name": p.get("name") or p["projectId"]} for p in json.loads(r.stdout)]
    except (OSError, subprocess.TimeoutExpired, ValueError, KeyError, TypeError) as e:
        return [], f"Your projects can't be read ({type(e).__name__}). Press Check again, or type the project ID."
    return found, "" if found else "This Google account has no Google Cloud project. Make one at console.cloud.google.com, sign in with another account, or use an API key."
