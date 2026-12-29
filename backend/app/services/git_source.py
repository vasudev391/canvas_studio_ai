"""Reads the Dart files of a project from a Git server.

The repository is copied to a temporary folder, read and deleted at once. Nothing
in it is run, and the access token is used for this one request only."""

import base64
import io
import ipaddress
import os
import re
import socket
import subprocess
import tarfile
import tempfile
from urllib.parse import urlsplit

from fastapi import HTTPException

SECONDS = 180
MAX_FILE = 1024 * 1024  # bigger files are data, not design
MAX_TOTAL = 60 * 1024 * 1024
WANTED = ["*.dart", "*pubspec.yaml"]

BAD_ADDRESS = "Enter the repository's web address, such as https://github.com/team/app.git."
CANT_REACH = "Couldn't open that repository. Check the address, and that the server can reach it."
NEEDS_TOKEN = "That repository is private or doesn't exist. Check the address and enter an access token that can read it."


def _check_address(url: str) -> None:
    """Never this computer or a cloud's internal address. Without https the code
    and the token could be read on the way, so that only inside the company."""
    parts = urlsplit(url)
    try:
        found = socket.getaddrinfo(parts.hostname, parts.port or 443, proto=socket.IPPROTO_TCP)
    except (OSError, ValueError, UnicodeError):
        raise HTTPException(422, CANT_REACH)
    ips = [ipaddress.ip_address(f[4][0].split("%")[0]) for f in found]
    ips = [getattr(ip, "ipv4_mapped", None) or ip for ip in ips]
    if any(ip.is_loopback or ip.is_link_local or ip.is_unspecified or ip.is_multicast for ip in ips):
        raise HTTPException(422, BAD_ADDRESS)
    if parts.scheme == "http" and not all(ip.is_private for ip in ips):
        raise HTTPException(422, "Use https:// for a Git server outside the company network.")


def read(url: str, branch: str = "", token: str = "") -> tuple[str, list[dict]]:
    """The project's name and its Dart files, or an HTTPException a person can read."""
    url, branch, token = url.strip(), branch.strip(), token.strip()
    try:
        parts = urlsplit(url)
        host = parts.hostname
    except ValueError:
        raise HTTPException(422, BAD_ADDRESS)
    if parts.scheme not in ("http", "https") or not host or not parts.path.strip("/") or re.search(r"[\s\x00-\x1f]", url):
        raise HTTPException(422, BAD_ADDRESS)
    if "@" in parts.netloc:
        raise HTTPException(422, "Leave the name and password out of the address. Use the access token box instead.")
    if branch and not re.fullmatch(r"[\w][\w./+#-]*", branch):
        raise HTTPException(422, "That isn't a branch name.")
    _check_address(url)

    config = {
        "http.followRedirects": "false",  # it could lead to an address that isn't allowed
        "core.hooksPath": os.devnull,
        "core.symlinks": "false",
        "credential.helper": "",
    }
    if token:  # GitHub and GitLab take any name with a token
        config["http.extraHeader"] = "Authorization: Basic " + base64.b64encode(f"oauth2:{token}".encode()).decode()
    with tempfile.TemporaryDirectory(prefix="nj-git-", ignore_cleanup_errors=True) as tmp:
        env = {k: v for k, v in os.environ.items() if not k.upper().startswith("GIT_")}
        env |= {
            "HOME": tmp, "LC_ALL": "C", "GIT_TERMINAL_PROMPT": "0", "GIT_ASKPASS": "", "SSH_ASKPASS": "", "GIT_ALLOW_PROTOCOL": "http:https",
            "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_COUNT": str(len(config)),
        }  # settings go through the environment: arguments can be seen by other programs
        for i, (k, v) in enumerate(config.items()):
            env |= {f"GIT_CONFIG_KEY_{i}": k, f"GIT_CONFIG_VALUE_{i}": v}

        def git(*args: str) -> subprocess.CompletedProcess:
            try:
                return subprocess.run(["git", *args], cwd=tmp, env=env, stdin=subprocess.DEVNULL, capture_output=True, timeout=SECONDS)
            except FileNotFoundError:
                raise HTTPException(503, "Git isn't installed on the Studio server. Ask an admin.")
            except subprocess.TimeoutExpired:
                raise HTTPException(422, "That repository took too long to copy. Choose its folder on your computer instead.")

        target = ["--branch", branch] if branch else []
        done = git("clone", "--quiet", "--bare", "--depth", "1", "--single-branch", "--no-tags", *target, "--", url, "repo")
        if done.returncode:
            raise _explain(done.stderr.decode(errors="replace"), branch)
        tar = git("-C", "repo", "archive", "--format=tar", "HEAD", *WANTED)
        if tar.returncode:  # one of the two patterns matches nothing
            for pattern in WANTED:
                tar = git("-C", "repo", "archive", "--format=tar", "HEAD", pattern)
                if tar.returncode == 0:
                    break
        files = _files(tar.stdout) if tar.returncode == 0 else []
    name = parts.path.rstrip("/").rsplit("/", 1)[-1].removesuffix(".git")
    return name, files


def _files(tar: bytes) -> list[dict]:
    out, total = [], 0
    with tarfile.open(fileobj=io.BytesIO(tar)) as t:
        for m in t:
            if not m.isfile() or m.size > MAX_FILE:
                continue
            total += m.size
            if total > MAX_TOTAL:
                raise HTTPException(422, "That repository has too much code to read at once.")
            out.append({"path": m.name, "text": t.extractfile(m).read().decode("utf-8", errors="replace")})
    return out


def _explain(error: str, branch: str) -> HTTPException:
    """Git's own words name addresses and folders of the server: say it simply."""
    e = error.lower()
    if "remote branch" in e and "not found" in e:
        return HTTPException(422, f"There is no branch “{branch}” in that repository.")
    if any(s in e for s in ("authentication failed", "could not read username", "could not read password", "403", "401", "not found")):
        return HTTPException(403, NEEDS_TOKEN)
    return HTTPException(422, CANT_REACH)
