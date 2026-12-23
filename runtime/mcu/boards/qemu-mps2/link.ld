/* SPDX-License-Identifier: MIT */
/* QEMU's mps2-an385 as a Snakehead board: code in its 4 MiB at 0, RAM cut to the RP2040's
   264 KiB so that what fits here fits there. */
MEMORY
{
    FLASH (rx) : ORIGIN = 0x00000000, LENGTH = 4M
    RAM (rwx) : ORIGIN = 0x20000000, LENGTH = 264K
}

ENTRY(Reset_Handler)

__stack_size = 4K;

SECTIONS
{
    .isr_vector : { KEEP(*(.isr_vector)) } > FLASH

    .text :
    {
        *(.text*)
        KEEP(*(.init))
        KEEP(*(.fini))
        *(.rodata*)
        . = ALIGN(4);
    } > FLASH

    .ARM.extab : { *(.ARM.extab* .gnu.linkonce.armextab.*) } > FLASH
    .ARM.exidx : { __exidx_start = .; *(.ARM.exidx* .gnu.linkonce.armexidx.*) __exidx_end = .; } > FLASH

    .preinit_array : { PROVIDE_HIDDEN(__preinit_array_start = .); KEEP(*(.preinit_array*)) PROVIDE_HIDDEN(__preinit_array_end = .); } > FLASH
    .init_array : { PROVIDE_HIDDEN(__init_array_start = .); KEEP(*(SORT(.init_array.*))) KEEP(*(.init_array*)) PROVIDE_HIDDEN(__init_array_end = .); } > FLASH
    .fini_array : { PROVIDE_HIDDEN(__fini_array_start = .); KEEP(*(SORT(.fini_array.*))) KEEP(*(.fini_array*)) PROVIDE_HIDDEN(__fini_array_end = .); } > FLASH

    __etext = ALIGN(8);

    .data : AT(__etext)
    {
        . = ALIGN(8);
        __data_start__ = .;
        *(.got*)
        *(.data*)
        *(.time_critical*)   /* code to run from RAM (the VM's --hot-sram), as pico-sdk places it */
        . = ALIGN(8);
        __data_end__ = .;
    } > RAM

    /* the TLS image: copied into the one TLS block (board.c) */
    .tdata : AT(__etext + SIZEOF(.data))
    {
        . = ALIGN(8);
        __tdata_start = .;
        *(.tdata .tdata.*)
        . = ALIGN(8);
        __tdata_end = .;
    } > RAM
    .tbss (NOLOAD) :
    {
        __tbss_start = .;
        *(.tbss .tbss.*)
        . = ALIGN(8);
        __tbss_end = .;
    } > RAM
    __tdata_load = LOADADDR(.tdata);

    .bss (NOLOAD) :
    {
        . = ALIGN(8);
        __bss_start__ = .;
        *(.bss*)
        *(COMMON)
        . = ALIGN(8);
        __bss_end__ = .;
    } > RAM

    /* the C heap (newlib's malloc, through _sbrk) up to the main stack */
    . = ALIGN(8);
    end = .;
    __heap_start = .;
    __StackTop = ORIGIN(RAM) + LENGTH(RAM);
    __StackLimit = __StackTop - __stack_size;
    __heap_end = __StackLimit;
    ASSERT(__heap_start <= __heap_end, "RAM overflowed")
}
