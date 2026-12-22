#!/usr/bin/env bash
# Builds "GC Recomp NX.app" (tools/recomp-app) into build/recomp-app/.
#
# The app carries what was built before it (docs/LABORATORIO.md, "Aplicativo de Mac"):
#   the Mac runners and the translator   build/azkaban-nx, build/chamber-nx, build/gc-nx
#   ANGLE, SwiftShader and SDL2          .tools/angle, .tools/sdl2
#   the Switch runners (NRO)             build/switch-sd, build/ghse69, build/generic
#   the NSP forwarder's loader and tools .tools/nx-hbloader, .tools/bin, the Switch SDK
# A runner that was not built is left out, and the app says so when its game is opened.
# Nothing of a game goes into the app: no disc, cover or texture pack (a pack is built by the
# player, from the textures their own disc shows).
set -euo pipefail
cd "$(dirname "$0")"
root=$(cd ../.. && pwd)
out=$root/build/recomp-app
# APP_PUBLIC=1 builds the copy that is published (build/recomp-app-public/, with a zip): no cover
# in the ports' NROs, no folder of this machine inside the programs, the licenses of what it carries.
public=${APP_PUBLIC:-0}
[ "$public" != 1 ] || out=$root/build/recomp-app-public
# Assembled and signed outside synced folders (a File Provider adds Finder metadata that codesign rejects).
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
app="$stage/GC Recomp NX.app"
res="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$res/bin" "$res/lib" "$res/ports"

# The MTP code is Switch Transfer's: one copy for both apps.
xcrun swiftc -O -swift-version 5 -target arm64-apple-macos13 -parse-as-library \
    Sources/Engine.swift Sources/Switch.swift Sources/App.swift ../switch-transfer/Sources/Store.swift ../switch-transfer/Sources/MTP.swift \
    -framework SwiftUI -framework AppKit -framework UniformTypeIdentifiers -framework IOUSBHost -framework IOKit \
    -o "$app/Contents/MacOS/GCRecompNX"

# A Mac program of the bundle finds ANGLE and SDL2 in the bundle's lib/, not in the build tree.
program() {
    [ -f "$1" ] || { echo "left out (not built): ${1#"$root"/}" >&2; return 0; }
    local to
    to="$res/bin/$(basename "$1")"
    cp "$1" "$to"
    otool -l "$to" | awk '/LC_RPATH/ { getline; getline; print $2 }' | while read -r old; do
        install_name_tool -delete_rpath "$old" "$to"
    done
    install_name_tool -add_rpath @executable_path/../lib "$to"
}
# The tool that enlarges textures and builds textures.hdpack (tools/hd-textures; macOS 26 or later).
[ -x "$root/build/hd-textures/hdpack" ] || sh "$root/tools/hd-textures/build.sh" >/dev/null || true
if [ -x "$root/build/hd-textures/hdpack" ]; then cp "$root/build/hd-textures/hdpack" "$res/bin/hdpack"; else echo "left out (not built): build/hd-textures/hdpack" >&2; fi
program "$root/build/gc-nx/gcnx-translate"
program "$root/build/gc-nx/gc-nx"
program "$root/build/chamber-nx/chamber-nx"
program "$root/build/azkaban-nx/azkaban-nx"
[ -f "$res/bin/gcnx-translate" ] || { echo "the app needs build/gc-nx/gcnx-translate (docs/LABORATORIO.md)" >&2; exit 1; }
cp "$root/.tools/angle/libEGL.dylib" "$root/.tools/angle/libGLESv2.dylib" "$root/.tools/angle/libvk_swiftshader.dylib" \
    "$root/.tools/angle/vk_swiftshader_icd.json" "$root/.tools/sdl2/lib/libSDL2-2.0.0.dylib" "$res/lib/"

