"""One time only: unlocks the first locked page (one build, old format) into a folder."""
import base64, json, os, re, sys, unicodedata
from pathlib import Path
from protect import make_key
src, dst = Path(sys.argv[1]), Path(sys.argv[2])
head = json.loads(re.search(r"^const LOCK = (.*);$", (src / "index.html").read_text(encoding="utf-8"), re.M)[1])
un = base64.b64decode
aes = make_key(unicodedata.normalize("NFC", os.environ["DOWNLOAD_PASSWORD"].strip()), un(head["salt"]), head["iterations"])
info = json.loads(aes.decrypt(un(head["info"]["iv"]), un(head["info"]["data"]), b"info"))
dst.mkdir(parents=True)
for f in info["files"]:
    (dst / f["name"]).write_bytes(aes.decrypt(un(f["iv"]), (src / f"{f['name']}.enc").read_bytes(), f["name"].encode()))
