#!/usr/bin/env bash
# Opens the release web build with its backend, at one address.
# Same database as run.sh: ../studio-data/studio.db. Ctrl+C stops it.
set -euo pipefail
cd "$(dirname "$0")"
API_PORT="${API_PORT:-8100}"
[ -f flutter_app/build/web/index.html ] || { echo "No web build yet. Run: bash build-web.sh"; exit 1; }
echo "Open http://localhost:$API_PORT"
exec python3 backend/start.py --port "$API_PORT" --web-port "${WEB_PORT:-8090}"
