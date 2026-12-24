// SPDX-License-Identifier: MIT
// The Game Boy Advance's registers and memories that this board and its programs use. The names
// are this file's own; the addresses and the bits are the hardware's.
#ifndef SNAKEHEAD_GBA_H
#define SNAKEHEAD_GBA_H

#include <stdint.h>

#define GBA_REG16(address) (*(volatile uint16_t *)(address))
#define GBA_REG32(address) (*(volatile uint32_t *)(address))

/* the display */
#define GBA_DISPLAY_CONTROL GBA_REG16(0x04000000u)
#define GBA_DISPLAY_STATUS GBA_REG16(0x04000004u)
#define GBA_LINE GBA_REG16(0x04000006u)
#define GBA_PALETTE ((volatile uint16_t *)0x05000000u)
#define GBA_VRAM ((volatile uint16_t *)0x06000000u)
#define GBA_OBJECTS ((volatile uint16_t *)0x07000000u)

/* DMA channel 3 */
#define GBA_DMA3_FROM GBA_REG32(0x040000D4u)
#define GBA_DMA3_TO GBA_REG32(0x040000D8u)
#define GBA_DMA3_CONTROL GBA_REG32(0x040000DCu)

/* the timers: n is 0 to 3; count (reload when written), control */
#define GBA_TIMER_COUNT(n) GBA_REG16(0x04000100u + 4u * (n))
#define GBA_TIMER_CONTROL(n) GBA_REG16(0x04000102u + 4u * (n))
#define GBA_TIMER_CASCADE 0x0004u
#define GBA_TIMER_INTERRUPT 0x0040u
#define GBA_TIMER_ON 0x0080u

/* the buttons: a bit is 0 while its button is held */
#define GBA_BUTTONS GBA_REG16(0x04000130u)

/* interrupts, and the cartridge's wait states */
#define GBA_INTERRUPT_ENABLE GBA_REG16(0x04000200u)
#define GBA_INTERRUPT_FLAGS GBA_REG16(0x04000202u)
#define GBA_WAIT_CONTROL GBA_REG16(0x04000204u)
#define GBA_INTERRUPT_MASTER GBA_REG16(0x04000208u)
#define GBA_INTERRUPT_VBLANK 0x0001u
#define GBA_INTERRUPT_TIMER1 0x0010u
/* what the system ROM's interrupt code reads: the handler's address, and the flags seen */
#define GBA_INTERRUPT_HANDLER GBA_REG32(0x03007FFCu)
#define GBA_INTERRUPT_SEEN GBA_REG16(0x03007FF8u)

/* mGBA's debug log */
#define GBA_LOG_ENABLE GBA_REG16(0x04FFF780u)
#define GBA_LOG_SEND GBA_REG16(0x04FFF700u)
#define GBA_LOG_TEXT ((volatile char *)0x04FFF600u)

#define GBA_CLOCK_HZ 16777216u

#ifdef __cplusplus
extern "C" {
#endif

/* What the host API `console` calls (runtime/mcu/host/console.hpp; board.c): the cycles since the
   reset, from timers 0 and 1; the vertical blanks; the buttons held; a wait for the next blank,
   with the CPU halted. */
uint64_t snakehead_console_cycles(void);
uint32_t snakehead_console_frame(void);
uint32_t snakehead_console_buttons(void);
void snakehead_console_wait_frame(void);

#ifdef __cplusplus
}
#endif
#endif
