#!/bin/bash
set -euo pipefail

NAME="apple-spotlight-mcp"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

OUT="$ROOT/dist/$NAME.mcpb"
rm -f "$OUT"

echo "==> Building $NAME (arm64)"
swift build -c release

BINARY=".build/release/$NAME"
[ -f "$BINARY" ] || { echo "!! no release binary found" >&2; exit 1; }

ARCHS="$(lipo -archs "$BINARY")"
[ "$ARCHS" = "arm64" ] \
  || { echo "!! expected arm64 only, got: $ARCHS" >&2; exit 1; }

echo "==> Checking the embedded Info.plist survived linking"
otool -P "$BINARY" | grep -q "CFBundleIdentifier" \
  || { echo "!! Info.plist missing from $BINARY" >&2; exit 1; }

echo "==> Staging bundle"
STAGE="$ROOT/extension"
rm -rf "$STAGE/server"
mkdir -p "$STAGE/server"
cp "$BINARY" "$STAGE/server/$NAME"
chmod +x "$STAGE/server/$NAME"
"$ROOT/scripts/prepare-icon.sh" Resources/icon.png "$STAGE/icon.png" /System/Library/CoreServices/Spotlight.app

IDENTITY="${MCPB_SIGN_IDENTITY:--}"

SIGN_ARGS=(--force --identifier "codes.eneko.$NAME" --sign "$IDENTITY" --entitlements "$ROOT/Resources/entitlements.plist")
if [ "${MCPB_HARDENED:-0}" = "1" ]; then
  SIGN_ARGS+=(--options runtime --timestamp)
fi

codesign "${SIGN_ARGS[@]}" "$STAGE/server/$NAME"

echo "==> Checking the App Sandbox"
"$ROOT/scripts/check-sandbox.sh" "$STAGE/server/$NAME"

echo "==> Checking the tools"
"$ROOT/scripts/check-tools.sh" "$STAGE/server/$NAME" "$STAGE/manifest.json"

FLAGS=$(codesign -dv "$STAGE/server/$NAME" 2>&1 | grep -oE 'flags=[^ ]*' || true)
case "$FLAGS" in
  *linker-signed*) echo "!! still linker-signed ($FLAGS) — TCC will never prompt" >&2; exit 1 ;;
  *) echo "    $FLAGS" ;;
esac

otool -P "$STAGE/server/$NAME" | grep -q "CFBundleIdentifier" \
  || { echo "!! Info.plist lost during signing" >&2; exit 1; }

python3 -c "import json,sys; json.load(open('$STAGE/manifest.json'))" \
  || { echo "!! manifest.json is not valid JSON" >&2; exit 1; }

echo "==> Designated requirement"
codesign -d -r- "$STAGE/server/$NAME" 2>&1 | grep "^designated" | sed 's/^/    /' \
  || echo "    (none — TCC will key on the cdhash and re-prompt after every rebuild)"

echo "==> Packing"
mkdir -p "$ROOT/dist"
( cd "$STAGE" && zip -qrX "$OUT" manifest.json icon.png server )

echo "==> Verifying the executable bit survived"
MODE=$(unzip -Z "$OUT" "server/$NAME" | awk 'NR==1 {print $1}')
case "$MODE" in
  *x*) echo "    mode $MODE — executable" ;;
  *)   echo "!! executable bit lost: $MODE" >&2; exit 1 ;;
esac

echo
echo "Built $OUT ($(du -h "$OUT" | cut -f1))"
echo "Install it by opening the file with Claude."
