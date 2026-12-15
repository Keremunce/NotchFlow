#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SRC_APP="$ROOT_DIR/build/NotchFlow.app"
DEST_APP="/Applications/NotchFlow.app"

if [[ ! -d "$SRC_APP" ]]; then
    "$ROOT_DIR/scripts/build_app.sh"
fi

if pgrep -x "NotchFlow" >/dev/null 2>&1; then
    echo "Stopping running NotchFlow instance..."
    pkill -x "NotchFlow" || true
    sleep 0.5
fi

echo "Installing to ${DEST_APP}..."
rm -rf "$DEST_APP"
cp -R "$SRC_APP" "$DEST_APP"
echo "Installed! Launching NotchFlow..."
open "$DEST_APP"
