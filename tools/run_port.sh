#!/bin/sh
# Runs the local macOS build of a port (docs/LABORATORIO.md: "Execução local no Mac").
# Usage: PORT_DISC=IMAGE tools/run_port.sh ID [frontend options...]
#   e.g. PORT_DISC=jogo.iso tools/run_port.sh ghse69 --windowed --seconds 60 --capture DIR
# PORT_DISC names the disc image (required); build/run-ID/ holds saves and the translation cache.
# PORT_BIN runs another build of the frontend; PORT_SAVES names another saves folder.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
id=${1:?usage: PORT_DISC=IMAGE tools/run_port.sh ID [frontend options...]}
shift
. "$root/ports/$id/port.env"
angle="$root/.tools/angle"
disc=${PORT_DISC:?set PORT_DISC to the disc image (.rvz, .iso or .gcm)}
run="$root/build/run-$id"
mkdir -p "$run"
# OpenGL ES 3.1 on macOS: ANGLE's Vulkan backend (SwiftShader unless PORT_VK_ICD names another driver).
export SDL_VIDEO_EGL_DRIVER="$angle/libEGL.dylib"
export SDL_VIDEO_GL_DRIVER="$angle/libGLESv2.dylib"
export ANGLE_DEFAULT_PLATFORM=vulkan
export VK_ICD_FILENAMES="${PORT_VK_ICD:-$angle/vk_swiftshader_icd.json}"
exec "${PORT_BIN:-$root/build/$PORT_TARGET/$PORT_TARGET}" "$disc" "${PORT_SAVES:-$run/saves}" "$run/cache" "$@"
