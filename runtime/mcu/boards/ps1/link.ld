/* SPDX-License-Identifier: MIT */
/* A PlayStation executable: everything in the 2 MiB of RAM, after the 64 KiB the system ROM
   keeps, as the CPU's cached addresses show it. The C heap is between bss and the stack. */
OUTPUT_FORMAT("elf32-tradlittlemips")
OUTPUT_ARCH(mips)
ENTRY(_start)

MEMORY
{
    RAM (rwx) : ORIGIN = 0x80010000, LENGTH = 0x1F0000
}

__stack_size = 64K;
__stack_top = 0x801FFFF0;
__stack_floor = __stack_top - __stack_size;

SECTIONS
{
    .text :
    {
        __text_start = .;
        *(.text.start)
        *(.text .text.*)
        KEEP(*(.init))
        KEEP(*(.fini))
        *(.rodata .rodata.*)
        . = ALIGN(4);
        PROVIDE_HIDDEN(__preinit_array_start = .); KEEP(*(.preinit_array*)) PROVIDE_HIDDEN(__preinit_array_end = .);
        PROVIDE_HIDDEN(__init_array_start = .); KEEP(*(SORT(.init_array.*))) KEEP(*(.init_array*))
        /* the static constructors, which GCC for this target writes to .ctors */
        KEEP(*(SORT(.ctors.*))) KEEP(*(.ctors)) PROVIDE_HIDDEN(__init_array_end = .);
        PROVIDE_HIDDEN(__fini_array_start = .); KEEP(*(SORT(.fini_array.*))) KEEP(*(.fini_array*)) PROVIDE_HIDDEN(__fini_array_end = .);
        . = ALIGN(16);
    } > RAM

    .data :
    {
        __data_start = .;
        *(.data .data.*)
        . = ALIGN(16);
        _gp = . + 0x7ff0;
        *(.got*)
        *(.sdata .sdata.* .lit4 .lit8)
        . = ALIGN(16);
        __data_end = .;
    } > RAM

    /* the collector's arena: not cleared at the start (an allocation clears its own block) */
    .arena (NOLOAD) : { . = ALIGN(16); *(.bss.*default_arena*) } > RAM

    .bss (NOLOAD) :
    {
        . = ALIGN(16);
        __bss_start = .;
        *(.sbss .sbss.* .scommon)
        *(.bss .bss.*)
        *(COMMON)
        . = ALIGN(16);
        __bss_end = .;
    } > RAM

    end = __bss_end;
    __heap_start = __bss_end;
    __heap_end = __stack_floor;
    ASSERT(__heap_end - __heap_start >= 32K, "the RAM leaves under 32 KiB of C heap")

    /DISCARD/ : { *(.MIPS.abiflags) *(.reginfo) *(.note.*) *(.dtors .dtors.*) *(.eh_frame*) *(.gcc_except_table*) }
}
