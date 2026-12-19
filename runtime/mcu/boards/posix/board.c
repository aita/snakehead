// SPDX-License-Identifier: MIT
/*
 * The POSIX simulator board (runtime/mcu/boards/posix): FreeRTOS's Posix port runs the
 * program's task as a Linux thread. The collector is the microcontroller's, and it
 * scans the host's ranges itself (data and bss, the C heap as far as it is used, the
 * task's thread stack), so snakehead_board_ranges adds nothing.
 */
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>

#include "FreeRTOS.h"
#include "task.h"
#include "snakehead_freertos.h"

#ifndef SNAKEHEAD_TASK_STACK_WORDS
#define SNAKEHEAD_TASK_STACK_WORDS 16384
#endif

void snakehead_board_ranges(void (*add)(const void *lo, const void *hi)) { (void)add; }

uint64_t snakehead_board_micros(void)
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (uint64_t)t.tv_sec * 1000000u + (uint64_t)t.tv_nsec / 1000u;
}

void snakehead_board_write(const char *text, size_t n) { (void)!write(2, text, n); }

size_t snakehead_board_read(char *buf, size_t n)
{
    size_t got = 0;
    while (got < n) {
        ssize_t r = read(0, buf + got, n - got);
        if (r < 0 && errno == EINTR)
            continue; /* the port's tick is a signal */
        if (r <= 0)
            break;
        got += (size_t)r;
    }
    return got;
}

void snakehead_board_exit(int status)
{
    fflush(stdout);
    fflush(stderr);
    _exit(status);
}

void snakehead_board_assert(const char *file, int line)
{
    fprintf(stderr, "FreeRTOS assertion failed: %s:%d\n", file, line);
    snakehead_board_exit(70);
}

int main(void)
{
    snakehead_freertos_main(SNAKEHEAD_TASK_STACK_WORDS);
    return 0;
}
