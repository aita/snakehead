# snakehead::class, the identity and ancestry of classes (snakehead::Class), as a header-only
# library on the C++20 standard library alone (docs/design/snakehead-layout.md, section 4a).
# Its contract is in README.md.
#
#   add_subdirectory(snakehead/class)         # or find_package(snakehead_class) once installed
#   target_link_libraries(app PRIVATE snakehead::class)
#   #include "snakehead/class/class.hpp"
#
# The header is under include/ (include/snakehead/class/), so a copy installed with
# `cmake --install` is included the same way. Snakehead's driver does not use this file: it puts
# include/ on the include path of every build, beside the collector's.
cmake_minimum_required(VERSION 3.26)
project(snakehead_class LANGUAGES CXX)

add_library(snakehead_class INTERFACE)
add_library(snakehead::class ALIAS snakehead_class)
target_compile_features(snakehead_class INTERFACE cxx_std_20)
target_include_directories(snakehead_class INTERFACE
    $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/include>
    $<INSTALL_INTERFACE:include>)
set_target_properties(snakehead_class PROPERTIES EXPORT_NAME class)

include(GNUInstallDirs)
install(TARGETS snakehead_class EXPORT snakehead_class_targets)
install(DIRECTORY include/snakehead DESTINATION ${CMAKE_INSTALL_INCLUDEDIR})
install(EXPORT snakehead_class_targets NAMESPACE snakehead:: FILE snakehead_class-targets.cmake
        DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/snakehead_class)
file(WRITE ${CMAKE_CURRENT_BINARY_DIR}/snakehead_class-config.cmake
     "include(\${CMAKE_CURRENT_LIST_DIR}/snakehead_class-targets.cmake)\n")
install(FILES ${CMAKE_CURRENT_BINARY_DIR}/snakehead_class-config.cmake
        DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/snakehead_class)
