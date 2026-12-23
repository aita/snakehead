// SPDX-License-Identifier: MIT
// The PlayStation as a Snakehead board without FreeRTOS (docs/design/consoles.md): what start.s
// calls, output to the system ROM's TTY and to the runner's mailbox (ps1.h), a clock from timer 2,
// the vertical blank, a digital pad, and the snakehead_board_* functions.
#include <stddef.h>

#include "ps1.h"
#include "snakehead_bare.h"

extern uint8_t __data_start[], __data_end[], __bss_start[], __bss_end[];
extern uint8_t __stack_floor[], __stack_top[];
extern const uint32_t snakehead_ps1_vector[4];

void __libc_init_array(void);
void snakehead_ps1_rom_putchar(int c);
void snakehead_ps1_flush_code(void);
void snakehead_ps1_set_status(uint32_t status);

volatile uint32_t snakehead_ps1_vblanks;
volatile uint32_t snakehead_ps1_overflows;
/* the ROM's exception vector: code, which a system call still runs (start.s) */
uint32_t snakehead_ps1_rom_vector[4];

/* -- output ------------------------------------------------------------------------ */
struct ps1_mailbox snakehead_ps1_mailbox = {.magic = PS1_MAILBOX_MAGIC, .room = sizeof snakehead_ps1_mailbox.ring};

static void mail(char c)
{
    struct ps1_mailbox *m = &snakehead_ps1_mailbox;
    while (m->attached != 0 && m->written - m->read >= m->room) {
    }
    m->ring[m->written % m->room] = (uint8_t)c;
    m->written++;
}

void snakehead_board_write(const char *text, size_t n)
{
    for (size_t i = 0; i < n; i++) {
        mail(text[i]);
        snakehead_ps1_rom_putchar(text[i]);
    }
}

size_t snakehead_board_read(char *buf, size_t n)
{
    (void)buf, (void)n;
    return 0; /* no input */
}

void snakehead_board_exit(int status)
{
    snakehead_ps1_mailbox.status = (uint32_t)status & 0xffu;
    snakehead_ps1_mailbox.ended = 1;
    for (;;) {
    }
}

/* What start.s calls for an exception that is neither an interrupt nor a system call. */
void snakehead_ps1_fault(uint32_t cause, uint32_t at, uint32_t address, uint32_t from)
{
    static const char digits[] = "0123456789abcdef";
    const uint32_t words[4] = {(cause >> 2) & 0x1fu, at, address, from};
    static const char *const names[4] = {"fatal: exception ", " at ", ", address ", ", called from "};
    for (int i = 0; i < 4; i++) {
        for (const char *p = names[i]; *p != '\0'; p++)
            mail(*p);
        for (int shift = 28; shift >= 0; shift -= 4)
            mail(digits[words[i] >> shift & 15u]);
    }
    mail('\n');
    snakehead_board_exit(1);
}

/* -- time ------------------------------------------------------------------------- */
/* Timer 2 counts an eighth of the CPU's clock in 16 bits; the interrupt handler counts its
   overflows (65 a second), which come as it reaches its last value: that one is not used. */
uint64_t snakehead_console_cycles(void)
{
    for (;;) {
        const uint32_t over = snakehead_ps1_overflows;
        const uint32_t count = PS1_TIMER2_COUNT;
        if (count != 0xffffu && over == snakehead_ps1_overflows)
            return ((uint64_t)over << 16 | count) * 8u;
    }
}

uint64_t snakehead_board_micros(void)
{
    /* 33.8688 cycles a microsecond */
    return snakehead_console_cycles() * 625u / 21168u;
}

/* -- the host API `console` (runtime/mcu/host/console.hpp) ------------------------- */
uint32_t snakehead_console_frame(void) { return snakehead_ps1_vblanks; }

void snakehead_console_wait_frame(void)
{
    const uint32_t now = snakehead_ps1_vblanks;
    while (snakehead_ps1_vblanks == now) {
    }
}

/* A byte to the pad in port 1 and the one it answers; -1 when none comes. */
static int pad_byte(uint8_t out, int last)
{
    int limit = 2000;
    PS1_PAD_DATA = out;
    while ((PS1_PAD_STATUS & 2u) == 0u)
        if (--limit == 0)
            return -1;
    const int in = PS1_PAD_DATA;
    /* the pad asks for the next byte by a pulse, seen as the port's interrupt flag */
    for (limit = 200; !last && (PS1_PAD_STATUS & 0x200u) == 0u; limit--)
        if (limit == 0)
            return -1;
    PS1_PAD_CONTROL = 0x1013u; /* acknowledged, still selected */
    return in;
}

/* A digital pad's buttons in the order it sends them, 1 for held: select, L3, R3, start, up, right,
   down, left, L2, R2, L1, R1, triangle, circle, cross, square from bit 0. 0 without a pad. */
uint32_t snakehead_console_buttons(void)
{
    uint32_t held = 0;
    PS1_PAD_CONTROL = 0x0040u; /* reset */
    PS1_PAD_MODE = 0x000Du;    /* 8 bits, no parity, the clock itself */
    PS1_PAD_RATE = 0x0088u;    /* 250 kHz */
    PS1_PAD_CONTROL = 0x1003u; /* send, select port 1, an interrupt flag at its pulse */
    for (volatile int i = 0; i < 40; i++) {
    }
    (void)PS1_PAD_DATA; /* what was left in the receiver, which is ready for the first byte then */
    if (pad_byte(0x01, 0) >= 0 && pad_byte(0x42, 0) >= 0 && pad_byte(0x00, 0) == 0x5A) {
        const int low = pad_byte(0x00, 0);
        const int high = pad_byte(0x00, 1);
        if (low >= 0 && high >= 0)
            held = ~((uint32_t)low | (uint32_t)high << 8) & 0xffffu;
    }
    PS1_PAD_CONTROL = 0;
    return held;
}

/* -- what the collector scans ------------------------------------------------------ */
void snakehead_board_ranges(void (*add)(const void *lo, const void *hi))
{
    uint32_t here;
    uint8_t *volatile sp = (uint8_t *)&here;
    add(__data_start, __data_end);
    add(__bss_start, __bss_end);
    add(__heap_start, snakehead_heap_top);
    add(sp, __stack_top);
}

/* -- the start -------------------------------------------------------------------- */
void snakehead_ps1_start(void)
{
    volatile uint32_t *vector = (volatile uint32_t *)0x80000080u;
    PS1_INTERRUPT_MASK = 0;
    PS1_INTERRUPT_FLAGS = 0;
    for (int i = 0; i < 4; i++) {
        snakehead_ps1_rom_vector[i] = vector[i];
        vector[i] = snakehead_ps1_vector[i];
    }
    snakehead_ps1_flush_code();
    /* an eighth of the clock, back to 0 after the target with an interrupt at each (at the target,
       not at the overflow: the one that every emulator raises) */
    PS1_TIMER2_TARGET = 0xffffu;
    PS1_TIMER2_MODE = 0x0258u;
    PS1_INTERRUPT_MASK = PS1_INTERRUPT_VBLANK | PS1_INTERRUPT_TIMER2;
    snakehead_ps1_set_status(0x00000401u);
    snakehead_ps1_mailbox.started = PS1_MAILBOX_STARTED;
    __libc_init_array();
    snakehead_bare_main(__stack_floor);
}
