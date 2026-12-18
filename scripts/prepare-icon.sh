#!/bin/bash
set -euo pipefail

DRAWING="$1"
OUTPUT="$2"
APPLICATION="${3:-}"
LARGEST=1048576

mkdir -p "$(dirname "$OUTPUT")"
if git ls-files --error-unmatch "$OUTPUT" >/dev/null 2>&1; then
  echo "!! $OUTPUT is tracked by git. It can hold another company's icon: run git rm --cached on it and ignore it" >&2
  exit 1
fi

if [ -n "$APPLICATION" ] && [ -d "$APPLICATION" ]; then
  FOLDER="$(mktemp -d)"
  trap 'rm -rf "$FOLDER"' EXIT
  cat >"$FOLDER/main.swift" <<'SWIFT'
import AppKit
import UniformTypeIdentifiers

func drawn(_ image: NSImage, cropping: NSRect, side: Int) -> Data? {
    guard
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
    else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGraphicsContext.current?.imageInterpolation = .high
    let scale = CGFloat(side) / cropping.width
    image.draw(
        in: NSRect(
            x: -cropping.minX * scale, y: -cropping.minY * scale, width: 1024 * scale, height: 1024 * scale),
        from: .zero, operation: .copy, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])
}

let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let icon = NSWorkspace.shared.icon(forFile: CommandLine.arguments[1])
let generic = NSWorkspace.shared.icon(for: .applicationBundle)
guard let picture = drawn(icon, cropping: body, side: 512), picture != drawn(generic, cropping: body, side: 512) else {
    FileHandle.standardError.write(Data("macOS gave a generic icon. Run this outside a shell sandbox.\n".utf8))
    exit(1)
}
try picture.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
SWIFT
  swiftc -swift-version 6 -module-cache-path "$FOLDER/modules" "$FOLDER/main.swift" -o "$FOLDER/icon"
  "$FOLDER/icon" "$APPLICATION" "$OUTPUT" -AppleIconAppearanceTheme RegularLight
  echo "    icon of $(basename "$APPLICATION" .app), never to be committed"
else
  cp "$DRAWING" "$OUTPUT"
  echo "    our own drawing"
fi

[ "$(stat -f %z "$OUTPUT")" -le "$LARGEST" ] \
  || { echo "!! $OUTPUT is larger than $LARGEST bytes, which Claude does not show" >&2; exit 1; }
