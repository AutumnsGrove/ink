#!/usr/bin/env bash
# Build the Inky Letters desktop reader into a .app bundle with swift build.
#
#   mac/InkyLetters/build.sh [output.app]
#
# Output defaults to mac/build/InkyLetters.app (ignored by git).
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
out="${1:-$root/mac/build/InkyLetters.app}"

cd "$here"
swift build -c release
bin="$(swift build -c release --show-bin-path)/InkyLetters"

rm -rf "$out"
mkdir -p "$out/Contents/MacOS" "$out/Contents/Resources"
cp "$bin" "$out/Contents/MacOS/InkyLetters"
cp Info.plist "$out/Contents/Info.plist"

# The sidebar brand mark is the same stencil SVG as the menu bar extra.
cp "$root/mac/InkySync/menubar.svg" "$out/Contents/Resources/menubar.svg"

# The app icon, rendered from the master SVG at every iconset size.
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
swiftc -O -o "$tmp/render_app_icon" render_app_icon.swift
"$tmp/render_app_icon" "$root/web/static/app-icon.svg" "$tmp"
iconutil -c icns "$tmp/AppIcon.iconset" -o "$out/Contents/Resources/AppIcon.icns"

codesign --force --sign - "$out" >/dev/null 2>&1 || true
echo "built $out"
