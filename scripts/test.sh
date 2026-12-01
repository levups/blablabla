#!/bin/sh
# Runs the tests. With the Command Line Tools only (no Xcode), Swift Build's
# explicit module builds sometimes lose the Swift Testing macro plugin
# ("plugin for module 'TestingMacros' not found"): pass it explicitly.
set -eu
cd "$(dirname "$0")/.."
plugin=/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib
if [ "$(xcode-select -p 2>/dev/null)" = /Library/Developer/CommandLineTools ] && [ -f "$plugin" ]; then
  exec swift test -Xswiftc -load-plugin-library -Xswiftc "$plugin" "$@"
fi
exec swift test "$@"
