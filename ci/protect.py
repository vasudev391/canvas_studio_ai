"""Locks a packaged build behind a password and adds it to the last builds:

    python3 ci/protect.py <dist> <out> [--history <published page folder>] [--version 1.0.5]

Reads DOWNLOAD_PASSWORD, or asks for it. Makes:
    <out>/nj-canvas-ai-download.html   one file with this build inside, to send to people
    <out>/page/                        the website: this build and the ones before it, 5 in all

Everything is encrypted, so a weak password is the only way in: the files are
public and can be guessed at without limit. Each build has its own random key,
kept in the list that the password opens, so older files are copied as they are.
After a password change the old list can't be opened and the page starts again.
Needs the "cryptography" package (it is in backend/requirements.txt).
"""

import argparse
import base64
import getpass
import json
import os
import re
import shutil
import subprocess
import sys
import unicodedata
from pathlib import Path

from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.hashes import SHA256
from cryptography.hazmat.primitives.kdf.pbkdf2 import PBKDF2HMAC

ROOT = Path(__file__).resolve().parent.parent
ITERATIONS = 600_000
MIN_LENGTH = 12
KEEP = 5
KINDS = {
    "nj-canvas-ai": {"title": "The app and its backend", "about": "Everything you need to run it on your own computer."},
    "nj-canvas-ai-web": {"title": "Only the web files", "about": "For a server that already has the backend: point its `WEB_DIR` setting at the unzipped folder. They don't work alone."},
}

STEPS = [
    {"title": "Unzip and run", "text": "You need Python 3.11 or newer. In the unzipped folder, open a terminal and run:", "command": "bash serve-web.sh"},
    {"title": "Choose passwords", "text": "The first start asks for an admin and a user password, then installs what it needs. That takes internet and a minute or two."},
    {"title": "Open the app", "text": "Go to `http://localhost:8100` on the same computer and sign in as `johndeo@gmail.com` (admin) or `catdeo@gmail.com` (user). Then set a new password."},
]
MORE = [
    {"title": "Connect an AI model", "text": "Screens are written by a Qwen model that you run yourself. Add its address under Admin, AI models. On a Linux PC, `bash setup-qwen.sh` installs a small one for testing."},
    {"title": "Update without losing data", "text": "Your chats are in `studio-data`, next to the app's folder. Replace the app's folder with the new download and copy your `flutter_app/dev_accounts.env` into it."},
]


def b64(data: bytes) -> str:
    return base64.b64encode(data).decode()


def read_changes(text: str) -> list[dict]:
    """## date, ### group, - item."""
    days: list[dict] = []
    for line in text.splitlines():
        if line.startswith("## "):
            days.append({"date": line[3:].strip(), "groups": []})
        elif line.startswith("### ") and days:
            days[-1]["groups"].append({"title": line[4:].strip(), "items": []})
        elif line.startswith("- ") and days:
            if not days[-1]["groups"]:  # items right under the date, with no ### title
                days[-1]["groups"].append({"title": "", "items": []})
            days[-1]["groups"][-1]["items"].append(line[2:].strip())
    if not days:
        sys.exit("CHANGES.md has no '## date' section.")
    return days


def make_key(password: str, salt: bytes, iterations: int) -> AESGCM:
    return AESGCM(PBKDF2HMAC(SHA256(), 32, salt, iterations).derive(password.encode()))


def git(*args: str) -> str:
    done = subprocess.run(["git", *args], cwd=ROOT, capture_output=True, text=True)
    return done.stdout.strip() if done.returncode == 0 else ""


def earlier_builds(folder: Path | None, password: str) -> list[dict]:
    """The builds on the page that is online now, newest first."""
    page = folder / "index.html" if folder else None
    if not page or not page.is_file():
        return []
    head = json.loads(re.search(r"^const LOCK = (.*);$", page.read_text(encoding="utf-8"), re.M)[1])
    box = head["info"]
    try:
        info = make_key(password, base64.b64decode(head["salt"]), head["iterations"]).decrypt(base64.b64decode(box["iv"]), base64.b64decode(box["data"]), b"info")
    except InvalidTag:
        print("::warning::The password has changed, so the earlier builds can't be opened. The list starts again with this build.")
        return []
    builds = json.loads(info).get("builds", [])
    return [b for b in builds if all((folder / f"{f['name']}.enc").is_file() for f in b["files"])]


