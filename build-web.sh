#!/usr/bin/env bash
# Release web build.
#   bash build-web.sh                              demo build, for this PC only
#   API_URL=https://your-server bash build-web.sh  server build, safe to host
set -euo pipefail
cd "$(dirname "$0")/flutter_app"
command -v flutter >/dev/null || { echo "flutter isn't on PATH."; exit 1; }
[ -d web ] || flutter create --platforms=web --project-name nj_ui_studio . >/dev/null
flutter pub get >/dev/null

if [ -n "${API_URL:-}" ]; then
  args=(--dart-define=LOCAL_MODE=false "--dart-define=API_BASE_URL=$API_URL")
else
  [ -f dev_accounts.env ] || { echo "dev_accounts.env is missing."; exit 1; }
  tmp="$(mktemp --suffix=.env)"; trap 'rm -f "$tmp"' EXIT
  # The API key never goes into the built files.
  sed '/^[[:space:]]*LLM_API_KEY[[:space:]]*=/d' dev_accounts.env > "$tmp"
  args=(--dart-define=LOCAL_MODE=true "--dart-define-from-file=$tmp")
  echo "Demo build: the login passwords are readable inside the built files. Do not host or share it."
fi

flutter build web --release --no-web-resources-cdn "${args[@]}"
echo
echo "Built: $PWD/build/web"
echo "Open it with:  python3 -m http.server 8090 --bind 127.0.0.1 --directory \"$PWD/build/web\""
