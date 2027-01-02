#!/usr/bin/env bash
# The web app for the download site: bash ci/build-hosted.sh [output folder]
# Browser-only mode: accounts, chats, projects and model settings stay in the
# browser and the app calls the model itself, so it needs no backend. No password
# is built in: the first account made in a browser is its admin.
# BASE_HREF is where it is served, /canvas_studio_ai/app/ on GitHub Pages.
# Then lock it: python3 ci/lock_app.py <output folder> <page folder>/app --version <version>
set -euo pipefail
DEST="${1:-$(dirname "$0")/../flutter_app/build/hosted}"
OUT="$(mkdir -p "$DEST" && cd "$DEST" && pwd)"
cd "$(dirname "$0")/../flutter_app"
command -v flutter >/dev/null || { echo "flutter isn't on PATH."; exit 1; }
[ -d web ] || flutter create --platforms=web --project-name nj_ui_studio . >/dev/null
flutter pub get >/dev/null
flutter build web --release --no-web-resources-cdn --no-wasm-dry-run \
  --base-href "${BASE_HREF:-/canvas_studio_ai/app/}" \
  --dart-define=LOCAL_MODE=true --dart-define=FIRST_ACCOUNT_ADMIN=true \
  -o "$OUT"
echo "Built: $OUT"
