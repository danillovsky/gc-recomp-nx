#!/usr/bin/env bash
# Builds the NSP forwarder of Azkaban NX: an installable title whose program is nx-hbloader set to
# start sdmc:/switch/azkaban-nx/azkaban-nx.nro (tools/build_switch_gaze69.sh), with the cover of
# build/switch-sd/icon.jpg. Run after tools/build_switch_gaze69.sh.
#
#   GAZE69_KEYS=/path/to/prod.keys bash tools/build_switch_nsp.sh
#
# Needs under .tools/: nx-hbloader and hacBrewPack checkouts, bin/{hacbrewpack,elf2nso,npdmtool}
# (docs/LABORATORIO.md, "Pacote para o Switch 1"). The keys are the player's own (Lockpick_RCM); they never
# leave this machine and the NSP installs only on a console with Atmosphere and signature patches.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
tools=${GAZE69_TOOLS:-$root/.tools}
python=${GAZE69_PYTHON:-$tools/python/bin/python}
keys=${GAZE69_KEYS:-$root/ProdKeys/prod.keys}
title_id=${GAZE69_TITLE_ID:-01005a0e69a00000}
version=${GAZE69_VERSION:-0.1.0}
sdk=$root/.tools/switch-sdk/opt/devkitpro
sysroot=$sdk/devkitA64/aarch64-none-elf
crt=$sdk/devkitA64/lib/gcc/aarch64-none-elf/15.2.0/pic
bin=$root/.tools/bin
out=$root/build/nsp
[ -f "$keys" ] || { echo "no keys at $keys (set GAZE69_KEYS)" >&2; exit 1; }
rm -rf "$out" && mkdir -p "$out/obj" "$out/exefs" "$out/control" "$out/nsp"

# nx-hbloader, its default NRO pointed at the runner.
sed 's|#define DEFAULT_NRO "sdmc:/hbmenu.nro"|#define DEFAULT_NRO "sdmc:/switch/azkaban-nx/azkaban-nx.nro"|' \
    .tools/nx-hbloader/source/main.c > "$out/obj/main.c"
grep -q 'switch/azkaban-nx/azkaban-nx.nro' "$out/obj/main.c"
flags=(--target=aarch64-none-elf -mcpu=cortex-a57 -O2 -fPIE -ffunction-sections -fdata-sections -D__SWITCH__
       -DVERSION="\"v$version\"" -isystem "$sdk/libnx/include" -isystem "$sysroot/include")
xcrun clang "${flags[@]}" -c "$out/obj/main.c" -o "$out/obj/main.o"
xcrun clang "${flags[@]}" -c .tools/nx-hbloader/source/trampoline.s -o "$out/obj/trampoline.o"
"$python" -m ziglang ld.lld --pie --no-dynamic-linker --gc-sections -z text -z now -z max-page-size=4096 --build-id=sha1 \
    --wrap=exit -T "$root/build/nx/switch-lld.ld" -o "$out/obj/loader.elf" \
    "$crt/crti.o" "$crt/crtbegin.o" "$out/obj/main.o" "$out/obj/trampoline.o" \
    --start-group "$sdk/libnx/lib/libnx.a" "$sysroot/lib/pic/libc.a" "$sysroot/lib/pic/libm.a" \
    "$sysroot/lib/pic/libsysbase.a" "$crt/libgcc.a" --end-group "$crt/crtend.o" "$crt/crtn.o"
"$bin/elf2nso" "$out/obj/loader.elf" "$out/exefs/main"

# Program description: nx-hbloader's own, under the forwarder's title ID.
"$python" - .tools/nx-hbloader/hbl.json "$out/obj/npdm.json" "$title_id" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["name"] = "azkaban-nx"
# An installed title is an application (application_type 1): hbl.json declares 2, a system
# applet type for the Album override, and AM then refuses the game's application proxy
# (2345-0031, LibnxError_InitFail_AM, before main), as the first test on the Switch 1 showed.
for cap in d["kernel_capabilities"]:
    if cap.get("type") == "application_type":
        cap["value"] = 1
# Current npdmtool reads program_id*, older JSON and hacBrewPack say title_id*: both are set.
for prefix in ("title_id", "program_id"):
    for suffix in ("", "_range_min", "_range_max"):
        d[prefix + suffix] = "0x" + sys.argv[3]
json.dump(d, open(sys.argv[2], "w"), indent=4)
PY
"$bin/npdmtool" "$out/obj/npdm.json" "$out/exefs/main.npdm"

# Control data: name, publisher, version and the cover.
"$tools/bin/nacptool" --create "Harry Potter and the Prisoner of Azkaban" "Azkaban NX" "$version" "$out/control/control.nacp"
cp build/switch-sd/icon.jpg "$out/control/icon_AmericanEnglish.dat"

# hacBrewPack's 2019 keyset reader rejects some newer prod.keys entries: it gets only the keys it
# uses, in a file removed afterwards.
umask 077
grep -E '^[[:space:]]*(header_key|key_area_key_application_[0-9a-fA-F]{2})[[:space:]]*=' "$keys" > "$out/keys.txt"
trap 'rm -f "$out/keys.txt"' EXIT
(cd "$out" && "$bin/hacbrewpack" -k keys.txt --titleid "$title_id" \
    --titlename "Harry Potter and the Prisoner of Azkaban" --titlepublisher "Azkaban NX" \
    --exefsdir exefs --controldir control --noromfs --nologo \
    --nspdir nsp --ncadir nca --tempdir temp --backupdir backup)
nsp="$root/build/switch-sd/Harry Potter and the Prisoner of Azkaban [$title_id][v0].nsp"
mv "$out/nsp/$title_id.nsp" "$nsp"
chmod 644 "$nsp"

# One folder to copy: switch/azkaban-nx/ for the SD card's root, the NSP to install, and a guide.
# GAZE69_DISC adds the disc image (hard-linked when it is on the same volume).
package=$root/build/switch-package
rm -rf "$package" && mkdir -p "$package/switch/azkaban-nx"
cp build/switch-sd/switch/azkaban-nx/{azkaban-nx.nro,gaze69.cfg,controls.ini} "$package/switch/azkaban-nx/"
cp "$nsp" "$package/"
if [ -n "${GAZE69_DISC:-}" ] && [ -f "$GAZE69_DISC" ]; then
    ln "$GAZE69_DISC" "$package/switch/azkaban-nx/$(basename "$GAZE69_DISC")" 2>/dev/null ||
        cp "$GAZE69_DISC" "$package/switch/azkaban-nx/"
fi
cp ports/gaze69/switch/LEIA-ME.txt "$package/"
ls -laR "$package"
