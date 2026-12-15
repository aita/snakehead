// SPDX-License-Identifier: MIT
// The Raspberry Pi Pico (RP2040) as a Snakehead board: the snakehead_board_* functions
// (snakehead_freertos.h) over the Pico SDK, stdio on UART0 (GP0 TX, GP1 RX, 115200 baud).
#include <stdint.h>
#include <stdio.h>

#include "FreeRTOS.h"
#include "task.h"
#include "pico/stdlib.h"

#include "snakehead_freertos.h"

#ifndef SNAKEHEAD_TASK_STACK_WORDS
#define SNAKEHEAD_TASK_STACK_WORDS 3072
#endif

extern uint8_t __data_start__[], __bss_end__[], __end__[], __StackLimit[], __StackTop[];
void *_sbrk(int incr);

void snakehead_board_ranges(void (*add)(const void *lo, const void *hi))
{
    add(__data_start__, __bss_end__); /* data and bss: FreeRTOS's heap with the tasks' stacks */
    add(__end__, _sbrk(0));           /* the C heap as far as it is used */
    add(__StackLimit, __StackTop);    /* the main stack (the interrupts' once the scheduler runs) */
}

uint64_t snakehead_board_micros(void) { return time_us_64(); }

void snakehead_board_write(const char *text, size_t n)
{
    for (size_t i = 0; i < n; i++)
        putchar_raw(text[i]);
}

size_t snakehead_board_read(char *buf, size_t n)
{
    for (size_t i = 0; i < n; i++) {
        int c;
        while ((c = getchar_timeout_us(0)) == PICO_ERROR_TIMEOUT)
            vTaskDelay(1);
        buf[i] = (char)c;
    }
    return n;
}

void snakehead_board_exit(int status)
{
    printf("\n[exit %d]\n", status);
    stdio_flush();
    for (;;)
        vTaskDelay(1000);
}

int main(void)
{
    stdio_init_all();
    snakehead_freertos_main(SNAKEHEAD_TASK_STACK_WORDS);
    return 0;
}
