#!/usr/bin/env bash
# Builds the Nintendo Switch runner of one port (ports/ID) and assembles its SD card folder:
#   build/ID/switch-sd/switch/TARGET/{TARGET.nro, CONFIG, controls.ini}
# TARGET, CONFIG and the title come from ports/ID/port.env. Copy that switch/ folder to the SD
# card and add the disc image (.rvz, .iso or .gcm) beside the NRO.
#
#   bash tools/build_switch_port.sh ghse69
#
# Needs: bash tools/setup.sh switch, the gekko-recomp worktree with the patches
# (docs/LABORATORIO.md), and PORT_ICON (a 256x256 JPEG) for the NRO's icon, default
# build/ID/icon.jpg when present. tools/build_switch_gaze69.sh is the same build for the first
# port, which predates this script.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
id=${1:?usage: bash tools/build_switch_port.sh ID}
[ -f "ports/$id/port.env" ] || { echo "no ports/$id/port.env" >&2; exit 1; }
. "ports/$id/port.env"
tools=${PORT_TOOLS:-$root/.tools}
python=${PORT_PYTHON:-$tools/python/bin/python}
cmake=${PORT_CMAKE:-$tools/python/bin/cmake}
sdk=$root/.tools/switch-sdk/opt/devkitpro
out=$root/build/$id/nx
sd=$root/build/$id/switch-sd/switch/$PORT_TARGET
mkdir -p "$out" "$sd"

# Apple's ar drops ELF members: archives use LLVM's ar and ranlib from the pinned Zig package.
for tool in ar ranlib; do
    printf '#!/bin/sh\nexec "%s" -m ziglang %s "$@"\n' "$python" "$tool" > "$out/nx-$tool"
    chmod +x "$out/nx-$tool"
done

# LLD needs an explicit TLS program header for the libnx TLS relocations (as tools/build_switch.sh).
"$python" - "$sdk/libnx/switch.ld" "$out/switch-lld.ld" <<'PY'
from pathlib import Path
import sys
script = Path(sys.argv[1]).read_text()
script = script.replace("dyn    PT_DYNAMIC;", "dyn    PT_DYNAMIC;\n\ttls    PT_TLS FLAGS(4);", 1)
for name in (".tdata", ".tbss"):
    marker = f"\n\t{name} :"
    before, section = script.split(marker, 1)
    script = before + marker + section.replace("} :data", "} :data :tls", 1)
Path(sys.argv[2]).write_text(script)
PY

# The toolchain file and the Switch layer are still kept in the first port (ports/gaze69).
"$cmake" -S "ports/$id" -B "$out" -DCMAKE_TOOLCHAIN_FILE="$root/ports/gaze69/switch-toolchain.cmake" -DCMAKE_BUILD_TYPE=Release \
    -DSTARLET_GLES_INCLUDE_DIR="$sdk/portlibs/switch/include" -DSTARLET_GLES_LIBRARY="$sdk/portlibs/switch/lib/libGLESv2.a" \
    -DSDL2_INCLUDE_DIR="$sdk/portlibs/switch/include/SDL2" -DSDL2_LIBRARY="$sdk/portlibs/switch/lib/libSDL2.a" \
    -DCMAKE_THREAD_LIBS_INIT="" -DCMAKE_HAVE_THREADS_LIBRARY=1 -DCMAKE_USE_PTHREADS_INIT=1 -DThreads_FOUND=TRUE \
    -DCMAKE_AR="$out/nx-ar" -DCMAKE_RANLIB="$out/nx-ranlib" \
    -DNX_LLD="$python;-m;ziglang;ld.lld" -DNX_LINKER_SCRIPT="$out/switch-lld.ld" > "$out/configure.log"
"$cmake" --build "$out" --target "$PORT_TARGET" --parallel 8

"$tools/bin/nacptool" --create "$PORT_TITLE" "$PORT_AUTHOR" "$PORT_VERSION" "$out/$PORT_TARGET.nacp"
icon=${PORT_ICON:-$root/build/$id/icon.jpg}
icon_args=()
[ -f "$icon" ] && icon_args=(--icon="$icon")
"$tools/bin/elf2nro" "$out/$PORT_TARGET" "$sd/$PORT_TARGET.nro" --nacp="$out/$PORT_TARGET.nacp" ${icon_args[@]+"${icon_args[@]}"}
"$python" tools/verify_switch.py "$out/$PORT_TARGET" "$sd/$PORT_TARGET.nro"
[ -z "${PORT_CONFIG:-}" ] || cp "tools/$PORT_CONFIG" "$sd/$PORT_CONFIG"   # the generic runner has none
[ -f "$sd/controls.ini" ] || cp "ports/$id/switch/controls.ini" "$sd/controls.ini"   # keeps the player's edits
ls -la "$sd"
