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
codesign --force --sign - "$out" >/dev/null 2>&1 || true
echo "built $out"
