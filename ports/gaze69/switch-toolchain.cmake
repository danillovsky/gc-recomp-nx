# Cross-compiles for Nintendo Switch (Horizon, libnx) from macOS with Apple's clang and the
# devkitA64/libnx/portlibs sysroot that tools/setup.sh switch unpacks under .tools/switch-sdk.
# Linking uses LLD (from the pinned Zig package) with libnx's linker script; see
# tools/build_switch_gaze69.sh, which also turns the ELF into an NRO.
set(CMAKE_SYSTEM_NAME Generic)
set(CMAKE_SYSTEM_PROCESSOR aarch64)
set(NX_ROOT "${CMAKE_CURRENT_LIST_DIR}/../../.tools/switch-sdk/opt/devkitpro" CACHE PATH "devkitPro sysroot")
get_filename_component(NX_ROOT "${NX_ROOT}" ABSOLUTE)
set(NX_SYSROOT "${NX_ROOT}/devkitA64/aarch64-none-elf")
set(NX_CXX_INCLUDE "${NX_SYSROOT}/include/c++/15.2.0")

set(CMAKE_C_COMPILER clang)
set(CMAKE_CXX_COMPILER clang++)
set(CMAKE_ASM_COMPILER clang)
set(CMAKE_C_COMPILER_TARGET aarch64-none-elf)
set(CMAKE_CXX_COMPILER_TARGET aarch64-none-elf)
set(CMAKE_ASM_COMPILER_TARGET aarch64-none-elf)
set(CMAKE_TRY_COMPILE_TARGET_TYPE STATIC_LIBRARY)

set(nx_common "-mcpu=cortex-a57 -fPIE -ftls-model=local-exec -ffunction-sections -fdata-sections -D__SWITCH__ -D_GNU_SOURCE")
set(nx_compat "-include ${CMAKE_CURRENT_LIST_DIR}/switch/nx_compat.h")
set(nx_c_includes "-isystem ${CMAKE_CURRENT_LIST_DIR}/switch/include -isystem ${NX_ROOT}/libnx/include -isystem ${NX_ROOT}/portlibs/switch/include -isystem ${NX_SYSROOT}/include")
set(CMAKE_C_FLAGS_INIT "${nx_common} ${nx_compat} ${nx_c_includes}")
set(CMAKE_ASM_FLAGS_INIT "${nx_common} ${nx_c_includes}")
# libstdc++'s headers come first: they reach the C headers with #include_next.
set(CMAKE_CXX_FLAGS_INIT "${nx_common} ${nx_compat} -nostdinc++ -isystem ${NX_CXX_INCLUDE} -isystem ${NX_CXX_INCLUDE}/aarch64-none-elf/pic ${nx_c_includes}")

set(CMAKE_FIND_ROOT_PATH "${NX_ROOT}/portlibs/switch" "${NX_ROOT}/libnx" "${NX_SYSROOT}")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
