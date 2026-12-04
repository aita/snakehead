# snakehead::gc, the collector, as a static library on the C++20 standard library alone
# (docs/design/snakehead-layout.md, section 4). Its contract is in README.md.
#
#   add_subdirectory(snakehead/gc)            # or find_package(snakehead_gc 0.1) once installed
#   target_link_libraries(app PRIVATE snakehead::gc)
#   #include "snakehead/gc/gc.hpp"
#
# The headers are under include/ (include/snakehead/gc/), so a copy installed with
# `cmake --install` is included the same way. The install rules are there when this directory
# is the top-level project (SNAKEHEAD_GC_INSTALL), not when another project adds it. The package
# version is the library's: a 0.x minor version is compatible with itself alone.
# Snakehead's driver does not use this file: it compiles src/gc.cpp itself, with the program's
# flags, beside the runtime.
#
# Release by default: SNAKEHEAD_GC_DEBUG (the collector's debug checks, which Snakehead's debug
# builds define) changes nothing the headers declare, so the library links with code built
# either way.
cmake_minimum_required(VERSION 3.26)
project(snakehead_gc VERSION 0.1.0 LANGUAGES CXX)
option(SNAKEHEAD_GC_INSTALL "Install the library, its headers and its CMake package" ${PROJECT_IS_TOP_LEVEL})

if(NOT DEFINED CMAKE_CXX_STANDARD)
    set(CMAKE_CXX_STANDARD 20)
    set(CMAKE_CXX_STANDARD_REQUIRED ON)
endif()

add_library(snakehead_gc STATIC src/gc.cpp)
add_library(snakehead::gc ALIAS snakehead_gc)
target_compile_features(snakehead_gc PUBLIC cxx_std_20)
target_include_directories(snakehead_gc PUBLIC
    $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/include>
    $<INSTALL_INTERFACE:include>)
set_target_properties(snakehead_gc PROPERTIES EXPORT_NAME gc POSITION_INDEPENDENT_CODE ON)
# no exceptions, no RTTI: the collector uses neither, and reports failures as a Status
if(MSVC)
    # /utf-8: the sources are UTF-8 (without it MSVC reads them in the system code page)
    target_compile_options(snakehead_gc PRIVATE /utf-8 /GR-)
else()
    target_compile_options(snakehead_gc PRIVATE -fno-exceptions -fno-rtti -fvisibility=hidden)
endif()
# the heaps take their pages from one reserved range under a std::mutex (src/gc.cpp)
find_package(Threads REQUIRED)
target_link_libraries(snakehead_gc PUBLIC Threads::Threads)

if(NOT SNAKEHEAD_GC_INSTALL)
    return()
endif()
include(GNUInstallDirs)
include(CMakePackageConfigHelpers)
install(TARGETS snakehead_gc EXPORT snakehead_gc_targets
        ARCHIVE DESTINATION ${CMAKE_INSTALL_LIBDIR})
install(DIRECTORY include/snakehead DESTINATION ${CMAKE_INSTALL_INCLUDEDIR})
install(EXPORT snakehead_gc_targets NAMESPACE snakehead:: FILE snakehead_gc-targets.cmake
        DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/snakehead_gc)
file(WRITE ${CMAKE_CURRENT_BINARY_DIR}/snakehead_gc-config.cmake
     "include(CMakeFindDependencyMacro)\nfind_dependency(Threads)\n"
     "include(\${CMAKE_CURRENT_LIST_DIR}/snakehead_gc-targets.cmake)\n")
write_basic_package_version_file(${CMAKE_CURRENT_BINARY_DIR}/snakehead_gc-config-version.cmake
                                 COMPATIBILITY SameMinorVersion)
install(FILES ${CMAKE_CURRENT_BINARY_DIR}/snakehead_gc-config.cmake
              ${CMAKE_CURRENT_BINARY_DIR}/snakehead_gc-config-version.cmake
        DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/snakehead_gc)
