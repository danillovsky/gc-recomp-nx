#!/bin/sh
# Runs the local macOS build of GAZE69 (docs/LABORATORIO.md: "Execução local no Mac").
# Usage: tools/run_gaze69.sh [frontend options...]   e.g. --windowed --seconds 60 --capture DIR
# GAZE69_DISC names the disc image (required); build/run/ holds saves and the translation cache.
# GAZE69_BIN runs another build of the frontend (an instrumented one, for instance).
# GAZE69_SAVES names another saves folder (one copied from the Switch, for instance).
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
angle="$root/.tools/angle"
disc=${GAZE69_DISC:?set GAZE69_DISC to the disc image (.rvz, .iso or .gcm)}
mkdir -p "$root/build/run"
# OpenGL ES 3.1 on macOS: ANGLE's Vulkan backend (SwiftShader unless GAZE69_VK_ICD names another driver).
export SDL_VIDEO_EGL_DRIVER="$angle/libEGL.dylib"
export SDL_VIDEO_GL_DRIVER="$angle/libGLESv2.dylib"
export ANGLE_DEFAULT_PLATFORM=vulkan
export VK_ICD_FILENAMES="${GAZE69_VK_ICD:-$angle/vk_swiftshader_icd.json}"
exec "${GAZE69_BIN:-$root/build/azkaban-nx/azkaban-nx}" "$disc" "${GAZE69_SAVES:-$root/build/run/saves}" "$root/build/run/cache" "$@"
