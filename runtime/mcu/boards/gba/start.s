@ SPDX-License-Identifier: MIT
@ The cartridge's header and the reset: the stacks, the data and the fast code copied into RAM,
@ bss cleared, then snakehead_gba_start (board.c).
@
@ The header's logo (156 bytes at 4) is left blank: this repository does not carry it. A console's
@ own system ROM refuses such a cartridge; an emulator started without that ROM runs it.
    .syntax unified
    .cpu arm7tdmi

    .section .header, "ax", %progbits
    .arm
    .global _start
_start:
    b reset
    .space 156                  @ the logo: blank
    .ascii "SNAKEHEAD\0\0\0"    @ 0xA0: the title, 12 bytes
    .ascii "SNKE"               @ the game's code
    .ascii "00"                 @ the maker's code
    .byte 0x96                  @ fixed
    .byte 0, 0                  @ the main unit, the device
    .space 7
    .byte 0                     @ the version
    .byte 0                     @ 0xBD: the header's checksum (build.py writes it)
    .space 2
    .space 32                   @ 0xC0: the entries of a multiboot image, unused here
    .size _start, . - _start

    .section .text.reset, "ax", %progbits
    .arm
    .align 2
reset:
    mov r0, #0x12               @ interrupt mode
    msr cpsr_c, r0
    ldr sp, =__stack_irq
    mov r0, #0x1f               @ system mode, interrupts on (the master enable is still off)
    msr cpsr_c, r0
    ldr sp, =__stack_top
    ldr r0, =__fast_load
    ldr r1, =__fast_start
    ldr r2, =__fast_end
    bl copy
    ldr r0, =__data_load
    ldr r1, =__data_start
    ldr r2, =__data_end
    bl copy
    ldr r0, =__slow_data_load
    ldr r1, =__slow_data_start
    ldr r2, =__slow_data_end
    bl copy
    mov r3, #0
    ldr r1, =__bss_start
    ldr r2, =__bss_end
    bl clear
    ldr r1, =__ewram_bss_start
    ldr r2, =__ewram_bss_end
    bl clear
    ldr r0, =snakehead_gba_start
    mov lr, pc
    bx r0
1:  b 1b
copy:
    cmp r1, r2
    ldrlo r3, [r0], #4
    strlo r3, [r1], #4
    blo copy
    bx lr
clear:
    cmp r1, r2
    strlo r3, [r1], #4
    blo clear
    bx lr
    .pool

@ The interrupt handler, which the system ROM calls in ARM state with r0-r3, ip and lr saved:
@ acknowledges what came, counts vertical blanks and timer 1's overflows.
    .section .fast.interrupt, "ax", %progbits
    .arm
    .align 2
    .global snakehead_gba_interrupt
snakehead_gba_interrupt:
    mov r0, #0x04000000
    add r0, r0, #0x200
    ldr r1, [r0]                @ enable (low half), flags (high half)
    and r1, r1, r1, lsr #16
    strh r1, [r0, #2]           @ acknowledged in the hardware
    ldr r2, =0x03007FF8
    ldrh r3, [r2]
    orr r3, r3, r1
    strh r3, [r2]               @ and for the system ROM's waits
    tst r1, #0x0001
    ldrne r2, =snakehead_gba_vblanks
    ldrne r3, [r2]
    addne r3, r3, #1
    strne r3, [r2]
    tst r1, #0x0010
    ldrne r2, =snakehead_gba_overflows
    ldrne r3, [r2]
    addne r3, r3, #1
    strne r3, [r2]
    bx lr
    .pool
