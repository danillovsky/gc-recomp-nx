cmake_minimum_required(VERSION 3.21)
project(chamber_nx LANGUAGES C CXX ASM)

# Harry Potter and the Chamber of Secrets (GHSE69, revision 0).
set(PORT_TARGET chamber-nx)
set(PORT_CONFIG "${CMAKE_CURRENT_LIST_DIR}/../../tools/ghse69.cfg")
set(PORT_SOURCES main.cpp)
include("${CMAKE_CURRENT_LIST_DIR}/../common/port.cmake")
