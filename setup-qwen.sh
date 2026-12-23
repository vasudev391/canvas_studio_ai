#!/usr/bin/env bash
# Sets up a small Qwen on this PC and points the app at it. Safe to run again.
#   bash setup-qwen.sh                          smallest: qwen3.5:0.8b (about 1.3 GB)
#   bash setup-qwen.sh qwen3-vl:4b              any other Ollama model
#   bash setup-qwen.sh --remove                 stop it and delete Ollama and its models
#
# Ollama goes into your home folder, without sudo. Its official installer is not
# used on purpose: that one can install NVIDIA driver packages. This never does;
# it uses the driver you already have, or the processor if there is none.
set -euo pipefail
cd "$(dirname "$0")"
DIR="$HOME/.local/share/nj-ollama"
UNIT="$HOME/.config/systemd/user/nj-ollama.service"
API=http://127.0.0.1:11434
RELEASE="${OLLAMA_RELEASE:-https://github.com/ollama/ollama/releases/latest/download}"
FILE=ollama-linux-amd64.tar.zst
ACCOUNTS=flutter_app/dev_accounts.env
up() { curl -sf -m 3 "$API/api/version" >/dev/null; }
die() { echo; echo "Stopped: $*"; exit 1; }

if [ "${1:-}" = --remove ]; then
  systemctl --user disable --now nj-ollama 2>/dev/null || true
  rm -f "$UNIT"; rm -rf "$DIR"
  echo "Removed Ollama and its models. LLM_* in $ACCOUNTS is unchanged."
  exit 0
fi
MODEL="${1:-qwen3.5:0.8b}"
[[ "$MODEL" =~ ^[A-Za-z0-9._:/-]+$ ]] || die "'$MODEL' isn't a model name."
[ -f "$ACCOUNTS" ] || die "$ACCOUNTS is missing. Copy flutter_app/dev_accounts.example.env to it first."
command -v zstd >/dev/null || die "zstd is needed to unpack Ollama. Run: sudo apt install zstd"

echo "1/4 Ollama"
if up; then
  echo "    Already running on port 11434; using that one."
  [ -f "$UNIT" ] || echo "    Note: set OLLAMA_CONTEXT_LENGTH=16384 for it. The default (4096 on most cards) is too small for whole screens."
else
  if [ ! -x "$DIR/bin/ollama" ]; then
    [ "$(uname -m)" = x86_64 ] || die "this script is for 64-bit Intel/AMD PCs."
    mkdir -p "$DIR"
    echo "    Downloading (about 2 GB, one time) …"
    curl -fL -C - --progress-bar -o "$DIR/$FILE" "$RELEASE/$FILE" || die "the download failed. Run the script again; it continues where it stopped."
    want=$(curl -fsSL "$RELEASE/sha256sum.txt" | awk -v f="$FILE" '{sub(/^[*.\/]+/, "", $2)} $2==f {print $1}')
    [ -n "$want" ] || die "couldn't get the checksum. Try again later."
    if [ "$(sha256sum "$DIR/$FILE" | cut -d' ' -f1)" != "$want" ]; then rm -f "$DIR/$FILE"; die "the download was damaged. Run the script again."; fi
    zstd -dc "$DIR/$FILE" | tar -xf - -C "$DIR"
    rm -f "$DIR/$FILE"
  fi
  mkdir -p "$(dirname "$UNIT")"
  # 127.0.0.1: only this PC can use the model. 16384: room for a plan plus a whole screen.
  cat > "$UNIT" <<U
[Unit]
Description=Ollama for NJ Canvas AI

[Service]
ExecStart="$DIR/bin/ollama" serve
Environment=OLLAMA_HOST=127.0.0.1:11434
Environment=OLLAMA_CONTEXT_LENGTH=16384
Environment="OLLAMA_MODELS=$DIR/models"
Restart=on-failure

[Install]
WantedBy=default.target
U
  systemctl --user daemon-reload
  systemctl --user enable nj-ollama 2>/dev/null
  systemctl --user restart nj-ollama
  for _ in $(seq 30); do up && break; sleep 1; done
  up || die "Ollama didn't start. See why with: journalctl --user -u nj-ollama -n 30"
  echo "    Running. It starts by itself when you sign in to this PC."
fi

echo "2/4 Model $MODEL"
OLLAMA="$DIR/bin/ollama"; [ -x "$OLLAMA" ] || OLLAMA=$(command -v ollama) || die "Ollama is running but its command isn't on PATH."
"$OLLAMA" pull "$MODEL" || die "couldn't download $MODEL. Check the name at https://ollama.com/library"

echo "3/4 Asking it one question, the way the app does …"
MODEL="$MODEL" python3 - "$API" <<'P' || die "the model didn't answer. See: journalctl --user -u nj-ollama -n 30"
import json, os, sys, time, urllib.request
body = {"model": os.environ["MODEL"], "messages": [{"role": "user", "content": "Reply with one short sentence: what is a login screen?"}],
        "max_tokens": 200, "temperature": 0.2, "stream": False, "reasoning_effort": "none"}
start = time.time()
req = urllib.request.Request(sys.argv[1] + "/v1/chat/completions", json.dumps(body).encode(), {"Content-Type": "application/json"})
try:
    with urllib.request.urlopen(req, timeout=300) as r:
        text = json.load(r)["choices"][0]["message"]["content"].strip()
except urllib.error.HTTPError as e:
    sys.exit(f"    {e.code}: {e.read().decode()[:300]}")
if not text:
    sys.exit("    It sent an empty answer.")
print(f"    \"{text[:200]}\"  ({time.time() - start:.1f} s, including loading)")
P
"$OLLAMA" ps | sed 's/^/    /'

echo "4/4 Saving it in $ACCOUNTS"
READS=$(curl -sf "$API/api/show" -d "{\"model\":\"$MODEL\"}" | python3 -c 'import json,sys; print("true" if "vision" in json.load(sys.stdin).get("capabilities", []) else "false")' || echo false)
MODEL="$MODEL" READS="$READS" python3 - "$ACCOUNTS" <<'P'
import os, sys
path = sys.argv[1]
new = {"LLM_DISPLAY_NAME": f"{os.environ['MODEL']} on this PC", "LLM_PROVIDER": "ollama", "LLM_API_URL": "http://localhost:11434/v1",
       "LLM_MODEL": os.environ["MODEL"], "LLM_READS_IMAGES": os.environ["READS"]}
lines = [l for l in open(path, encoding="utf-8").read().splitlines() if l.split("=", 1)[0].strip() not in new]
with open(path, "w", encoding="utf-8") as f:
    f.write("\n".join(lines + [f"{k}={v}" for k, v in new.items()]) + "\n")
P
echo
echo "Done. Restart the app (Ctrl+C, then: bash run.sh). Admin > AI models should show \"$MODEL on this PC\"."
