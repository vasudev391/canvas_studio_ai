"""Where an AI model may live: this computer or the company network.

The server calls the address, so any other one would send documents to a cloud
service. The name alone proves nothing; what counts is the
address it leads to."""

import ipaddress
import socket

import httpx

OUTSIDE = "Use a self-hosted model: an address on this computer or the company network, such as http://10.0.0.5:8000/v1."


def _inside(ip: str) -> bool:
    a = ipaddress.ip_address(ip.split("%")[0])
    a = getattr(a, "ipv4_mapped", None) or a
    return a.is_private and not (a.is_link_local or a.is_unspecified or a.is_multicast)


def problem(base_url: str, *paths: str, must_exist: bool = True) -> str | None:
    """Why these addresses can't be called, or None. [must_exist]: a name nobody
    knows is a problem too (when saving it isn't: the network may be off)."""
    for path in paths or ("",):
        if path and not path.startswith("/"):  # "@other.host/" would change where it leads
            return "The paths of an AI model must start with /."
        try:
            url = httpx.URL(base_url.strip().rstrip("/") + path)  # read by the same code that calls it
        except (httpx.InvalidURL, ValueError):
            return OUTSIDE
        if url.scheme not in ("http", "https") or not url.host:
            return OUTSIDE
        try:
            found = socket.getaddrinfo(url.host, url.port or (443 if url.scheme == "https" else 80), proto=socket.IPPROTO_TCP)
        except (OSError, UnicodeError):
            if must_exist:
                return f"The server can't find {url.host}. Check the address, and that this computer is on the company network."
            continue
        if not all(_inside(f[4][0]) for f in found):
            return OUTSIDE
    return None
