// SPDX-License-Identifier: MIT
/*
 * A Snakehead program on FreeRTOS (docs/design/microcontroller.md): the runtime's
 * mutexes and the mini collector's hooks over FreeRTOS, and the task the program
 * runs in. A board (runtime/mcu/boards/...) gives what is its own through the
 * snakehead_board_* functions below and calls snakehead_freertos_main() from main().
 */
#ifndef SNAKEHEAD_FREERTOS_H
#define SNAKEHEAD_FREERTOS_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Starts the scheduler with the program in a task of `stack_words` words; never
   returns. At the program's end its exit status goes to snakehead_board_exit. */
void snakehead_freertos_main(uint32_t stack_words);

/* The bytes left on the program task's stack where this is called (SIZE_MAX on another
   task's): the VM raises RecursionError, as CPython does at its C recursion limit, before a
   call that enters its loop again from C++ would overflow it (runtime/vm/vm.cpp). */
size_t snakehead_stack_left(void);

/* time.sleep(): the program's task waits this long (to the tick; under a tick, the board's
   clock is polled) */
void snakehead_os_sleep_micros(uint64_t micros);

/* -- the board's --------------------------------------------------------------- */

/* The RAM the collector scans conservatively, each range given to add(lo, hi): the
   data and bss (FreeRTOS's heap with the tasks' stacks among them), the C heap as far
   as it is used, and the main stack. The collector leaves its own arena out. */
void snakehead_board_ranges(void (*add)(const void *lo, const void *hi));
/* A microsecond clock (pauses are measured with it). */
uint64_t snakehead_board_micros(void);
/* Raw output, for the collector's and FreeRTOS's fatal errors (stderr's device). */
void snakehead_board_write(const char *text, size_t n);
/* Raw input, for the VM's REPL (runtime/mcu/vm_main.cpp): n bytes into buf, waiting for
   them; 0 at the end of the input. Only the VM's build calls it. */
size_t snakehead_board_read(char *buf, size_t n);
/* The program ended with this status (QEMU: semihosting's exit; a board: a reset or
   a loop). */
void snakehead_board_exit(int status);

#ifdef __cplusplus
}
#endif
#endif
