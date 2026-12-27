#!/bin/bash
# Some standalone Apple Command Line Tools installations omit the Testing
# macro search path on incremental builds. Use the active toolchain's plugin.
set -euo pipefail
cd "$(dirname "$0")/.."
dev="$(xcode-select -p)"
if [[ "${DEVELOPER_DIR:-$dev}" == */CommandLineTools ]]; then
    plugin="$(dirname "$(xcrun --find swiftc)")/../lib/swift/host/plugins/testing/libTestingMacros.dylib"
    if [[ -f "$plugin" ]]; then
        set -- -Xswiftc -Xfrontend -Xswiftc -load-plugin-library -Xswiftc -Xfrontend -Xswiftc "$plugin" "$@"
    fi
fi
exec swift test "$@"
