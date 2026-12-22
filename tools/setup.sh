#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

mode="${1:-host}"
if [[ "$mode" != host && "$mode" != switch ]]; then
    echo "Usage: bash tools/setup.sh [host|switch]" >&2
    exit 2
fi

checkout() {
    local directory="$1" repository="$2" revision="$3"
    if [[ ! -d "$directory/.git" ]]; then
        git init -q "$directory"
        git -C "$directory" remote add origin "$repository"
    fi
    if [[ "$(git -C "$directory" rev-parse --verify HEAD 2>/dev/null)" != "$revision" ]]; then
        git -C "$directory" fetch --depth 1 origin "$revision"
        git -C "$directory" checkout --detach "$revision"
    fi
}

if [[ ! -x .tools/python/bin/python ]]; then
    python3 -m venv .tools/python
fi
python=.tools/python/bin/python
cmake=.tools/python/bin/cmake
"$python" -m pip --disable-pip-version-check install cmake==4.2.3

checkout .tools/DolRecomp https://github.com/ExpansionPak/DolRecomp.git \
    02e27aca1c408cfcb2a4079a3a5b5ab3ae39d340
git -C .tools/DolRecomp submodule update --init --depth 1 extern/tomlc17
"$cmake" -S .tools/DolRecomp -B .tools/dolrecomp-build \
    -DCMAKE_BUILD_TYPE=Release -DDOLRECOMP_ENABLE_LLVM=OFF
"$cmake" --build .tools/dolrecomp-build --parallel 6

if [[ "$mode" == switch ]]; then
    "$python" -m pip --disable-pip-version-check install ziglang==0.15.2
    checkout .tools/switch-tools https://github.com/switchbrew/switch-tools.git \
        22756068dd0ed6ff9734c59cb4f99ebd3f62555b
    "$python" tools/switch_sdk.py
    mkdir -p .tools/bin
    xcrun clang -I.tools .tools/switch-tools/src/{elf2nro,romfs,filepath}.c \
        -o .tools/bin/elf2nro
    xcrun clang .tools/switch-tools/src/nacptool.c -o .tools/bin/nacptool
fi
