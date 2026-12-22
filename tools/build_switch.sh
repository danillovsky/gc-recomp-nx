#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

python=.tools/python/bin/python
cmake=.tools/python/bin/cmake
sdk=.tools/switch-sdk/opt/devkitpro
sysroot="$sdk/devkitA64/aarch64-none-elf"
crt="$sdk/devkitA64/lib/gcc/aarch64-none-elf/15.2.0/pic"
out=build/switch
generated=build/host/recompiled/generated
dolrecomp=.tools/DolRecomp/src

"$cmake" -S . -B build/host -DCMAKE_BUILD_TYPE=Release
"$cmake" --build build/host --target translate_probe
mkdir -p "$out"

sources=(
    src/switch_main.c
    src/probe.c
    "$generated/chunks/chunk_0000_text0_80003100.c"
    "$dolrecomp/cpu/cpu.c"
)
objects=()
for source in "${sources[@]}"; do
    object="$out/$(basename "$source" .c).o"
    xcrun clang --target=aarch64-none-elf -mcpu=cortex-a57 -O2 -std=c11 \
        -fPIE -ffunction-sections -fdata-sections -D__SWITCH__ \
        -isystem "$sysroot/include" -isystem "$sdk/libnx/include" \
        -I"$generated" -I"$dolrecomp" -c "$source" -o "$object"
    objects+=("$object")
done

# LLD needs an explicit TLS program header for the libnx TLS relocations.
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

"$python" -m ziglang ld.lld --pie --no-dynamic-linker --gc-sections \
    -z text -z now -z max-page-size=4096 --build-id=sha1 \
    -T "$out/switch-lld.ld" -o "$out/ppc-probe.elf" \
    "$crt/crti.o" "$crt/crtbegin.o" "${objects[@]}" \
    --start-group "$sdk/libnx/lib/libnx.a" "$sysroot/lib/pic/libc.a" \
    "$sysroot/lib/pic/libm.a" "$sysroot/lib/pic/libsysbase.a" "$crt/libgcc.a" --end-group \
    "$crt/crtend.o" "$crt/crtn.o"

.tools/bin/nacptool --create "PowerPC ARM64 Probe" "Azkaban NX Lab" "0.2.0" "$out/ppc-probe.nacp"
.tools/bin/elf2nro "$out/ppc-probe.elf" "$out/ppc-probe.nro" --nacp="$out/ppc-probe.nacp"
"$python" tools/verify_switch.py "$out/ppc-probe.elf" "$out/ppc-probe.nro"
