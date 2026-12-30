// SPDX-License-Identifier: MIT
/*
 * A Snakehead program on a machine without an operating system: a board calls
 * snakehead_bare_main() from its reset code, and gives the snakehead_board_* functions of
 * snakehead_freertos.h (a header of declarations, which includes nothing of FreeRTOS).
 */
#ifndef SNAKEHEAD_BARE_H
#define SNAKEHEAD_BARE_H

#include "snakehead_freertos.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Runs the program on the caller's stack, whose lowest usable address is `stack_floor`; its
   exit status goes to snakehead_board_exit. */
void snakehead_bare_main(void *stack_floor);

/* For bare/syscalls.c: the C heap's bounds, from the board's linker script. */
extern uint8_t __heap_start[], __heap_end[];
/* The C heap's end as far as it is used, and the most it was (bare/syscalls.c). */
extern uint8_t *snakehead_heap_top, *snakehead_heap_end;

#ifdef __cplusplus
}
#endif
#endif
