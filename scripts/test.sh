#!/bin/sh
# Runs the tests. Without Xcode, the Command Line Tools need to be told where Swift Testing's macros are.
set -e
cd "$(dirname "$0")/.."
plugins="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
if [ -d "$plugins" ]; then exec swift test -Xswiftc -plugin-path -Xswiftc "$plugins"; fi
exec swift test
