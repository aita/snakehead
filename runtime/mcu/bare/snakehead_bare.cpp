// SPDX-License-Identifier: MIT
// The runtime and the mini collector on a machine without an operating system
// (docs/design/consoles.md): one thread, no scheduler. It gives what freertos/snakehead_freertos.cpp
// gives, over the same board functions (snakehead_freertos.h): the collector's root ranges and
// clock, the stack left, time.sleep(). There is no lock and no world to stop: an interrupt handler
// of the board touches no object, so nothing runs beside the program. The runtime's mutexes stay
// undefined (snakehead/os.hpp: weak, and then nothing).
#include "snakehead_bare.h"

#include <cstdint>
#include <cstdio>

#include "snakehead/gc/mini.hpp"
#include "snakehead/snakehead.hpp"

// The program's entry: the generated main, renamed (-Dmain=snakehead_program_main), a C++ function.
int snakehead_program_main(int argc, char **argv);

namespace {

char *stack_floor = nullptr;

std::uint64_t micros() noexcept { return snakehead_board_micros(); }

#if !defined(SNAKEHEAD_BARE_KEEP_HEAP)
// What the C heap has not taken becomes an arena of the collector's, once, when it asks for one: but for some room that the C
// heap may still grow by. (build.py --arena: the arena is as large as it says.)
#ifndef SNAKEHEAD_BARE_HEAP_ROOM
#define SNAKEHEAD_BARE_HEAP_ROOM (12u << 10)
#endif
void *more_arena(std::size_t at_least, bool, std::size_t *got) noexcept
{
    static bool given = false;
    const auto at = (reinterpret_cast<std::uintptr_t>(snakehead_heap_top) + SNAKEHEAD_BARE_HEAP_ROOM + 15) & ~std::uintptr_t{15};
    const auto end = reinterpret_cast<std::uintptr_t>(__heap_end);
    if (given || at >= end || end - at < at_least)
        return nullptr;
    given = true;
    snakehead_heap_end = reinterpret_cast<std::uint8_t *>(at);
    *got = end - at;
    return snakehead_heap_end;
}
#endif

#if defined(SNAKEHEAD_BARE_STATS)
// (build.py --stats) What the program took, on the output's device when it has ended: the stack's
// high water, found from the pattern it is filled with before the program, the C heap, and the
// collector's figures.
constexpr std::uint32_t pattern = 0xA5C3A5C3u;

[[gnu::noinline]] void fill_stack(char *floor)
{
    char here;
    for (char *p = floor; p < &here - 256; p += 4)
        *reinterpret_cast<volatile std::uint32_t *>(p) = pattern;
}

void report(char *floor, char *top, std::uint64_t us)
{
    char *p = floor;
    while (p < top && *reinterpret_cast<std::uint32_t *>(p) == pattern)
        p += 4;
    const snakehead::gc::mini::Figures f = snakehead::gc::mini::figures();
    static char text[400];
    const int n = std::snprintf(
        text, sizeof text,
        "stats: %lu us; stack %lu of %lu B; C heap %lu of %lu B; arena %lu B, live %lu, free %lu\n"
        "stats: %lu collections, longest %lu us, last %lu us; %lu compacting, longest %lu us\n",
        static_cast<unsigned long>(us), static_cast<unsigned long>(top - p), static_cast<unsigned long>(top - floor),
        static_cast<unsigned long>(snakehead_heap_top - __heap_start), static_cast<unsigned long>(snakehead_heap_end - __heap_start),
        static_cast<unsigned long>(f.arena_bytes), static_cast<unsigned long>(f.live_bytes), static_cast<unsigned long>(f.free_bytes),
        static_cast<unsigned long>(f.collections), static_cast<unsigned long>(f.longest_pause_us),
        static_cast<unsigned long>(f.last_pause_us), static_cast<unsigned long>(f.compactions),
        static_cast<unsigned long>(f.longest_compacting_pause_us));
    snakehead_board_write(text, static_cast<std::size_t>(n));
}
#endif

}  // namespace

extern "C" {

size_t snakehead_stack_left(void)
{
    char here;
    char *volatile at = &here;   // (an address the compiler does not see to be a local's)
    if (stack_floor == nullptr)
        return SIZE_MAX;
    return at > stack_floor ? static_cast<size_t>(at - stack_floor) : 0;
}

void snakehead_os_sleep_micros(uint64_t us)
{
    const uint64_t until = snakehead_board_micros() + us;
    while (snakehead_board_micros() < until) {
    }
}

void snakehead_bare_main(void *floor)
{
    stack_floor = static_cast<char *>(floor);
    snakehead::gc::mini::Port port;
    port.add_ranges = [](void (*add)(const void *, const void *)) noexcept { snakehead_board_ranges(add); };
    port.micros = micros;
#if !defined(SNAKEHEAD_BARE_KEEP_HEAP)
    port.more = more_arena;
#endif
    snakehead::gc::mini::set_port(port);
    // (the recursion guard tests this stack: a RecursionError before its last quarter is used)
    char here;
    snakehead::set_stack(floor, static_cast<std::size_t>(&here - stack_floor));
    static char name[] = "main";
    static char *argv[] = {name, nullptr};
#if defined(SNAKEHEAD_BARE_STATS)
    char top;
    fill_stack(stack_floor);
    const std::uint64_t t0 = snakehead_board_micros();
    const int status = snakehead_program_main(1, argv);
    report(stack_floor, &top, snakehead_board_micros() - t0);
    snakehead_board_exit(status);
#else
    snakehead_board_exit(snakehead_program_main(1, argv));
#endif
}

}  // extern "C"
