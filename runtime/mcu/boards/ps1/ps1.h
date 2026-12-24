// SPDX-License-Identifier: MIT
// The PlayStation's registers that this board and its programs use. The names are this file's
// own; the addresses and the bits are the hardware's.
#ifndef SNAKEHEAD_PS1_H
#define SNAKEHEAD_PS1_H

#include <stdint.h>

#define PS1_REG8(address) (*(volatile uint8_t *)(address))
#define PS1_REG16(address) (*(volatile uint16_t *)(address))
#define PS1_REG32(address) (*(volatile uint32_t *)(address))

/* the controller port */
#define PS1_PAD_DATA PS1_REG8(0x1F801040u)
#define PS1_PAD_STATUS PS1_REG16(0x1F801044u)
#define PS1_PAD_MODE PS1_REG16(0x1F801048u)
#define PS1_PAD_CONTROL PS1_REG16(0x1F80104Au)
#define PS1_PAD_RATE PS1_REG16(0x1F80104Eu)

/* interrupts: a flag is cleared by writing 0 to it */
#define PS1_INTERRUPT_FLAGS PS1_REG32(0x1F801070u)
#define PS1_INTERRUPT_MASK PS1_REG32(0x1F801074u)
#define PS1_INTERRUPT_VBLANK 0x001u
#define PS1_INTERRUPT_TIMER2 0x040u

/* timer 2: the CPU's clock, or an eighth of it */
#define PS1_TIMER2_COUNT PS1_REG16(0x1F801120u)
#define PS1_TIMER2_MODE PS1_REG16(0x1F801124u)
#define PS1_TIMER2_TARGET PS1_REG16(0x1F801128u)

/* the graphics processor: drawing commands (GP0), control commands (GP1) and its status */
#define PS1_GPU_DRAW PS1_REG32(0x1F801810u)
#define PS1_GPU_CONTROL PS1_REG32(0x1F801814u)
#define PS1_GPU_READY_COMMAND 0x04000000u

#define PS1_CLOCK_HZ 33868800u

/* Where the program leaves its output for a runner that reads the console's RAM (ps1_run.c):
   a ring of `room` bytes that the program writes at `written` and the runner reads at `read`.
   The runner finds it by its magic words and by `started`, which the program sets when it runs
   (the executable's bytes, which an emulator may keep as well, have it 0); until the runner sets
   `attached` the program does not wait for it. */
struct ps1_mailbox {
    uint32_t magic[4];
    volatile uint32_t started, attached, written, read, ended, status;
    uint32_t room;
    uint8_t ring[4096];
};
#define PS1_MAILBOX_STARTED 0x52554E53u
#define PS1_MAILBOX_MAGIC {0x534E414Bu, 0x45484541u, 0x444D4149u, 0x4C424F58u}

#endif
