cmake_minimum_required(VERSION 3.20)
project(ppc_arm64_probe LANGUAGES C)

set(CMAKE_C_STANDARD 11)
set(CMAKE_C_STANDARD_REQUIRED ON)
find_package(Python3 REQUIRED COMPONENTS Interpreter)

set(DOLRECOMP_SOURCE_DIR "${CMAKE_SOURCE_DIR}/.tools/DolRecomp"
    CACHE PATH "DolRecomp source tree")
set(DOLRECOMP_EXECUTABLE "${CMAKE_SOURCE_DIR}/.tools/dolrecomp-build/dolrecomp"
    CACHE FILEPATH "DolRecomp executable for the build host")

set(dol "${CMAKE_CURRENT_BINARY_DIR}/probe.dol")
set(generated_dir "${CMAKE_CURRENT_BINARY_DIR}/recompiled/generated")
set(generated_source "${generated_dir}/chunks/chunk_0000_text0_80003100.c")
add_custom_command(
    OUTPUT "${generated_source}" "${generated_dir}/generated.h"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/tools/make_fixture.py" "${dol}"
    COMMAND "${DOLRECOMP_EXECUTABLE}" --gamecube "${dol}" "${CMAKE_CURRENT_BINARY_DIR}/recompiled"
    DEPENDS tools/make_fixture.py "${DOLRECOMP_EXECUTABLE}"
    BYPRODUCTS "${dol}" "${generated_dir}/generated.c"
    VERBATIM
)
add_custom_target(translate_probe DEPENDS "${generated_source}" "${generated_dir}/generated.h")

add_executable(ppc-probe
    src/main.c
    src/probe.c
    "${generated_source}"
    "${DOLRECOMP_SOURCE_DIR}/src/cpu/cpu.c"
)
target_include_directories(ppc-probe PRIVATE "${generated_dir}" "${DOLRECOMP_SOURCE_DIR}/src")
if(UNIX AND NOT APPLE)
    target_link_libraries(ppc-probe PRIVATE m)
endif()

enable_testing()
add_test(NAME original_powerpc_fixture COMMAND ppc-probe)
