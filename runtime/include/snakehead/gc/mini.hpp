// SPDX-License-Identifier: MIT
/*
 * What is the mini collector's own (SNAKEHEAD_GC_MINI; src/gc/mini.cpp), beside the
 * API of gc.hpp that it implements: the arena, the memory it scans
 * conservatively, and the hooks of the system it runs on (FreeRTOS on a
 * microcontroller, a desktop OS in tests). docs/design/microcontroller.md.
 *
 * - **The arena.** One range of memory in granules of 8 bytes, with four bitmaps
 *   over it (block starts, allocated, marked, header after a vtable) and the
 *   mark stack at its front. A block is a run of granules from one start bit to
 *   the next; free blocks are on segregated lists (exactly n granules for n up to
 *   16, first fit above). There is no header of the collector's in an object: the
 *   gc::Object header the runtime already writes is all.
 * - **More arenas.** A large-object arena (set_large_arena, or
 *   SNAKEHEAD_GC_MINI_LARGE_ARENA bytes of static memory) takes the allocations of
 *   SNAKEHEAD_GC_MINI_LARGE bytes or more (default 4096), and its blocks never
 *   move, so that a compaction slides only the small ones. When an allocation finds
 *   no block even after a collection that compacts, the port's `more` may give
 *   another arena (on a Linux host, malloc, unless SNAKEHEAD_GC_MINI_NO_GROW). An
 *   allocation takes from an arena of its kind first, then from the others.
 * - **Roots.** Those of gc.hpp (Root, root tracers), and every word of the ranges
 *   it scans (the program's data and bss, the C heap, the stacks): a word that
 *   points into an allocated block, at its start or inside it, keeps the block.
 *   At a safe point of compiled code (set_roots_known) no word is scanned: every
 *   reference is in a Root, a tracer or a frame of the shadow stack then, so an int
 *   that looks like an address keeps nothing.
 *   The arena itself is never scanned as a root. Its own tables (finalizable
 *   objects, rescans) hold their pointers complemented, so a scan does not take
 *   them for references.
 * - **When it collects.** When an allocation finds no block (inside script code
 *   or the runtime: the conservative scan makes it safe anywhere), and when
 *   collect() or collect_step() is called. It stops the world for the whole
 *   collection (the port's stop_world; FreeRTOS: the scheduler suspended, with
 *   the program's tasks on one core). There is no write barrier: marking() is
 *   always false. (With SNAKEHEAD_GC_MINI_STEPS, a trial, it marks and sweeps in
 *   short steps at safe points, with a barrier: docs/design/mini-steps.md.)
 */
#ifndef SNAKEHEAD_GC_MINI_HPP
#define SNAKEHEAD_GC_MINI_HPP

#include <cstddef>
#include <cstdint>

namespace snakehead::gc::mini {

/* The system's hooks. Each may be null (nothing to do). lock/unlock guard
 * allocation and collection between the program's tasks; stop_world/start_world
 * bracket a collection (the other tasks must not run between them); add_ranges
 * hands the collector the memory to scan conservatively, at each collection,
 * with the arena left out by the collector (data, bss, the C heap, every task's
 * stack; on a desktop host the calling thread's stack is scanned without it). */
struct Port {
    void (*lock)() noexcept = nullptr;
    void (*unlock)() noexcept = nullptr;
    void (*stop_world)() noexcept = nullptr;
    void (*start_world)() noexcept = nullptr;
    void (*add_ranges)(void (*add)(const void *lo, const void *hi)) noexcept = nullptr;
    std::uint64_t (*micros)() noexcept = nullptr;
    /* another arena of at least `at_least` bytes, for large objects or not: the memory, with
       its size in *got, or null (none: the allocation fails). The collector keeps it. */
    void *(*more)(std::size_t at_least, bool large, std::size_t *got) noexcept = nullptr;
};
void set_port(const Port &port) noexcept;

/* The arena: before the first allocation (later: ignored, false). Without it, the
 * first allocation takes a static one of SNAKEHEAD_GC_MINI_ARENA bytes (default:
 * 8 MiB on a 64-bit host, 128 KiB on a 32-bit target). */
bool set_arena(void *mem, std::size_t bytes) noexcept;

/* A large-object arena (see the top): false when there are already 16 arenas or it is under
 * 4 KiB. */
bool set_large_arena(void *mem, std::size_t bytes) noexcept;

/* What the arena holds now and what the last collection did. */
struct Figures {
    std::size_t arena_bytes = 0;    /* the blocks' bytes, of every arena */
    std::size_t arenas = 0;         /* the arenas: the first, a large one, those `more` gave */
    std::size_t live_bytes = 0;     /* after the last collection */
    std::size_t free_bytes = 0;     /* now */
    std::size_t largest_free = 0;   /* after the last collection: the largest block */
    std::size_t scanned_bytes = 0;  /* scanned conservatively by the last collection */
    std::uint64_t collections = 0;
    std::uint64_t last_pause_us = 0;
    std::uint64_t longest_pause_us = 0;
    std::uint64_t compactions = 0;  /* collections that slid blocks (docs/design/moving_gc.md) */
    std::uint64_t longest_compacting_pause_us = 0;
};
Figures figures() noexcept;

#if defined(SNAKEHEAD_GC_MINI_MEASURE)
/* Built with SNAKEHEAD_GC_MINI_MEASURE: what a moving collector would gain
   (docs/design/moving_gc.md), from the last collection; peak_live over all of them. */
struct Measure {
    std::size_t pinned_bytes = 0;               /* live blocks a conservative word points into */
    std::size_t pinned_by_roots = 0;            /* of them, those a root points into */
    std::size_t pinned_by_values = 0;           /* those only a trace's mark() of a value reached */
    std::size_t largest_after_slide = 0;        /* the largest free block a sliding compaction would leave */
    std::size_t largest_after_slide_roots = 0;  /* the same, were only the roots' blocks pinned */
    std::size_t peak_live = 0;
};
Measure measure() noexcept;
#endif

/* From a type's trace function, while a collection marks: marks the object that
   `word` points into, if it points into an allocated block (an untyped slot that
   may hold an integer or a reference: the register VM's lists, dicts and objects). */
void mark_maybe(std::uintptr_t word) noexcept;

/* From a type's trace function, while a collection marks: every word of the block that p is
   in marked as mark_maybe marks it (a block of untyped words; the runtime's own buffers no longer
   need it: a buffer set aside is held by a heap object that traces it, list.sort's SortScratch). */
void scan_block(const void *p) noexcept;

/* A range of the program's memory the conservative scan leaves out (one at a time; null, null:
   none): memory a root tracer traces itself, by the types it knows (the register VM's register
   file, docs/design/moving_gc.md, 4.5). */
void exclude_range(const void *lo, const void *hi) noexcept;

/* Whether every reference that the program holds is in a Root or a root tracer now, so that a collection asked
   for need not scan: at a safe point of compiled code, whose frames are the shadow stack's (core.cpp). One that
   compacts scans all the same, as the locals in registers are not rewritten; so does one under a port with other
   tasks (stop_world). */
void set_roots_known(bool known) noexcept;

#if defined(SNAKEHEAD_GC_FREEZE)
/* What is allocated now is alive until unfreeze(): how many blocks that is. */
std::uint64_t freeze() noexcept;
void unfreeze() noexcept;
#endif

/* Whether p could be a precise reference: null, outside the arena, or the start of an allocated
   block (its object's header). A check of a value a precise trace is about to follow. */
bool is_reference(const void *p) noexcept;

}  // namespace snakehead::gc::mini

#endif
