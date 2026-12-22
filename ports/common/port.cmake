# Build of one port, shared by the games. A port's CMakeLists.txt sets, after project():
#   PORT_TARGET   the executable's name (the NRO and the Switch folder use it too)
#   PORT_CONFIG   the translation configuration in the source tree (tools/<id>.cfg)
#   PORT_SOURCES  the port's own sources (main.cpp)
# and includes this file. ports/gaze69 predates it and has its own copy of these rules.

# The pinned gekko-recomp checkout with tools/patches/gekko-gaze69-host-experiment.patch applied.
set(GEKKO_DIR "${CMAKE_CURRENT_LIST_DIR}/../../.tools/gekko-experiment" CACHE PATH "gekko-recomp checkout")
# The Switch layer (POSIX pieces, allocator, thread placement), still kept in the first port.
set(PORT_SWITCH_DIR "${CMAKE_CURRENT_LIST_DIR}/../gaze69/switch")

set(GC_FRONTEND ON CACHE BOOL "" FORCE)
set(GC_BACKEND ON CACHE BOOL "" FORCE)
set(GC_TESTS OFF CACHE BOOL "" FORCE)
set(STARLET_GLES ON CACHE BOOL "" FORCE)
# The settings overlay (sbc-port-overlay) talks over Unix sockets, which Horizon lacks.
if(CMAKE_SYSTEM_NAME STREQUAL "Generic")
    set(SPO_DIR "${CMAKE_CURRENT_BINARY_DIR}/no-overlay" CACHE PATH "" FORCE)
endif()
set(STARLET_SDL2_INCLUDE_DIR "${SDL2_INCLUDE_DIR}" CACHE PATH "")
set(STARLET_SDL2_LIBRARY "${SDL2_LIBRARY}" CACHE FILEPATH "")
add_subdirectory("${GEKKO_DIR}" gekko EXCLUDE_FROM_ALL)
target_include_directories(gcrt_frontend PRIVATE "${STARLET_GLES_INCLUDE_DIR}")

add_executable(${PORT_TARGET} ${PORT_SOURCES} "${CMAKE_CURRENT_LIST_DIR}/port.cpp")
target_include_directories(${PORT_TARGET} PRIVATE "${CMAKE_CURRENT_LIST_DIR}")
target_compile_definitions(${PORT_TARGET} PRIVATE PORT_CONFIG="${PORT_CONFIG}")
target_link_libraries(${PORT_TARGET} PRIVATE gcrt_frontend)
# The local GLES (ANGLE) and SDL2 libraries are found next to their import paths at run time.
get_filename_component(gles_dir "${STARLET_GLES_LIBRARY}" DIRECTORY)
get_filename_component(sdl2_dir "${SDL2_LIBRARY}" DIRECTORY)
set_target_properties(${PORT_TARGET} PROPERTIES BUILD_RPATH "${gles_dir};${sdl2_dir}")

# The first-launch translation as a command (translate.cpp), for the Mac: built on request,
# "--target gcnx-translate".
if(NOT CMAKE_SYSTEM_NAME STREQUAL "Generic")
    add_executable(gcnx-translate EXCLUDE_FROM_ALL "${CMAKE_CURRENT_LIST_DIR}/translate.cpp"
        "${GEKKO_DIR}/recompiler/module_entries.cpp")
    target_link_libraries(gcnx-translate PRIVATE gcbe_translator starlet_disc)
endif()

if(CMAKE_SYSTEM_NAME STREQUAL "Generic")
    # Nintendo Switch: a static PIE linked by LLD with libnx's linker script (TLS program header
    # added, see tools/build_switch_port.sh), then turned into an NRO by elf2nro.
    set(NX_LLD "" CACHE STRING "Command that runs ld.lld, as a CMake list")
    set(NX_LINKER_SCRIPT "" CACHE FILEPATH "libnx linker script with a PT_TLS header for LLD")
    if(NOT NX_LLD OR NOT NX_LINKER_SCRIPT)
        message(FATAL_ERROR "The Switch build needs NX_LLD and NX_LINKER_SCRIPT (tools/build_switch_port.sh sets them)")
    endif()
    target_sources(${PORT_TARGET} PRIVATE "${PORT_SWITCH_DIR}/nx_posix.cpp" "${PORT_SWITCH_DIR}/nx_alloc.cpp")
    # Some gekko targets link libdl; its few entry points are in nx_posix.cpp, so an empty archive serves.
    file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/nx-empty.c" "")
    add_library(dl STATIC "${CMAKE_CURRENT_BINARY_DIR}/nx-empty.c")
    target_link_libraries(${PORT_TARGET} PRIVATE dl)
    set(nx_lib "${NX_ROOT}/portlibs/switch/lib")
    set(nx_crt "${NX_ROOT}/devkitA64/lib/gcc/aarch64-none-elf/15.2.0/pic")
    set(nx_sys "${NX_SYSROOT}/lib/pic")
    list(JOIN NX_LLD " " nx_lld)
    set(CMAKE_CXX_LINK_EXECUTABLE
        "${nx_lld} --pie --no-dynamic-linker --gc-sections -z text -z now -z max-page-size=4096 --build-id=sha1 --wrap=threadCreate --wrap=rename --wrap=clock_gettime --wrap=pthread_getcpuclockid --wrap=malloc --wrap=free --wrap=calloc --wrap=realloc --wrap=memalign --wrap=aligned_alloc --wrap=_malloc_r --wrap=_free_r --wrap=_calloc_r --wrap=_realloc_r --wrap=_memalign_r \
-T ${NX_LINKER_SCRIPT} -o <TARGET> ${nx_crt}/crti.o ${nx_crt}/crtbegin.o <OBJECTS> -L${CMAKE_CURRENT_BINARY_DIR} --start-group <LINK_LIBRARIES> \
${nx_lib}/libSDL2.a ${nx_lib}/libEGL.a ${nx_lib}/libGLESv2.a ${nx_lib}/libglapi.a ${nx_lib}/libdrm_nouveau.a ${nx_lib}/libz.a \
${NX_ROOT}/libnx/lib/libnx.a ${nx_sys}/libstdc++.a ${nx_sys}/libc.a ${nx_sys}/libm.a ${nx_sys}/libsysbase.a ${nx_crt}/libgcc.a \
--end-group ${nx_crt}/crtend.o ${nx_crt}/crtn.o")
endif()
