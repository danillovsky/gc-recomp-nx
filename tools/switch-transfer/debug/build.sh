#!/usr/bin/env bash
# Command-line MTP tools for the debugging loop with DBI's "Run MTP responder", built into
# build/switch-debug/ from the same MTP code as Switch Transfer.app:
#   nx-fetch DIR            read-only: sdmc:/switch/azkaban-nx/*.txt (log.txt) and the two newest
#                           Atmosphere crash_reports/fatal_errors/erpt_reports, into DIR
#   nx-put FILE... BACKDIR  uploads into sdmc:/switch/azkaban-nx (same names replaced) and
#                           downloads each back into BACKDIR, for a checksum
#   nx-install NSP          sends an NSP to DBI's "SD Card install" storage, which installs it
# Each takes the Switch from macOS's Image Capture daemon (ptpcamerad) for the run.
set -euo pipefail
cd "$(dirname "$0")"
root=$(cd ../../.. && pwd)
out=$root/build/switch-debug
mkdir -p "$out"
for tool in fetch put install; do
    xcrun swiftc -O -swift-version 5 -target arm64-apple-macos13 \
        ../Sources/Store.swift ../Sources/MTP.swift "$tool/main.swift" \
        -framework IOUSBHost -framework IOKit -o "$out/nx-$tool"
done
echo "built: $out/nx-fetch $out/nx-put $out/nx-install"
