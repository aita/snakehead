/* SPDX-License-Identifier: MIT */
/* A Game Boy Advance cartridge: code and constants in its ROM, read in place; the runtime's own
   data, the fast code and the stack in the 32 KiB of fast RAM; the collector's arena and the C
   heap in the 256 KiB of slow RAM. */
MEMORY
{
    ROM (rx) : ORIGIN = 0x08000000, LENGTH = 32M
    IWRAM (rwx) : ORIGIN = 0x03000000, LENGTH = 32K
    EWRAM (rw) : ORIGIN = 0x02000000, LENGTH = 256K
}

ENTRY(_start)

/* the top 256 bytes of the fast RAM are the interrupt stack and what the system ROM keeps */
__stack_top = 0x03007F00;
__stack_irq = 0x03007FA0;

SECTIONS
{
    .text :
    {
        KEEP(*(.header))
        KEEP(*(.text.reset))
        /* what of the collector runs at the start, or seldom: not worth the fast RAM */
        *mini.rt-*.o(.text.*add_arena* .text.*4grow* .text.*set_port* .text.*set_arena* .text.*set_large_arena*
                     .text.*set_roots_known* .text.*set_test_mode* .text.*set_settings* .text.*set_clock* .text.*root_tracer*
                     .text.*exclude_range* .text.*figures* .text.*settings* .text.*collect_until* .text.*collect_within*
                     .text.*7collectEv* .text.*drop_mark* .text.*restart_partial* .text.*now_ns* .text.*next_keeper*
                     .text.*status_text* .text.*5stats* .text.*8identity*)
    } > ROM

    /* what is worth the fast RAM, before .text takes the rest: 32 bits wide with no wait states,
       where the cartridge is 16 bits wide with one to three */
    .fast :
    {
        . = ALIGN(8);
        __fast_start = .;
        *(.fast .fast.*)
        *mini.rt-*.o(.text .text.*)     /* the collector */
        *libgcc.a:_clzsi2.o(.text .text.*)
        *libgcc.a:_ctzsi2.o(.text .text.*)
        *libgcc.a:_clzdi2.o(.text .text.*)
        *libgcc.a:_muldi3.o(.text .text.*)
        *libgcc.a:_udivsi3.o(.text .text.*)
        *libgcc.a:_divsi3.o(.text .text.*)
        *libgcc.a:_arm_addsubdf3.o(.text .text.*)
        *libgcc.a:_arm_muldivdf3.o(.text .text.*)
        *(.time_critical*)              /* the VM's dispatch loop, with --hot-sram on */
        . = ALIGN(8);
        __fast_end = .;
    } > IWRAM AT > ROM
    __fast_load = LOADADDR(.fast);

    .rom :
    {
        *(.text .text.*)
        KEEP(*(.init))
        KEEP(*(.fini))
        *(.rodata .rodata.*)
        . = ALIGN(4);
    } > ROM

    .ARM.extab : { *(.ARM.extab* .gnu.linkonce.armextab.*) } > ROM
    .ARM.exidx : { __exidx_start = .; *(.ARM.exidx* .gnu.linkonce.armexidx.*) __exidx_end = .; } > ROM

    .preinit_array : { PROVIDE_HIDDEN(__preinit_array_start = .); KEEP(*(.preinit_array*)) PROVIDE_HIDDEN(__preinit_array_end = .); } > ROM
    .init_array : { PROVIDE_HIDDEN(__init_array_start = .); KEEP(*(SORT(.init_array.*))) KEEP(*(.init_array*)) PROVIDE_HIDDEN(__init_array_end = .); } > ROM
    .fini_array : { PROVIDE_HIDDEN(__fini_array_start = .); KEEP(*(SORT(.fini_array.*))) KEEP(*(.fini_array*)) PROVIDE_HIDDEN(__fini_array_end = .); } > ROM

    /* the VM's tables, registers and frames, and the bytes objects of one byte (4 KiB): with them the fast RAM would leave
       the stack no room */
    .slow_data :
    {
        . = ALIGN(8);
        __slow_data_start = .;
        *vm.vm-*.o(.data .data.*)
        *(.data.*one_bytes*)
        . = ALIGN(8);
        __slow_data_end = .;
    } > EWRAM AT > ROM
    __slow_data_load = LOADADDR(.slow_data);

    .data :
    {
        . = ALIGN(8);
        __data_start = .;
        *(.got*)
        *(.data .data.*)
        . = ALIGN(8);
        __data_end = .;
    } > IWRAM AT > ROM
    __data_load = LOADADDR(.data);

    /* the collector's arena: not cleared at the start (an allocation clears its own block) */
    .arena (NOLOAD) : { . = ALIGN(16); *(.bss.*default_arena*) } > EWRAM

    /* what a program puts in the slow RAM itself */
    .ewram_bss (NOLOAD) :
    {
        . = ALIGN(16);
        __ewram_bss_start = .;
        *vm.vm-*.o(.bss .bss.*)
        *(.bss.*6random*generator*)     /* random's state, 2.5 KiB */
        *(.ewram .ewram.*)
        . = ALIGN(8);
        __ewram_bss_end = .;
    } > EWRAM

    .bss (NOLOAD) :
    {
        . = ALIGN(8);
        __bss_start = .;
        *(.bss .bss.*)
        *(COMMON)
        . = ALIGN(8);
        __bss_end = .;
    } > IWRAM

    __stack_floor = __bss_end;
    ASSERT(__stack_top - __stack_floor >= 8K, "the fast RAM leaves under 8 KiB of stack")

    /* the C heap: the slow RAM after the arena */
    end = __ewram_bss_end;
    __heap_start = __ewram_bss_end;
    __heap_end = ORIGIN(EWRAM) + LENGTH(EWRAM);

    /DISCARD/ : { *(.note.GNU-stack) *(.ARM.attributes.none) }
}
