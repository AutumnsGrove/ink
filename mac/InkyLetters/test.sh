#!/usr/bin/env bash
# Run the Swift package's tests. With only Command Line Tools selected, Swift Testing's macro plugin lives
# in a subdirectory swift test does not load on its own, so pass its path explicitly.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
cd "$here"

plugin="/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
if [ -f "$plugin" ] && [[ "$(xcode-select -p 2>/dev/null || true)" == *CommandLineTools* ]]; then
  swift test -Xswiftc -load-plugin-library -Xswiftc "$plugin" "$@"
else
  swift test "$@"
fi
