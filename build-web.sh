#!/usr/bin/env bash
# Release web build. Then: bash serve-web.sh
# The source map (main.dart.js.map) lets Admin > Errors show Dart files and lines.
# The backend never serves it; leave it out if you host the files elsewhere.
# The app talks to the server it is opened from; no passwords or keys go into the files.
#   API_URL=https://api.example bash build-web.sh   if the backend is at another address
set -euo pipefail
cd "$(dirname "$0")/flutter_app"
command -v flutter >/dev/null || { echo "flutter isn't on PATH."; exit 1; }
[ -d web ] || flutter create --platforms=web --project-name nj_ui_studio . >/dev/null
flutter pub get >/dev/null
flutter build web --release --no-web-resources-cdn --source-maps --dart-define=LOCAL_MODE=false "--dart-define=API_BASE_URL=${API_URL:-}"
echo
echo "Built: $PWD/build/web"
echo "Open it with:  bash \"$(dirname "$PWD")/serve-web.sh\""
