cmake_minimum_required(VERSION 3.21)
project(gc_nx LANGUAGES C CXX ASM)

# Any disc: no game ID, folder or translation configuration of its own.
set(PORT_TARGET gc-nx)
set(PORT_SOURCES main.cpp "${CMAKE_CURRENT_LIST_DIR}/../common/wide_auto.cpp")
include("${CMAKE_CURRENT_LIST_DIR}/../common/port.cmake")
