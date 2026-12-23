# SPDX-License-Identifier: MIT
# A PS-X EXE's start and the exception handler. The system ROM has loaded the program and jumps
# here with interrupts as it left them; the program keeps the machine from then on, and calls the
# ROM only to print a character.
    .set noreorder
    .set noat

    .section .text.start, "ax", @progbits
    .global _start
    .type _start, @function
_start:
    mtc0  $zero, $12            # no interrupts
    lui   $t0, %hi(__bss_start)
    addiu $t0, $t0, %lo(__bss_start)
    lui   $t1, %hi(__bss_end)
    addiu $t1, $t1, %lo(__bss_end)
1:  sltu  $t2, $t0, $t1
    beqz  $t2, 2f
    nop
    sw    $zero, 0($t0)
    b     1b
    addiu $t0, $t0, 4
2:  lui   $sp, %hi(__stack_top)
    addiu $sp, $sp, %lo(__stack_top)
    addiu $sp, $sp, -32
    lui   $gp, %hi(_gp)
    addiu $gp, $gp, %lo(_gp)
    move  $fp, $zero
    lui   $t0, %hi(snakehead_ps1_start)
    addiu $t0, $t0, %lo(snakehead_ps1_start)
    jr    $t0
    move  $ra, $zero
    .size _start, . - _start

# What the CPU runs at 0x80000080 for an interrupt or a fault: board.c copies these four
# instructions there, and keeps the ROM's own, which system calls still go to.
    .section .text.exception, "ax", @progbits
    .global snakehead_ps1_vector
snakehead_ps1_vector:
    lui   $k0, %hi(snakehead_ps1_exception)
    addiu $k0, $k0, %lo(snakehead_ps1_exception)
    jr    $k0
    nop

    .global snakehead_ps1_exception
    .type snakehead_ps1_exception, @function
snakehead_ps1_exception:
    lui   $k0, %hi(saved)
    addiu $k0, $k0, %lo(saved)
    .set push
    .set noat
    sw    $at, 0($k0)
    sw    $t0, 4($k0)
    sw    $t1, 8($k0)
    sw    $t2, 12($k0)
    mfc0  $t0, $13              # the cause
    nop
    andi  $t0, $t0, 0x7c
    bnez  $t0, not_an_interrupt
    lui   $t0, 0x1f80
    lw    $t1, 0x1070($t0)      # the flags
    lw    $t2, 0x1074($t0)      # and the mask
    nop
    and   $t1, $t1, $t2
    nor   $t2, $t1, $zero
    sw    $t2, 0x1070($t0)      # acknowledged
    andi  $t2, $t1, 0x1         # the vertical blank
    beqz  $t2, 1f
    andi  $t2, $t1, 0x40        # timer 2's overflow
    lui   $at, %hi(snakehead_ps1_vblanks)
    lw    $t0, %lo(snakehead_ps1_vblanks)($at)
    nop
    addiu $t0, $t0, 1
    sw    $t0, %lo(snakehead_ps1_vblanks)($at)
1:  beqz  $t2, 2f
    nop
    lui   $at, %hi(snakehead_ps1_overflows)
    lw    $t0, %lo(snakehead_ps1_overflows)($at)
    nop
    addiu $t0, $t0, 1
    sw    $t0, %lo(snakehead_ps1_overflows)($at)
2:  lw    $at, 0($k0)
    lw    $t0, 4($k0)
    lw    $t1, 8($k0)
    lw    $t2, 12($k0)
    mfc0  $k1, $14
    nop
    jr    $k1
    rfe

not_an_interrupt:
    addiu $t0, $t0, -0x20       # a system call: the ROM's handler
    bnez  $t0, fault
    nop
    lw    $at, 0($k0)
    lw    $t0, 4($k0)
    lw    $t1, 8($k0)
    lw    $t2, 12($k0)
    lui   $k0, %hi(snakehead_ps1_rom_vector)
    addiu $k0, $k0, %lo(snakehead_ps1_rom_vector)
    jr    $k0
    nop

fault:
    mfc0  $a0, $13
    mfc0  $a1, $14
    mfc0  $a2, $8
    move  $a3, $ra
    lui   $sp, %hi(fault_stack_top)
    addiu $sp, $sp, %lo(fault_stack_top)
    lui   $t0, %hi(snakehead_ps1_fault)
    addiu $t0, $t0, %lo(snakehead_ps1_fault)
    jr    $t0
    addiu $sp, $sp, -32
    .set pop
    .size snakehead_ps1_exception, . - snakehead_ps1_exception

# void snakehead_ps1_rom_putchar(int c): the ROM's putchar, function 0x3D of the table at 0xB0
    .section .text.rom_putchar, "ax", @progbits
    .global snakehead_ps1_rom_putchar
    .type snakehead_ps1_rom_putchar, @function
snakehead_ps1_rom_putchar:
    li    $t2, 0xb0
    jr    $t2
    li    $t1, 0x3d
    .size snakehead_ps1_rom_putchar, . - snakehead_ps1_rom_putchar

# void snakehead_ps1_flush_code(void): the ROM's FlushCache, function 0x44 of the table at 0xA0
    .section .text.flush_code, "ax", @progbits
    .global snakehead_ps1_flush_code
    .type snakehead_ps1_flush_code, @function
snakehead_ps1_flush_code:
    li    $t2, 0xa0
    jr    $t2
    li    $t1, 0x44
    .size snakehead_ps1_flush_code, . - snakehead_ps1_flush_code

# void snakehead_ps1_set_status(uint32_t status): the CPU's status register
    .section .text.set_status, "ax", @progbits
    .global snakehead_ps1_set_status
    .type snakehead_ps1_set_status, @function
snakehead_ps1_set_status:
    mtc0  $a0, $12
    nop
    nop
    jr    $ra
    nop
    .size snakehead_ps1_set_status, . - snakehead_ps1_set_status

    .section .bss.exception, "aw", @nobits
    .align 3
saved:
    .space 16
    .space 1024
fault_stack_top:
