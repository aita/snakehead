// SPDX-License-Identifier: MIT
// QEMU's mps2-an385 as a Snakehead board: the vector table and the reset, newlib's system
// calls over UART0 and semihosting (the exit status), the TLS block, and the
// snakehead_board_* functions (snakehead_freertos.h).
#include <errno.h>
#include <stdint.h>
#include <string.h>
#include <sys/stat.h>

#include "FreeRTOS.h"
#include "task.h"

#include "snakehead_freertos.h"

#ifndef SNAKEHEAD_TASK_STACK_WORDS
#define SNAKEHEAD_TASK_STACK_WORDS 4096
#endif

extern uint32_t __etext, __data_start__, __data_end__, __bss_start__, __bss_end__, __StackTop, __StackLimit;
extern uint8_t __tdata_start[], __tdata_end[], __tbss_start[], __tbss_end[], __tdata_load[];
extern uint8_t __heap_start[], __heap_end[];

int main(void);
void __libc_init_array(void);
void vPortSVCHandler(void);
void xPortPendSVHandler(void);
void xPortSysTickHandler(void);

/* -- UART0 (CMSDK) ------------------------------------------------------------- */
#define UART0_DATA (*(volatile uint32_t *)0x40004000u)
#define UART0_STATE (*(volatile uint32_t *)0x40004004u)
#define UART0_CTRL (*(volatile uint32_t *)0x40004008u)
#define UART0_BAUDDIV (*(volatile uint32_t *)0x40004010u)

static void uart_put(char c)
{
    while (UART0_STATE & 1u) {
    }
    UART0_DATA = (uint32_t)(unsigned char)c;
}

void snakehead_board_write(const char *text, size_t n)
{
    for (size_t i = 0; i < n; i++)
        uart_put(text[i]);
}

/* Input: polled, the task giving up the core while nothing has come (QEMU's UART has no
   FIFO: a byte waits in DATA until it is read). */
size_t snakehead_board_read(char *buf, size_t n)
{
    for (size_t i = 0; i < n; i++) {
        while ((UART0_STATE & 2u) == 0u) {
            if (xTaskGetSchedulerState() == taskSCHEDULER_RUNNING)
                vTaskDelay(1);
        }
        buf[i] = (char)UART0_DATA;
    }
    return n;
}

/* -- semihosting: the exit status ------------------------------------------------ */
void snakehead_board_exit(int status)
{
    /* SYS_EXIT_EXTENDED with ADP_Stopped_ApplicationExit: QEMU exits with the status */
    uint32_t block[2] = {0x20026u, (uint32_t)status};
    register uint32_t r0 __asm__("r0") = 0x20u;
    register uint32_t *r1 __asm__("r1") = block;
    __asm__ volatile("bkpt 0xab" : : "r"(r0), "r"(r1) : "memory");
    for (;;) {
    }
}

uint64_t snakehead_board_micros(void) { return (uint64_t)xTaskGetTickCount() * (1000000u / configTICK_RATE_HZ); }

void snakehead_board_ranges(void (*add)(const void *lo, const void *hi))
{
    extern uint8_t *heap_top; /* below */
    add(&__data_start__, &__bss_end__); /* data, TLS, bss (FreeRTOS's heap and the stacks) */
    add(__heap_start, heap_top);        /* the C heap as far as it is used */
    add(&__StackLimit, &__StackTop);    /* the main stack */
}

/* -- the TLS block: one, the program's (one task runs script code) -------------- */
static uint8_t tls_block[8 + 1024] __attribute__((aligned(8)));

void *__aeabi_read_tp(void) { return tls_block; }

static void tls_init(void)
{
    size_t data = (size_t)(__tdata_end - __tdata_start), bss = (size_t)(__tbss_end - __tbss_start);
    if (8 + data + bss > sizeof tls_block) {
        static const char text[] = "fatal: the TLS block is too small\n";
        snakehead_board_write(text, sizeof text - 1);
        snakehead_board_exit(1);
    }
    memcpy(tls_block + 8, __tdata_load, data);
    memset(tls_block + 8 + data, 0, bss);
}

/* -- newlib's system calls --------------------------------------------------------- */
uint8_t *heap_top = __heap_start;

void *_sbrk(ptrdiff_t incr)
{
    uint8_t *prev = heap_top;
    if (heap_top + incr > __heap_end) {
        errno = ENOMEM;
        return (void *)-1;
    }
    heap_top += incr;
    return prev;
}

int _write(int fd, const char *buf, int n)
{
    (void)fd;
    snakehead_board_write(buf, (size_t)n);
    return n;
}

int _read(int fd, char *buf, int n)
{
    (void)fd, (void)buf, (void)n;
    return 0;
}

int _close(int fd) { return (void)fd, -1; }
int _fstat(int fd, struct stat *st) { return (void)fd, st->st_mode = S_IFCHR, 0; }
int _isatty(int fd) { return (void)fd, 1; }
int _lseek(int fd, int off, int whence) { return (void)fd, (void)off, (void)whence, 0; }
int _getpid(void) { return 1; }
int _kill(int pid, int sig) { return (void)pid, (void)sig, errno = EINVAL, -1; }
void _exit(int status) { snakehead_board_exit(status); }

struct timeval;
int _gettimeofday(struct timeval *tv, void *tz)
{
    /* seconds and microseconds since the start */
    uint64_t us = snakehead_board_micros();
    if (tv != 0) {
        ((long long *)tv)[0] = (long long)(us / 1000000u);
        ((long *)tv)[2] = (long)(us % 1000000u);
    }
    (void)tz;
    return 0;
}

/* -- reset and the vector table -------------------------------------------------- */
void Reset_Handler(void)
{
    uint32_t *src = &__etext, *dst = &__data_start__;
    while (dst < &__data_end__)
        *dst++ = *src++;
    for (dst = &__bss_start__; dst < &__bss_end__;)
        *dst++ = 0;
    tls_init();
    UART0_BAUDDIV = 16;
    UART0_CTRL = 3; /* TX and RX on */
    __libc_init_array();
    main();
    snakehead_board_exit(0);
}

static void fault(void)
{
    static const char text[] = "fatal: a hard fault\n";
    snakehead_board_write(text, sizeof text - 1);
    snakehead_board_exit(1);
}

__attribute__((section(".isr_vector"), used)) void (*const vectors[16 + 32])(void) = {
    (void (*)(void))(&__StackTop),
    Reset_Handler,
    fault, /* NMI */
    fault, /* HardFault */
    fault, /* MemManage */
    fault, /* BusFault */
    fault, /* UsageFault */
    0, 0, 0, 0,
    vPortSVCHandler,
    0, 0,
    xPortPendSVHandler,
    xPortSysTickHandler,
};

int main(void)
{
    snakehead_freertos_main(SNAKEHEAD_TASK_STACK_WORDS);
    return 0;
}
