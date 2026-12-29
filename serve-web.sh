#!/usr/bin/env bash
# Opens the release web build with its backend, at one address.
# Same database as run.sh: ../studio-data/studio.db. Ctrl+C stops it.
#   bash serve-web.sh            only this PC can open it
#   bash serve-web.sh --office   colleagues on the office network can open it too
set -euo pipefail
cd "$(dirname "$0")"
API_PORT="${API_PORT:-8100}"
ACCOUNTS=flutter_app/dev_accounts.env
[ -f flutter_app/build/web/index.html ] || { echo "No web build yet. Run: bash build-web.sh"; exit 1; }
if [ -n "$(find flutter_app/lib flutter_app/pubspec.yaml -newer flutter_app/build/web/main.dart.js -print -quit)" ]; then
  echo "Note: this web build is older than the code. To see the latest changes, stop and run: bash build-web.sh"
fi
if [ ! -f "$ACCOUNTS" ]; then
  echo "First start: choose a password for the two starting accounts (typing is hidden)."
  ask() {
    REPLY=""
    while [ "${#REPLY}" -lt 10 ]; do read -rsp "  $1, at least 10 characters: " REPLY || { echo; echo "Run this in a terminal."; exit 1; }; echo; done
  }
  ask "Admin, johndeo@gmail.com"; ADMIN_PW="$REPLY"
  ask "User, catdeo@gmail.com"; USER_PW="$REPLY"
  (umask 077; printf 'ADMIN_EMAIL=johndeo@gmail.com\nADMIN_PASSWORD=%s\nUSER_EMAIL=catdeo@gmail.com\nUSER_PASSWORD=%s\n' "$ADMIN_PW" "$USER_PW" > "$ACCOUNTS")
  echo "Saved in $ACCOUNTS. The app asks for a new password after the first sign-in."
fi
echo "Open http://localhost:$API_PORT"
exec python3 backend/start.py --port "$API_PORT" --web-port "${WEB_PORT:-8090}" "$@"
