#!/usr/bin/env bash
# Builds the Nintendo Switch runner of GAZE69 (ports/gaze69) and assembles the SD card folder:
#   build/switch-sd/switch/azkaban-nx/{azkaban-nx.nro, gaze69.cfg, controls.ini}
# Copy that switch/ folder to the SD card and add the disc image (.rvz, .iso or .gcm) beside the NRO.
# Needs: bash tools/setup.sh switch, the gekko-recomp worktree with the patch (docs/LABORATORIO.md), and
# GAZE69_ICON (a 256x256 JPEG) for the NRO's icon, default build/switch-sd/icon.jpg when present.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
tools=${GAZE69_TOOLS:-$root/.tools}
python=${GAZE69_PYTHON:-$tools/python/bin/python}
cmake=${GAZE69_CMAKE:-$tools/python/bin/cmake}
sdk=$root/.tools/switch-sdk/opt/devkitpro
out=$root/build/nx
sd=$root/build/switch-sd/switch/azkaban-nx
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

"$cmake" -S ports/gaze69 -B "$out" -DCMAKE_TOOLCHAIN_FILE="$root/ports/gaze69/switch-toolchain.cmake" -DCMAKE_BUILD_TYPE=Release \
    -DSTARLET_GLES_INCLUDE_DIR="$sdk/portlibs/switch/include" -DSTARLET_GLES_LIBRARY="$sdk/portlibs/switch/lib/libGLESv2.a" \
    -DSDL2_INCLUDE_DIR="$sdk/portlibs/switch/include/SDL2" -DSDL2_LIBRARY="$sdk/portlibs/switch/lib/libSDL2.a" \
    -DCMAKE_THREAD_LIBS_INIT="" -DCMAKE_HAVE_THREADS_LIBRARY=1 -DCMAKE_USE_PTHREADS_INIT=1 -DThreads_FOUND=TRUE \
    -DCMAKE_AR="$out/nx-ar" -DCMAKE_RANLIB="$out/nx-ranlib" \
    -DNX_LLD="$python;-m;ziglang;ld.lld" -DNX_LINKER_SCRIPT="$out/switch-lld.ld" > "$out/configure.log"
"$cmake" --build "$out" --target azkaban-nx --parallel 8

version=0.1.0
"$tools/bin/nacptool" --create "Harry Potter and the Prisoner of Azkaban" "Azkaban NX" "$version" "$out/azkaban-nx.nacp"
icon=${GAZE69_ICON:-$root/build/switch-sd/icon.jpg}
icon_args=()
[ -f "$icon" ] && icon_args=(--icon="$icon")
"$tools/bin/elf2nro" "$out/azkaban-nx" "$sd/azkaban-nx.nro" --nacp="$out/azkaban-nx.nacp" ${icon_args[@]+"${icon_args[@]}"}
cp tools/gaze69.cfg "$sd/gaze69.cfg"
[ -f "$sd/controls.ini" ] || cp ports/gaze69/switch/controls.ini "$sd/controls.ini"   # keeps the player's edits
ls -la "$sd"