# A port's files for the card, as tools/build_switch_port_nsp.sh lays them out.
port() {  # KEY NRO [CONFIG]
    local to="$res/ports/$1"
    mkdir -p "$to/switch"
    [ -z "${3:-}" ] || cp "$root/tools/$3" "$to/$3"
    cp "$root/ports/$1/switch/controls.ini" "$root/ports/$1/switch/LEIA-ME.txt" "$to/switch/"
    cp "$root/ports/common/switch/IMAGEM.txt" "$root/ports/common/switch/TEXTURAS.txt" "$to/switch/"
    # The textures a port asks for in 4x (faces, signs): keys of the game's textures, no image.
    [ ! -f "$root/ports/$1/textures.rules" ] || cp "$root/ports/$1/textures.rules" "$to/textures.rules"
    if [ -f "$2" ]; then cp "$2" "$to/switch/"; else echo "left out (not built): ${2#"$root"/}" >&2; fi
}
port gaze69 "$root/build/switch-sd/switch/azkaban-nx/azkaban-nx.nro" gaze69.cfg
port ghse69 "$root/build/ghse69/switch-sd/switch/chamber-nx/chamber-nx.nro" ghse69.cfg
port generic "$root/build/generic/switch-sd/switch/gc-nx/gc-nx.nro"

# The NSP forwarder's parts (Sources/Switch.swift): the native packing tools, and nx-hbloader
# compiled once with a marked, 255-byte place where the app writes each game's NRO path. Built
# as tools/build_switch_port_nsp.sh builds a port's loader; left out without the Switch SDK.
sdk=$root/.tools/switch-sdk/opt/devkitpro
sysroot=$sdk/devkitA64/aarch64-none-elf
crt=$sdk/devkitA64/lib/gcc/aarch64-none-elf/15.2.0/pic
script=$root/build/generic/nx/switch-lld.ld
python=$root/.tools/python/bin/python
if [ -f "$root/.tools/nx-hbloader/source/main.c" ] && [ -f "$script" ] && [ -f "$sdk/libnx/lib/libnx.a" ] &&
   [ -x "$root/.tools/bin/hacbrewpack" ] && [ -x "$root/.tools/bin/elf2nso" ] && [ -x "$root/.tools/bin/npdmtool" ] && [ -x "$root/.tools/bin/nacptool" ]; then
    mkdir -p "$res/switch" "$stage/loader"
    place="GCNX-NRO-PATH:$(printf '@%.0s' $(seq 1 241))"   # 14 + 241 = 255 bytes
    sed "s|#define DEFAULT_NRO \"sdmc:/hbmenu.nro\"|#define DEFAULT_NRO \"$place\"|" \
        "$root/.tools/nx-hbloader/source/main.c" > "$stage/loader/main.c"
    grep -q "GCNX-NRO-PATH:" "$stage/loader/main.c"
    flags=(--target=aarch64-none-elf -mcpu=cortex-a57 -O2 -fPIE -ffunction-sections -fdata-sections -D__SWITCH__
           -DVERSION="\"v0.1.0\"" -isystem "$sdk/libnx/include" -isystem "$sysroot/include")
    xcrun clang "${flags[@]}" -c "$stage/loader/main.c" -o "$stage/loader/main.o"
    xcrun clang "${flags[@]}" -c "$root/.tools/nx-hbloader/source/trampoline.s" -o "$stage/loader/trampoline.o"
    "$python" -m ziglang ld.lld --pie --no-dynamic-linker --gc-sections -z text -z now -z max-page-size=4096 --build-id=sha1 \
        --wrap=exit -T "$script" -o "$res/switch/loader.elf" \
        "$crt/crti.o" "$crt/crtbegin.o" "$stage/loader/main.o" "$stage/loader/trampoline.o" \
        --start-group "$sdk/libnx/lib/libnx.a" "$sysroot/lib/pic/libc.a" "$sysroot/lib/pic/libm.a" \
        "$sysroot/lib/pic/libsysbase.a" "$crt/libgcc.a" --end-group "$crt/crtend.o" "$crt/crtn.o"
    [ "$(grep -c "GCNX-NRO-PATH:" "$res/switch/loader.elf")" = 1 ]
    cp "$root/.tools/nx-hbloader/hbl.json" "$res/switch/hbl.json"
    cp "$root/.tools/bin/hacbrewpack" "$root/.tools/bin/elf2nso" "$root/.tools/bin/npdmtool" "$root/.tools/bin/nacptool" "$res/bin/"
else
    echo "left out (no Switch SDK or tools): the NSP forwarder" >&2
fi

