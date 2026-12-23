"""Locks a packaged build behind a password: python3 ci/protect.py <dist> <out>

Reads DOWNLOAD_PASSWORD, or asks for it. Makes:
    <out>/nj-canvas-ai-download.html   one file with the app inside, to send to people
    <out>/page/                        the same page for a website, files beside it

The builds, the instructions and CHANGES.md are encrypted, so a weak password is
the only way in: the files are public and can be guessed at without limit.
Needs the "cryptography" package (it is in backend/requirements.txt).
"""

import base64
import getpass
import json
import os
import re
import subprocess
import sys
import unicodedata
from pathlib import Path

from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.hashes import SHA256
from cryptography.hazmat.primitives.kdf.pbkdf2 import PBKDF2HMAC

ROOT = Path(__file__).resolve().parent.parent
ITERATIONS = 600_000
MIN_LENGTH = 12
APP, WEB = "nj-canvas-ai.zip", "nj-canvas-ai-web.zip"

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
        elif line.startswith("- ") and days and days[-1]["groups"]:
            days[-1]["groups"][-1]["items"].append(line[2:].strip())
    if not days:
        sys.exit("CHANGES.md has no '## date' section.")
    return days


def main() -> None:
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    dist, out = Path(sys.argv[1]), Path(sys.argv[2])
    password = os.environ.get("DOWNLOAD_PASSWORD") or getpass.getpass(f"Download password, at least {MIN_LENGTH} characters: ")
    password = unicodedata.normalize("NFC", password.strip())
    if len(password) < MIN_LENGTH:
        sys.exit(f"The password needs at least {MIN_LENGTH} characters: anyone can try to guess it, as often as they like.")

    salt = os.urandom(16)
    aes = AESGCM(PBKDF2HMAC(SHA256(), 32, salt, ITERATIONS).derive(password.encode()))

    def lock(data: bytes, name: str) -> tuple[str, bytes]:
        iv = os.urandom(12)
        return b64(iv), aes.encrypt(iv, data, name.encode())

    version = subprocess.run(["unzip", "-p", str(dist / APP), "nj-canvas-ai/VERSION.txt"], capture_output=True, text=True, check=True).stdout.split()
    about = {
        APP: ("The app and its backend", "Everything you need to run it on your own computer."),
        WEB: ("Only the web files", "For a server that already has the backend: point its `WEB_DIR` setting at the unzipped folder. They don't work alone."),
    }
    files, locked = [], {}
    for name, (title, text) in about.items():
        raw = (dist / name).read_bytes()
        iv, locked[name] = lock(raw, name)
        files.append({"name": name, "title": title, "about": text, "size": len(raw), "iv": iv})

    template = (ROOT / "site" / "index.html").read_text(encoding="utf-8")

    def page(shown: list[dict], data: str) -> str:
        info = {"version": version[0], "built": version[1], "files": shown, "steps": STEPS, "more": MORE, "changes": read_changes((ROOT / "CHANGES.md").read_text(encoding="utf-8"))}
        iv, box = lock(json.dumps(info).encode(), "info")
        head = json.dumps({"salt": b64(salt), "iterations": ITERATIONS, "info": {"iv": iv, "data": b64(box)}})
        html, n = re.subn(r"/\*LOCK\*/.*?/\*LOCK\*/", lambda _: head, template)
        assert n == 1 and html.count("<!--DATA-->") == 1
        return html.replace("<!--DATA-->", data)

    (out / "page").mkdir(parents=True, exist_ok=True)
    (out / "nj-canvas-ai-download.html").write_text(page(files[:1], f'<script type="text/plain" id="data-{APP}">{b64(locked[APP])}</script>'), encoding="utf-8")
    (out / "page" / "index.html").write_text(page(files, ""), encoding="utf-8")
    for name, data in locked.items():
        (out / "page" / f"{name}.enc").write_bytes(data)
    print(f"Locked version {version[0]} in {out}")


if __name__ == "__main__":
    main()
