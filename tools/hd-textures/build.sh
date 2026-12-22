#!/bin/sh
# Builds hdpack, the tool that turns texture dumps into a port's textures.hdpack (macOS 26 or
# later: it enlarges with the system's super-resolution scaler). Output: build/hd-textures/hdpack.
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
out="$root/build/hd-textures"
mkdir -p "$out"
xcrun clang++ -std=c++20 -O2 -fobjc-arc -mmacosx-version-min=26.0 -Wall -Wno-deprecated-anon-enum-enum-conversion \
    "$root/tools/hd-textures/hdpack.mm" \
    -framework Foundation -framework VideoToolbox -framework CoreVideo -framework CoreMedia -framework ImageIO -framework CoreGraphics \
    -o "$out/hdpack"
echo "$out/hdpack"