# The icon, drawn here (icon.swift).
xcrun swiftc -O icon.swift -framework AppKit -o "$stage/icon"
"$stage/icon" "$stage/icon.png"
mkdir "$stage/AppIcon.iconset"
for size in 16 32 128 256 512; do
    sips -z $size $size "$stage/icon.png" --out "$stage/AppIcon.iconset/icon_${size}x${size}.png" > /dev/null
    sips -z $((size * 2)) $((size * 2)) "$stage/icon.png" --out "$stage/AppIcon.iconset/icon_${size}x${size}@2x.png" > /dev/null
done
iconutil -c icns "$stage/AppIcon.iconset" -o "$res/AppIcon.icns"

cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>GC Recomp NX</string>
    <key>CFBundleDisplayName</key><string>GC Recomp NX</string>
    <key>CFBundleIdentifier</key><string>local.gc-recomp-nx.app</string>
    <key>CFBundleExecutable</key><string>GCRecompNX</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key><string>Imagem de disco de GameCube</string>
            <key>CFBundleTypeRole</key><string>Viewer</string>
            <key>LSHandlerRank</key><string>Alternate</string>
            <key>CFBundleTypeExtensions</key>
            <array><string>iso</string><string>gcm</string><string>rvz</string></array>
        </dict>
        <dict>
            <key>CFBundleTypeName</key><string>Arquivo compactado com imagem de disco</string>
            <key>CFBundleTypeRole</key><string>Viewer</string>
            <key>LSHandlerRank</key><string>None</string>
            <key>CFBundleTypeExtensions</key>
            <array><string>zip</string><string>7z</string></array>
        </dict>
    </array>
</dict>
</plist>
PLIST

if [ "$public" = 1 ]; then
    python3 -I "$root/tools/recomp-app/public.py" "$app/Contents"
    lic=$res/licenses
    mkdir -p "$lic"
    cp "$root/LICENSE" "$lic/gc-recomp-nx, gekko-recomp, Starlet (GPL-3.0).txt"
    cp "$root/.tools/hacBrewPack/LICENSE" "$lic/hacBrewPack.txt"
    cp "$root/.tools/hacBrewPack/LICENSES/hactool.LICENSE" "$lic/hactool (in hacBrewPack).txt"
    cp "$root/.tools/hacBrewPack/LICENSES/switch-tools.LICENSE" "$lic/switch-tools (elf2nso, npdmtool, nacptool, elf2nro).txt"
    cp "$root/.tools/hacBrewPack/mbedtls/LICENSE" "$lic/mbedtls (in hacBrewPack).txt"
    cp "$root/.tools/nx-hbloader/LICENSE.md" "$lic/nx-hbloader.txt"
    cp "$root/.tools/sdl2/share/licenses/SDL2/LICENSE.txt" "$lic/SDL2.txt"
    cp LICENCAS.txt "$lic/LEIA-ME.txt"
fi

xattr -cr "$app"
# install_name_tool voids a signature: every program and library is signed again, then the app.
for file in "$res"/bin/* "$res"/lib/*.dylib; do codesign -f -s - "$file" 2> /dev/null; done
codesign -f -s - "$app"
mkdir -p "$out" && rm -rf "$out/GC Recomp NX.app"
ditto "$app" "$out/GC Recomp NX.app"
cp LEIA-ME.txt "$out/LEIA-ME.txt"   # the guide that goes beside the app
if [ "$public" = 1 ]; then
    cp LICENCAS.txt "$out/LICENCAS.txt"
    pack=$(mktemp -d)
    mkdir "$pack/GC Recomp NX"
    ditto "$out/GC Recomp NX.app" "$pack/GC Recomp NX/GC Recomp NX.app"
    cp "$out/LEIA-ME.txt" "$out/LICENCAS.txt" "$pack/GC Recomp NX/"
    rm -f "$out"/*.zip
    ditto -c -k --norsrc --keepParent "$pack/GC Recomp NX" "$out/GC-Recomp-NX-mac-arm64.zip"   # one name for every version: the README links to the latest
    rm -rf "$pack"
    ls -l "$out"/*.zip
fi
du -sh "$out/GC Recomp NX.app" | cut -f1
echo "$out/GC Recomp NX.app"
