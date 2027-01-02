"""Locks the web app for the download site behind the download password:

    python3 ci/lock_app.py <web build> <out folder> --version 0.1.26

The web build is made by ci/build-hosted.sh: browser-only mode (chats, projects
and model settings stay in the browser), so it runs from GitHub Pages without a
backend. Makes, in <out>:
    index.html            the page that asks for the password and then starts the app
    sw.js                 serves the unlocked files from the browser's own storage
    app-<version>.enc     every file of the build, packed, gzipped and encrypted

Reads DOWNLOAD_PASSWORD, or asks for it. Same key rules as ci/protect.py.
"""

import argparse
import getpass
import gzip
import json
import os
import re
import shutil
import struct
import sys
import unicodedata
from pathlib import Path

from protect import ITERATIONS, MIN_LENGTH, ROOT, b64, make_key

LEAVE_OUT = {"index.html", ".last_build_id", "flutter_service_worker.js"}
TYPES = {
    ".js": "text/javascript", ".mjs": "text/javascript", ".wasm": "application/wasm", ".json": "application/json",
    ".html": "text/html", ".css": "text/css", ".png": "image/png", ".jpg": "image/jpeg", ".svg": "image/svg+xml",
    ".ico": "image/x-icon", ".otf": "font/otf", ".ttf": "font/ttf", ".woff": "font/woff", ".woff2": "font/woff2",
}


def pack(build: Path) -> tuple[bytes, int]:
    """One blob: 4-byte header length, a JSON list of files, then their bytes in that order."""
    files, data = [], []
    for path in sorted(p for p in build.rglob("*") if p.is_file()):
        rel = path.relative_to(build).as_posix()
        if rel in LEAVE_OUT or rel.endswith((".symbols", ".map")):
            continue
        raw = path.read_bytes()
        if rel == "flutter_bootstrap.js":
            # Flutter would register its own service worker (deprecated) in place of sw.js.
            raw, n = re.subn(rb"serviceWorkerSettings:\s*\{[^{}]*\}\s*,?", b"", raw)
            if n != 1:
                sys.exit("flutter_bootstrap.js: couldn't find serviceWorkerSettings to take out.")
        files.append({"p": rel, "t": TYPES.get(path.suffix, "application/octet-stream"), "n": len(raw)})
        data.append(raw)
    if not any(f["p"] == "main.dart.js" for f in files):
        sys.exit(f"{build} has no main.dart.js. Run: bash ci/build-hosted.sh")
    head = json.dumps(files).encode()
    return struct.pack(">I", len(head)) + head + b"".join(data), len(files)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("build", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--version", required=True)
    args = parser.parse_args()
    password = os.environ.get("DOWNLOAD_PASSWORD") or getpass.getpass(f"Download password, at least {MIN_LENGTH} characters: ")
    password = unicodedata.normalize("NFC", password.strip())
    if len(password) < MIN_LENGTH:
        sys.exit(f"The password needs at least {MIN_LENGTH} characters.")

    base = re.search(r'<base href="([^"]+)"', (args.build / "index.html").read_text(encoding="utf-8"))
    if not base or not base[1].startswith("/") or not base[1].endswith("/"):
        sys.exit("The web build has no <base href>. Build it with --base-href.")

    blob, count = pack(args.build)
    name, salt, iv = f"app-{args.version}.enc", os.urandom(16), os.urandom(12)
    box = make_key(password, salt, ITERATIONS).encrypt(iv, gzip.compress(blob, 9, mtime=0), name.encode())

    if args.out.exists():
        shutil.rmtree(args.out)  # only this build's files stay
    args.out.mkdir(parents=True)
    (args.out / name).write_bytes(box)
    lock = json.dumps({"salt": b64(salt), "iterations": ITERATIONS, "iv": b64(iv), "version": args.version, "file": name, "size": len(box)})
    html, n = re.subn(r"/\*LOCK\*/.*?/\*LOCK\*/", lambda _: lock, (ROOT / "site" / "app.html").read_text(encoding="utf-8"))
    assert n == 1 and html.count("$BASE") == 1
    (args.out / "index.html").write_text(html.replace("$BASE", base[1]), encoding="utf-8")
    shutil.copy(ROOT / "site" / "app-sw.js", args.out / "sw.js")
    print(f"Locked the web app {args.version}: {count} files, {len(box) / 1e6:.1f} MB, at {base[1]}")


if __name__ == "__main__":
    main()
