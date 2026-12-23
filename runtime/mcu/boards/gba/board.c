// SPDX-License-Identifier: MIT
// The Game Boy Advance as a Snakehead board without FreeRTOS (docs/design/consoles.md): what
// start.s calls after the reset, output to mGBA's debug log, a clock from the timers, the
// vertical blank, and the snakehead_board_* functions.
#include <stddef.h>

#include "gba.h"
#include "snakehead_bare.h"

extern uint8_t __data_start[], __data_end[], __bss_start[], __bss_end[];
extern uint8_t __slow_data_start[], __slow_data_end[], __ewram_bss_start[], __ewram_bss_end[];
extern uint8_t __stack_floor[], __stack_top[];

void __libc_init_array(void);
void snakehead_gba_interrupt(void);

volatile uint32_t snakehead_gba_vblanks;
volatile uint32_t snakehead_gba_overflows;

/* -- output: mGBA's debug log ----------------------------------------------------- */
/* The log takes messages of up to 256 bytes, not a stream: one a line. A message at level
   "info" is a whole line or a line's end, one at level "debug" a piece of a line that goes on
   (gba_run.c puts them together again). A line without its end is held until more comes, or
   until the program ends. */
enum { LOG_INFO = 3, LOG_DEBUG = 4, LOG_ROOM = 255 };
static char line[LOG_ROOM];
static uint32_t line_used;

static void log_send(unsigned level)
{
    for (uint32_t i = 0; i < line_used; i++)
        GBA_LOG_TEXT[i] = line[i];
    GBA_LOG_TEXT[line_used] = '\0';
    GBA_LOG_SEND = (uint16_t)(0x100u | level);
    line_used = 0;
}

void snakehead_board_write(const char *text, size_t n)
{
    for (size_t i = 0; i < n; i++) {
        if (text[i] == '\n') {
            log_send(LOG_INFO);
            continue;
        }
        if (line_used == LOG_ROOM)
            log_send(LOG_DEBUG);
        line[line_used++] = text[i];
    }
}

size_t snakehead_board_read(char *buf, size_t n)
{
    (void)buf, (void)n;
    return 0; /* no input */
}

/* The exit status: a line of its own at level "warning" for the runner, then the CPU stops. */
void snakehead_board_exit(int status)
{
    static const char text[] = "exit ";
    if (line_used != 0)
        log_send(LOG_DEBUG);
    for (const char *p = text; *p != '\0'; p++)
        line[line_used++] = *p;
    unsigned v = (unsigned)status & 0xffu;
    if (v >= 100)
        line[line_used++] = (char)('0' + v / 100);
    if (v >= 10)
        line[line_used++] = (char)('0' + v / 10 % 10);
    line[line_used++] = (char)('0' + v % 10);
    log_send(2);
    for (;;)
        snakehead_console_wait_frame();
}

/* -- time ------------------------------------------------------------------------- */
/* Timers 0 and 1 as one 32-bit counter of the CPU's cycles; its overflows (one in 256 seconds)
   are counted by the interrupt handler. */
uint64_t snakehead_console_cycles(void)
{
    for (;;) {
        const uint32_t over = snakehead_gba_overflows;
        const uint32_t high = GBA_TIMER_COUNT(1);
        const uint32_t low = GBA_TIMER_COUNT(0);
        if (high == GBA_TIMER_COUNT(1) && over == snakehead_gba_overflows)
            return (uint64_t)over << 32 | high << 16 | low;
    }
}

uint64_t snakehead_board_micros(void)
{
    /* 2^24 cycles a second */
    const uint64_t c = snakehead_console_cycles();
    return (c >> 24) * 1000000u + (((c & 0xffffffu) * 1000000u) >> 24);
}

/* -- the host API `console` (runtime/mcu/host/console.hpp) ------------------------- */
uint32_t snakehead_console_frame(void) { return snakehead_gba_vblanks; }

/* A, B, select, start, right, left, up, down, R, L from bit 0, 1 for a button held. */
uint32_t snakehead_console_buttons(void) { return ~(uint32_t)GBA_BUTTONS & 0x3ffu; }

/* The system ROM's wait for an interrupt (call 5: the vertical blank's), with the CPU halted. */
void snakehead_console_wait_frame(void)
{
#if defined(__thumb__)
    __asm__ volatile("swi 5" ::: "r0", "r1", "r2", "r3", "ip", "lr", "memory", "cc");
#else
    __asm__ volatile("swi 5 << 16" ::: "r0", "r1", "r2", "r3", "ip", "lr", "memory", "cc");
#endif
}

/* -- what the collector scans ------------------------------------------------------ */
void snakehead_board_ranges(void (*add)(const void *lo, const void *hi))
{
    uint32_t here;
    uint8_t *volatile sp = (uint8_t *)&here;
    add(__data_start, __data_end);
    add(__bss_start, __bss_end);
    add(__slow_data_start, __slow_data_end);
    add(__ewram_bss_start, __ewram_bss_end);
    add(__heap_start, snakehead_heap_top);
    /* the stack from here up: the program's registers are above, spilled by the collector */
    add(sp, __stack_top);
}

/* -- the start -------------------------------------------------------------------- */
void snakehead_gba_start(void)
{
    /* the cartridge at 3 and 1 wait states with its prefetch buffer on: what a common
       cartridge allows, against 4 and 2 without it after a reset */
    GBA_WAIT_CONTROL = 0x4317u;
    GBA_LOG_ENABLE = 0xC0DEu;
    GBA_INTERRUPT_HANDLER = (uint32_t)snakehead_gba_interrupt;
    GBA_DISPLAY_STATUS = 0x0008u; /* an interrupt at each vertical blank */
    GBA_INTERRUPT_ENABLE = GBA_INTERRUPT_VBLANK | GBA_INTERRUPT_TIMER1;
    GBA_INTERRUPT_MASTER = 1;
    GBA_TIMER_CONTROL(0) = 0;
    GBA_TIMER_CONTROL(1) = 0;
    GBA_TIMER_COUNT(0) = 0;
    GBA_TIMER_COUNT(1) = 0;
    GBA_TIMER_CONTROL(1) = GBA_TIMER_ON | GBA_TIMER_CASCADE | GBA_TIMER_INTERRUPT;
    GBA_TIMER_CONTROL(0) = GBA_TIMER_ON;
    __libc_init_array();
    snakehead_bare_main(__stack_floor);
}
