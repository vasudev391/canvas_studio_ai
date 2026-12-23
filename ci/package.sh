#!/usr/bin/env bash
# Packs a finished web build for the download page: bash ci/package.sh <output folder>
#   nj-canvas-ai.zip       the app with its backend, ready to run
#   nj-canvas-ai-web.zip   only the web files, for a server that already has the backend
# Only files that git tracks are packed (plus the build), so no passwords or data can slip in.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p "$1"; OUT="$(cd "$1" && pwd)"
WEB=flutter_app/build/web
[ -f "$WEB/index.html" ] || { echo "No web build. Run: bash build-web.sh"; exit 1; }
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
APP="$TMP/nj-canvas-ai"

mkdir -p "$APP/$WEB"
git ls-files backend serve-web.sh setup-qwen.sh flutter_app/dev_accounts.example.env | grep -v '^backend/tests/' | tar -cf - -T - | tar -xf - -C "$APP"
cp -r "$WEB/." "$APP/$WEB/"
echo "${BUILD_VERSION:-dev} $(git rev-parse --short HEAD) $(git log -1 --format=%cs)" > "$APP/VERSION.txt"
cat > "$APP/START-HERE.txt" <<'T'
NJ Canvas AI

You need Linux or macOS with Python 3.11 or newer, and internet for the first start.

1. Open a terminal in this folder and run:   bash serve-web.sh
   The first start asks you to choose the admin and user passwords.
2. Open http://localhost:8100 and sign in.
3. To generate screens, connect an AI model: Admin > AI models.
   On a Linux PC, "bash setup-qwen.sh" installs a small Qwen for testing.

Your data is saved in "studio-data", next to this folder. To update, replace this
folder with a newer download and copy flutter_app/dev_accounts.env across.
T
rm -f "$OUT"/nj-canvas-ai*.zip "$OUT/SHA256SUMS.txt"
(cd "$TMP" && zip -qr "$OUT/nj-canvas-ai.zip" nj-canvas-ai)
(cd "$WEB" && zip -qr "$OUT/nj-canvas-ai-web.zip" . -x '*.map' '.last_build_id')
(cd "$OUT" && sha256sum nj-canvas-ai.zip nj-canvas-ai-web.zip > SHA256SUMS.txt)
ls -lh "$OUT"
