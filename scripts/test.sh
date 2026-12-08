#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
plugin="$(xcode-select -p)/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
if [ -f "$plugin" ]; then
  exec swift test --disable-xctest -Xswiftc -load-plugin-library -Xswiftc "$plugin" "$@"
fi
exec swift test --disable-xctest "$@"
