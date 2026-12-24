# SPDX-License-Identifier: MIT
# The Raspberry Pi Pico (RP2040) board: FreeRTOS (its RP2040 port), the runtime with the mini
# collector, and either the register VM's REPL (the default) or a program `snakehead cpp` wrote.
#
#   cmake -S runtime/mcu/boards/pico -B build/pico -DPICO_SDK_PATH=... -DFREERTOS_KERNEL_PATH=...
#   cmake --build build/pico            -> build/pico/snakehead_pico.elf (.uf2 with picotool)
#
# -DSNAKEHEAD_GEN=DIR builds the program whose C++ is in DIR instead of the VM. README.md.
cmake_minimum_required(VERSION 3.13)

set(PICO_BOARD pico CACHE STRING "")
include($ENV{PICO_SDK_PATH}/external/pico_sdk_import.cmake OPTIONAL RESULT_VARIABLE sdk_import)
if (NOT sdk_import)
    include(${PICO_SDK_PATH}/external/pico_sdk_import.cmake)
endif()
if (NOT FREERTOS_KERNEL_PATH)
    set(FREERTOS_KERNEL_PATH $ENV{FREERTOS_KERNEL_PATH})
endif()
include(${FREERTOS_KERNEL_PATH}/portable/ThirdParty/GCC/RP2040/FreeRTOS_Kernel_import.cmake)

project(snakehead_pico C CXX ASM)
set(CMAKE_CXX_STANDARD 20)
pico_sdk_init()

get_filename_component(MCU ${CMAKE_CURRENT_LIST_DIR}/../.. ABSOLUTE)
get_filename_component(RUNTIME ${MCU}/.. ABSOLUTE)
set(SNAKEHEAD_GEN "" CACHE PATH "the C++ of a program (snakehead cpp); empty: the register VM")
set(SNAKEHEAD_ARENA "" CACHE STRING "the collector's arena in bytes (empty: the default)")
set(SNAKEHEAD_VM_PROFILE "mcu" CACHE STRING "the VM's options by profile (runtime/vm/profiles.py): mcu or mcu-fast")
set(SNAKEHEAD_VM_OPTIONS "" CACHE STRING "more VM options, as runtime/vm/profiles.py takes them (--caches on ...)")

file(GLOB runtime_sources CONFIGURE_DEPENDS ${RUNTIME}/src/*.cpp)
set(sources ${runtime_sources} ${RUNTIME}/src/gc/mini.cpp ${MCU}/freertos/snakehead_freertos.cpp board.c)
if (SNAKEHEAD_GEN)
    file(GLOB gen_sources ${SNAKEHEAD_GEN}/*.cpp)
    foreach (src ${gen_sources})
        if (src MATCHES "_main\\.cpp$")
            set_source_files_properties(${src} PROPERTIES COMPILE_DEFINITIONS main=snakehead_program_main)
        endif()
    endforeach()
    list(APPEND sources ${gen_sources})
else()
    list(APPEND sources ${RUNTIME}/vm/vm.cpp ${RUNTIME}/vm/linked.cpp ${MCU}/vm_main.cpp)
endif()

add_executable(snakehead_pico ${sources})
target_include_directories(snakehead_pico PRIVATE ${CMAKE_CURRENT_LIST_DIR} ${RUNTIME}/include ${MCU}/freertos ${RUNTIME}/vm
                           ${SNAKEHEAD_GEN})
target_compile_definitions(snakehead_pico PRIVATE SNAKEHEAD_NO_MODULES SNAKEHEAD_GC_MINI SNAKEHEAD_MCU
                           PICO_STDIO_ENABLE_CRLF_SUPPORT=0)
if (NOT SNAKEHEAD_GEN)
    find_package(Python3 REQUIRED COMPONENTS Interpreter)
    separate_arguments(vm_options UNIX_COMMAND "${SNAKEHEAD_VM_OPTIONS}")
    execute_process(COMMAND ${Python3_EXECUTABLE} ${RUNTIME}/vm/profiles.py --profile ${SNAKEHEAD_VM_PROFILE} ${vm_options}
                    OUTPUT_VARIABLE vm_defines OUTPUT_STRIP_TRAILING_WHITESPACE COMMAND_ERROR_IS_FATAL ANY)
    string(REPLACE "\n" ";" vm_defines "${vm_defines}")
    target_compile_definitions(snakehead_pico PRIVATE ${vm_defines} SNAKEHEAD_VM_LINKED_STACK_LEFT)
endif()
if (SNAKEHEAD_ARENA)
    target_compile_definitions(snakehead_pico PRIVATE SNAKEHEAD_GC_MINI_ARENA=${SNAKEHEAD_ARENA})
endif()
target_compile_options(snakehead_pico PRIVATE -ffp-contract=off -Os
                       $<$<COMPILE_LANGUAGE:CXX>:-fno-exceptions -fno-rtti -Wno-psabi>)
# One task runs script code (docs/design/microcontroller.md): the thread_locals are global.
pico_set_thread_local_implementation(snakehead_pico global)
# The M0+ has no atomic read-modify-write: pico_atomic gives the __atomic_* functions.
target_link_libraries(snakehead_pico pico_stdlib pico_atomic FreeRTOS-Kernel FreeRTOS-Kernel-Heap4)
pico_enable_stdio_uart(snakehead_pico 1)
pico_enable_stdio_usb(snakehead_pico 0)
if (PICO_SNAKEHEAD_UF2)
    pico_add_extra_outputs(snakehead_pico)
endif()
