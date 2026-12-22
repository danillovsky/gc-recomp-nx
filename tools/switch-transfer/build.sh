#!/usr/bin/env bash
# Builds "Switch Transfer.app" (tools/switch-transfer) into build/switch-transfer/.
# The icon is macOS's own external USB drive icon, copied from the system at build time (it is
# Apple's artwork, so it stays out of the repository).
set -euo pipefail
cd "$(dirname "$0")"
root=$(cd ../.. && pwd)
out=$root/build/switch-transfer
# Assembled and signed outside synced folders (a File Provider adds Finder metadata that codesign rejects).
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
app="$stage/Switch Transfer.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
xcrun swiftc -O -swift-version 5 -target arm64-apple-macos13 -parse-as-library \
    Sources/Store.swift Sources/MTP.swift Sources/App.swift \
    -framework IOUSBHost -framework IOKit -framework SwiftUI -framework AppKit -framework UniformTypeIdentifiers \
    -o "$app/Contents/MacOS/SwitchTransfer"
icon=/System/Library/Extensions/IOStorageFamily.kext/Contents/Resources/External.icns
[ -f "$icon" ] && cp "$icon" "$app/Contents/Resources/AppIcon.icns"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Switch Transfer</string>
    <key>CFBundleDisplayName</key><string>Switch Transfer</string>
    <key>CFBundleIdentifier</key><string>local.azkaban-nx.switch-transfer</string>
    <key>CFBundleExecutable</key><string>SwitchTransfer</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
xattr -cr "$app"   # Finder metadata on the copied icon blocks signing
codesign -f -s - "$app"
mkdir -p "$out" && rm -rf "$out/Switch Transfer.app"
ditto "$app" "$out/Switch Transfer.app"
echo "$out/Switch Transfer.app"
