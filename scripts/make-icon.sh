#!/usr/bin/env bash
# Builds Assets/AppIcon.icns from scripts/make-icon.swift.
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
swift "$PROJECT_DIR/scripts/make-icon.swift" "$TMP/icon.png"
ICONSET="$TMP/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
    sips -z $size $size "$TMP/icon.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) "$TMP/icon.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
mkdir -p "$PROJECT_DIR/Assets"
iconutil -c icns "$ICONSET" -o "$PROJECT_DIR/Assets/AppIcon.icns"
echo "Icon created at: $PROJECT_DIR/Assets/AppIcon.icns"
