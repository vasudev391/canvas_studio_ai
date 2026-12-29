#!/usr/bin/env bash
# Backend + the app in Chrome, for development.
#   bash run.sh                 data goes to ../studio-data/studio.db
#   LOCAL_MODE=true bash run.sh the app alone, data stays in the browser
# Ports: API_PORT=8100 WEB_PORT=8090. Ctrl+C stops both.
set -euo pipefail
cd "$(dirname "$0")"
API_PORT="${API_PORT:-8100}"; WEB_PORT="${WEB_PORT:-8090}"
command -v flutter >/dev/null || { echo "flutter isn't on PATH."; exit 1; }
[ -f flutter_app/dev_accounts.env ] || { echo "Copy flutter_app/dev_accounts.example.env to flutter_app/dev_accounts.env and fill it in."; exit 1; }

if [ "${LOCAL_MODE:-false}" = true ]; then
  args=(--dart-define-from-file=dev_accounts.env --dart-define=LOCAL_MODE=true)
else
  python3 backend/start.py --port "$API_PORT" --web-port "$WEB_PORT" &
  API=$!
  sleep 2
  kill -0 $API 2>/dev/null || wait $API || exit 1  # refused to start: the reason is above
  trap 'kill $API 2>/dev/null || true; wait $API 2>/dev/null || true' EXIT  # wait: the port must be free again
  until curl -sf "http://127.0.0.1:$API_PORT/api/health" 2>/dev/null | grep -q nj-canvas-ai; do
    kill -0 $API 2>/dev/null || { echo "The backend didn't start; see the message above."; exit 1; }
    sleep 1
  done
  args=(--dart-define=LOCAL_MODE=false "--dart-define=API_BASE_URL=http://localhost:$API_PORT")
fi

cd flutter_app
[ -d web ] || flutter create --platforms=web --project-name nj_ui_studio . >/dev/null
flutter pub get >/dev/null
echo "Starting on http://localhost:$WEB_PORT …"
flutter run -d chrome --web-port "$WEB_PORT" "${args[@]}" "$@"
