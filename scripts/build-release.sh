#!/bin/bash
# Build the app and helper together. Print only their directory on stdout.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

# SwiftPM can pass only --sysroot to clang, leaving the linked SDK equal to
# the deployment target. AppKit uses the linked SDK to select its native UI.
if swiftc -help-hidden | grep -F -- '-Xclang-linker ' >/dev/null; then
    set -- "$@" -Xswiftc -Xclang-linker -Xswiftc -isysroot \
        -Xswiftc -Xclang-linker -Xswiftc "$(xcrun --sdk macosx --show-sdk-path)"
fi
swift build -c release "$@" >&2
swift build -c release "$@" --show-bin-path
