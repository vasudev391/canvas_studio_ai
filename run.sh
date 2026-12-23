#!/usr/bin/env bash
# Runs the app in Chrome (demo mode).
#   bash run.sh
set -e
cd "$(dirname "$0")/flutter_app"
if [ ! -f dev_accounts.env ]; then
  SRC="../../canvas_studio_ai/flutter_app/dev_accounts.env"
  if [ -f "$SRC" ]; then
    cp "$SRC" dev_accounts.env && chmod 600 dev_accounts.env
    echo "Copied your accounts and model settings from canvas_studio_ai."
  else
    echo "No dev_accounts.env found. Run canvas_studio_ai/setup.sh first, or copy dev_accounts.example.env to dev_accounts.env and fill it in."
    exit 1
  fi
fi
command -v flutter >/dev/null || { echo "flutter isn't on PATH."; exit 1; }
[ -d web ] || flutter create --platforms=web --project-name nj_ui_studio . >/dev/null
flutter pub get >/dev/null
PORT="${WEB_PORT:-8090}"   # set WEB_PORT to change it
echo "Starting on http://localhost:$PORT …"
exec flutter run -d chrome --web-port "$PORT" --dart-define-from-file=dev_accounts.env --dart-define=LOCAL_MODE=true "$@"
