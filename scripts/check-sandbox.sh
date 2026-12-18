#!/bin/bash
set -euo pipefail

BINARY="$1"

codesign -d --entitlements - --xml "$BINARY" 2>/dev/null \
  | plutil -extract 'com\.apple\.security\.app-sandbox' raw -o - - 2>/dev/null \
  | grep -qx true \
  || { echo "!! $BINARY is not sandboxed: sign it with Resources/entitlements.plist" >&2; exit 1; }

ANSWERS="$(
  {
    echo '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"check-sandbox","version":"1"}}}'
    echo '{"jsonrpc":"2.0","method":"notifications/initialized"}'
    echo '{"jsonrpc":"2.0","id":2,"method":"tools/list"}'
    sleep 3
  } | "$BINARY" 2>/dev/null || true
)"

grep -q '"tools":\[' <<< "$ANSWERS" \
  || { echo "!! $BINARY does not answer tools/list inside its sandbox: compare Resources/entitlements.plist with what it opens at launch" >&2; exit 1; }

echo "    sandboxed, and answering"