def details(commit: str, before: str | None) -> list[str]:
    """What went into this build: the commit titles since the build before it."""
    lines = git("log", "--no-merges", "--format=%s", f"{before}..{commit}") if before else ""
    return (lines or git("log", "-1", "--format=%s", commit)).replace(" [no deploy]", "").splitlines()[:15]


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("dist", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--history", type=Path)
    parser.add_argument("--version")
    args = parser.parse_args()
    password = os.environ.get("DOWNLOAD_PASSWORD") or getpass.getpass(f"Download password, at least {MIN_LENGTH} characters: ")
    password = unicodedata.normalize("NFC", password.strip())
    if len(password) < MIN_LENGTH:
        sys.exit(f"The password needs at least {MIN_LENGTH} characters: anyone can try to guess it, as often as they like.")

    # VERSION.txt: version, commit, day
    text = subprocess.run(["unzip", "-p", str(args.dist / "nj-canvas-ai.zip"), "nj-canvas-ai/VERSION.txt"], capture_output=True, text=True, check=True).stdout.split()
    version, commit = args.version or text[0], text[-2]

    page_out = args.out / "page"
    page_out.mkdir(parents=True, exist_ok=True)
    # A repeated run replaces its own build.
    earlier = [b for b in earlier_builds(args.history, password) if b["version"] != version][: KEEP - 1]
    for build in earlier:
        for f in build["files"]:
            shutil.copy(args.history / f"{f['name']}.enc", page_out)

    build_key, files = AESGCM.generate_key(256), []
    for kind in KINDS:
        name, raw, iv = f"{kind}-{version}.zip", (args.dist / f"{kind}.zip").read_bytes(), os.urandom(12)
        (page_out / f"{name}.enc").write_bytes(AESGCM(build_key).encrypt(iv, raw, name.encode()))
        files.append({"kind": kind, "name": name, "size": len(raw), "iv": b64(iv)})
    build = {
        "version": version,
        "commit": commit,
        "date": git("log", "-1", "--format=%cI", commit) or text[-1],
        "changes": details(commit, earlier[0]["commit"] if earlier else None),
        "key": b64(build_key),
        "files": files,
    }

    salt = os.urandom(16)
    aes = make_key(password, salt, ITERATIONS)
    changes = read_changes((ROOT / "CHANGES.md").read_text(encoding="utf-8"))
    template = (ROOT / "site" / "index.html").read_text(encoding="utf-8")

    def page(builds: list[dict], data: str) -> str:
        info = {"builds": builds, "kinds": KINDS, "steps": STEPS, "more": MORE, "changes": changes}
        iv = os.urandom(12)
        box = aes.encrypt(iv, json.dumps(info).encode(), b"info")
        head = json.dumps({"salt": b64(salt), "iterations": ITERATIONS, "info": {"iv": b64(iv), "data": b64(box)}})
        html, n = re.subn(r"/\*LOCK\*/.*?/\*LOCK\*/", lambda _: head, template)
        assert n == 1 and html.count("<!--DATA-->") == 1
        return html.replace("<!--DATA-->", data)

    app = files[0]["name"]
    inside = f'<script type="text/plain" id="data-{app}">{b64((page_out / f"{app}.enc").read_bytes())}</script>'
    (args.out / "nj-canvas-ai-download.html").write_text(page([{**build, "files": files[:1]}], inside), encoding="utf-8")
    (page_out / "index.html").write_text(page([build, *earlier], ""), encoding="utf-8")
    print(f"Locked version {version}. On the page: {', '.join(b['version'] for b in [build, *earlier])}")


if __name__ == "__main__":
    main()
