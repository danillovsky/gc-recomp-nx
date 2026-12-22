#!/usr/bin/env bash
# Builds build/switch-debug/nx-port, the MTP tool for any port's folder on the card
# (sdmc:/switch/FOLDER), from the same MTP code as Switch Transfer.app. See port/main.swift.
set -euo pipefail
cd "$(dirname "$0")"
root=$(cd ../../.. && pwd)
out=$root/build/switch-debug
mkdir -p "$out"
xcrun swiftc -O -swift-version 5 -target arm64-apple-macos13 \
    ../Sources/Store.swift ../Sources/MTP.swift port/main.swift \
    -framework IOUSBHost -framework IOKit -o "$out/nx-port"
echo "built: $out/nx-port"
