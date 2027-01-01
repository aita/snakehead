// SPDX-License-Identifier: MIT
/*
 * The mini collector: gc.hpp's API over its arenas, stop-the-world, scanning RAM
 * conservatively (snakehead/gc/mini.hpp has the design; built instead of gc.cpp
 * when SNAKEHEAD_GC_MINI is defined). docs/design/microcontroller.md.
 *
 * Single heap: every gc::Heap is the same arenas (seal_heap collects, adopt_heap has
 * nothing to do), so a program's jobs, which need heaps of their own, are not
 * supported with it.
 *
 * Arenas: the first (the static one, or set_arena's), a large-object arena when one is
 * given (set_large_arena, SNAKEHEAD_GC_MINI_LARGE_ARENA), and those the port's `more` gives
 * when an allocation still finds no block after a collection that compacts. Each has its
 * own bitmaps and mark stack; the functions below work on the current one, A, which a scope
 * (InArena) sets to the arena an address is in. A large arena's blocks never move.
 */
#if defined(SNAKEHEAD_GC_MINI)

#include "snakehead/gc/gc.hpp"
#include "snakehead/gc/mini.hpp"

#include <csetjmp>
#include <cstdlib>
#include <cstdio>
#include <cstring>

/* A desktop: the collector finds the program's data and stack itself (scan_host_ranges). macOS's
   parts are written, not tested. */
#if defined(__linux__)
#include <pthread.h>
#include <sys/mman.h>
#include <time.h>
#define SNAKEHEAD_GC_MINI_HOST 1
#elif defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#define SNAKEHEAD_GC_MINI_HOST 1
#elif defined(__APPLE__)
#include <mach-o/getsect.h>
#include <mach-o/ldsyms.h>
#include <pthread.h>
#include <sys/mman.h>
#include <time.h>
#define SNAKEHEAD_GC_MINI_HOST 1
#endif

/* Under AddressSanitizer (Clang) a free block is poisoned until it is allocated, in the arenas and
   in the hosts' C heap, and nothing of this file is instrumented: it reads the stacks and the free
   blocks. The stack is the thread's own, with the locals in it, for the scan to find; and the leak
   check knows only a heap of the sanitizer's. */
#if defined(__clang__) && defined(__has_feature)
#if __has_feature(address_sanitizer)
#define SNAKEHEAD_MINI_ASAN 1
#endif
#endif
#if defined(SNAKEHEAD_MINI_ASAN)
#include <sanitizer/asan_interface.h>
#pragma clang attribute push(__attribute__((no_sanitize("address"))), apply_to = function)
#define SNAKEHEAD_MINI_POISON(p, n) __asan_poison_memory_region(p, n)
#define SNAKEHEAD_MINI_UNPOISON(p, n) __asan_unpoison_memory_region(p, n)
extern "C" const char *__asan_default_options() { return "detect_stack_use_after_return=0:detect_leaks=0"; }  // NOLINT
#else
#define SNAKEHEAD_MINI_POISON(p, n) ((void)0)
#define SNAKEHEAD_MINI_UNPOISON(p, n) ((void)0)
#endif

#if defined(SNAKEHEAD_GC_MINI_HOST) && !defined(SNAKEHEAD_GC_MINI_NO_HOST_MALLOC)
#define SNAKEHEAD_GC_MINI_HOST_MALLOC 1
/* (SNAKEHEAD_GC_MINI_OPERATOR_NEW: on Linux too as elsewhere, to test that way there) */
#if !defined(__linux__) && !defined(SNAKEHEAD_GC_MINI_OPERATOR_NEW)
#define SNAKEHEAD_GC_MINI_OPERATOR_NEW 1
#endif
#include "mini_host_malloc.inc"
#endif

#ifndef SNAKEHEAD_GC_MINI_ARENA
#if UINTPTR_MAX > 0xffffffffu
#define SNAKEHEAD_GC_MINI_ARENA (8u << 20)
#else
#define SNAKEHEAD_GC_MINI_ARENA (128u << 10)
#endif
#endif

/* An allocation of this many bytes or more is a large object: it goes to a large arena when
   there is one (SNAKEHEAD_GC_MINI_LARGE_ARENA, set_large_arena, or one the port's `more`
   gives), where blocks never move, so that the small blocks a compaction slides do not
   leave large ones no room. */
#ifndef SNAKEHEAD_GC_MINI_LARGE
#define SNAKEHEAD_GC_MINI_LARGE 4096u
#endif

/* On a desktop, more arenas come from the system when an allocation finds no block even after
   a compaction (mini::Port::more), unless SNAKEHEAD_GC_MINI_NO_GROW: a test that the program
   fits a board's RAM (tests/corpus_test.py --gc-mini) builds with it. */
#if defined(SNAKEHEAD_GC_MINI_HOST) && !defined(SNAKEHEAD_GC_MINI_NO_GROW)
#define SNAKEHEAD_GC_MINI_HOST_GROW 1
#endif

namespace snakehead::gc {

namespace detail {
DefaultHeap the_default_heap;
}  // namespace detail

namespace {

constexpr std::size_t gran = 8;
constexpr std::uint32_t min_gran = 2;      /* a free block holds its link and its size */
constexpr std::uint32_t mark_stack_cap = 512;

struct FreeBlock {
    FreeBlock *next;
    std::uint32_t n; /* granules */
};

/* Pointers the collector keeps outside the arena, complemented so that a
 * conservative scan of the C heap does not take them for references. */
struct HiddenTable {
    std::uintptr_t *v = nullptr;
    std::size_t n = 0, cap = 0;
    bool push(const Object *o) noexcept
    {
        if (n == cap) {
            std::size_t c = cap ? cap * 2 : 64;
            auto *nv = static_cast<std::uintptr_t *>(std::realloc(v, c * sizeof *v));
            if (nv == nullptr)
                return false;
            v = nv;
            cap = c;
        }
        v[n++] = ~reinterpret_cast<std::uintptr_t>(o);
        return true;
    }
    Object *at(std::size_t i) const noexcept { return reinterpret_cast<Object *>(~v[i]); }
    void remove_at(std::size_t i) noexcept
    {
        /* order kept (next_keeper and finalizers go in the order recorded) */
        std::memmove(v + i, v + i + 1, (n - i - 1) * sizeof *v);
        n -= 1;
    }
};

/* identity(): the numbers given to objects, by address, complemented as in HiddenTable: an array,
 * and once it holds more than `few`, a hash index of its places. A collection rewrites the array in
 * place (the dead dropped, the moved forwarded) and marks the index stale, which the next lookup
 * fills again in the memory it has: neither allocates while a collection runs. On a
 * microcontroller few objects are asked their identity, and those need no index: a longer table
 * takes 16 bytes an entry and 8 to 16 more for its index. Numbers are odd (2n + 1); one heap, under
 * the collector's lock. */
struct IdEntry {
    std::uintptr_t hidden;
    std::uint64_t number;
};
struct IdTable {
    static constexpr std::size_t few = 16;
    static constexpr std::uint32_t none = UINT32_MAX;
    IdEntry *v = nullptr;
    std::uint32_t *index = nullptr;   /* 2 * cap places in v, or none; probed one by one */
    std::size_t n = 0, cap = 0;       /* (cap: a power of two) */
    std::uint64_t next = 0;
    bool stale = true;
    /* where the index holds `hidden`, or the free place it would take */
    std::size_t slot(std::uintptr_t hidden) const noexcept
    {
        const std::size_t mask = 2 * cap - 1;
        std::uint64_t h = static_cast<std::uint64_t>(~hidden >> 3) * 0x9e3779b97f4a7c15ULL;
        auto i = static_cast<std::size_t>(h >> 32) & mask;
        while (index[i] != none && v[index[i]].hidden != hidden)
            i = (i + 1) & mask;
        return i;
    }
    void fill() noexcept
    {
        std::memset(index, 0xff, 2 * cap * sizeof *index);
        for (std::size_t i = 0; i < n; i++)
            index[slot(v[i].hidden)] = static_cast<std::uint32_t>(i);
        stale = false;
    }
    bool grow() noexcept
    {
        const std::size_t c = cap ? cap * 2 : few;
        if (c > none / 2)
            return false;
        if (c > few) {
            auto *ni = static_cast<std::uint32_t *>(std::malloc(2 * c * sizeof *index));
            if (ni == nullptr)
                return false;
            std::free(index);
            index = ni;
            stale = true;
        }
        auto *nv = static_cast<IdEntry *>(std::realloc(v, c * sizeof *v));
        if (nv == nullptr)
            return false;   /* (a larger index than cap needs, stale: filled for cap) */
        v = nv;
        cap = c;
        return true;
    }
    /* the number of o, given now if it has none; false: no memory for the table */
    bool number_of(const Object *o, std::uint64_t *out) noexcept
    {
        const std::uintptr_t hidden = ~reinterpret_cast<std::uintptr_t>(o);
        std::size_t at = n;
        if (cap <= few) {
            for (at = 0; at < n && v[at].hidden != hidden;)
                at++;
        } else {
            if (stale)
                fill();
            if (const std::uint32_t place = index[slot(hidden)]; place != none)
                at = place;
        }
        if (at == n) {
            if (n == cap && !grow())
                return false;
            v[n++] = IdEntry{hidden, 2 * next++ + 1};
            if (cap > few) {
                if (stale)
                    fill();
                else
                    index[slot(hidden)] = static_cast<std::uint32_t>(at);
            }
        }
        *out = v[at].number;
        return true;
    }
};

struct RootTracerEntry {
    RootTracerFn fn;
    void *data;
};

struct Arena {
    bool ready = false;
    bool large = false;   /* for large objects: its blocks never move */
    std::uint8_t *region_lo = nullptr, *region_hi = nullptr; /* all of it: never scanned as a root */
    std::uint8_t *lo = nullptr, *hi = nullptr;               /* the blocks */
    std::uint32_t ngran = 0, words = 0;
    std::uint32_t *start = nullptr, *alloc = nullptr, *mark = nullptr, *shifted = nullptr;
    FreeBlock *small_free[17] = {};
#if defined(SNAKEHEAD_GC_MINI_HOST)
    std::uint32_t small_sizes = 0;   /* a bit for each of small_free's that may have a block */
#endif
    FreeBlock *large_free = nullptr;
    Object **stack = nullptr;
    std::uint32_t stack_n = 0;
    bool overflow = false;
#if defined(SNAKEHEAD_GC_MINI_STEPS)
    std::uint32_t redo = UINT32_MAX;   /* the lowest marked block that found no room on the stack (none: past them all) */
#endif
    std::size_t free_bytes = 0;
    /* a compaction's: whether blocks move, and the forwarding table (in the mark stack) */
    bool moving = false;
    std::uint32_t *cursor_at = nullptr;
    std::uint32_t chunk_shift = 6;
    /* (SNAKEHEAD_GC_MINI_MOVE) the end of the granules a block was allocated in since the
       arena's free tail was last poisoned: above it the tail still is, and a compaction
       poisons only up to it (else each one would write the whole tail) */
    std::uint32_t dirty_end = UINT32_MAX;
};

/* How many arenas there can be: 148 bytes each on a 32-bit machine, so a port that gives none by
   `more` sets it to what it has. */
#ifndef SNAKEHEAD_GC_MINI_ARENAS
#define SNAKEHEAD_GC_MINI_ARENAS 16u
#endif
constexpr std::uint32_t max_arenas = SNAKEHEAD_GC_MINI_ARENAS;
/* The arenas and their span (a quick test of a word the conservative scan reads), in one
   struct the scan leaves out: the span's low end is an arena's first block, which it would pin */
struct ArenaSet {
    Arena a[max_arenas];
    std::uintptr_t lo = UINTPTR_MAX, hi = 0;
};
ArenaSet arena_set;
Arena (&arenas)[max_arenas] = arena_set.a;
std::uintptr_t &arenas_lo = arena_set.lo;
std::uintptr_t &arenas_hi = arena_set.hi;
std::uint32_t narenas = 0;
/* the current arena (see the top) */
Arena *A = &arenas[0];

struct InArena {
    Arena *saved;
    explicit InArena(Arena *a) noexcept : saved(A) { A = a; }
    ~InArena() { A = saved; }
    InArena(const InArena &) = delete;
    InArena &operator=(const InArena &) = delete;
};

/* the arena whose blocks hold address p, or null */
Arena *arena_of(std::uintptr_t p) noexcept
{
    if (p < arenas_lo || p >= arenas_hi)
        return nullptr;
    if (narenas == 1)
        return &arenas[0];   /* (the span is its) */
    for (std::uint32_t i = 0; i < narenas; i++)
        if (p >= reinterpret_cast<std::uintptr_t>(arenas[i].lo) && p < reinterpret_cast<std::uintptr_t>(arenas[i].hi))
            return &arenas[i];
    return nullptr;
}
mini::Port port;
mini::Figures fig;
Stats last_stats;
std::uint64_t since_mark = 0;
bool test_mode = false;   /* set_test_mode() */
HiddenTable finalizable, rescans, kept;
#if defined(SNAKEHEAD_GC_FREEZE)
HiddenTable remembered;            /* the frozen objects that were changed (freeze()) */
std::uint64_t freeze_test = 0;     /* SNAKEHEAD_GC_MINI_FREEZE_TEST */
#endif
IdTable ids;
Root *roots = nullptr;
RootTracerEntry *tracers = nullptr;
std::size_t ntracers = 0, tracers_cap = 0;
Settings the_settings;
ClockFn clock_fn = nullptr;
void *clock_data = nullptr;
bool collecting = false;
std::uint32_t live_objects = 0;   /* marked by this collection */

alignas(16) std::uint8_t default_arena[SNAKEHEAD_GC_MINI_ARENA];
#if defined(SNAKEHEAD_GC_MINI_LARGE_ARENA)
alignas(16) std::uint8_t default_large_arena[SNAKEHEAD_GC_MINI_LARGE_ARENA];
#endif
#if defined(SNAKEHEAD_GC_MINI_MEASURE)
mini::Measure measured;
#endif
#if defined(SNAKEHEAD_GC_MINI_HOST)
/* SNAKEHEAD_GC_MINI_STRESS=N (tests): a collection before every N-th allocation, so that an
   object reached only from where the scan does not look is freed while it is still used */
std::uint64_t stress_every = 0, stress_count = 0;
#endif
#if defined(SNAKEHEAD_GC_MINI_HOST)
/* SNAKEHEAD_GC_MINI_MOVE=1 (tests): every collection compacts, and what a block leaves is
   poisoned, so that a reference a compaction did not update reads garbage */
bool move_stress = false;
#else
constexpr bool move_stress = false;
#endif

inline void bset(std::uint32_t *bm, std::uint32_t g) noexcept { bm[g >> 5] |= 1u << (g & 31); }
inline void bclr(std::uint32_t *bm, std::uint32_t g) noexcept { bm[g >> 5] &= ~(1u << (g & 31)); }
inline bool btest(const std::uint32_t *bm, std::uint32_t g) noexcept { return (bm[g >> 5] >> (g & 31)) & 1u; }
inline std::uint32_t gidx(const void *p) noexcept { return static_cast<std::uint32_t>((static_cast<const std::uint8_t *>(p) - A->lo) / gran); }
inline std::uint8_t *gptr(std::uint32_t g) noexcept { return A->lo + std::size_t{g} * gran; }

void lock() noexcept
{
    if (port.lock)
        port.lock();
}
void unlock() noexcept
{
    if (port.unlock)
        port.unlock();
}

std::uint64_t micros() noexcept
{
    if (port.micros)
        return port.micros();
#if defined(_WIN32)
    LARGE_INTEGER now, frequency;
    QueryPerformanceCounter(&now);
    QueryPerformanceFrequency(&frequency);
    const auto t = static_cast<std::uint64_t>(now.QuadPart), f = static_cast<std::uint64_t>(frequency.QuadPart);
    return t / f * 1000000u + t % f * 1000000u / f;
#elif defined(SNAKEHEAD_GC_MINI_HOST)
    timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return static_cast<std::uint64_t>(ts.tv_sec) * 1000000u + static_cast<std::uint64_t>(ts.tv_nsec) / 1000u;
#else
    return 0;
#endif
}

/* The first block start at or after g (ngran when none). */
std::uint32_t next_start(std::uint32_t g) noexcept
{
    if (g >= A->ngran)
        return A->ngran;
    std::uint32_t w = g >> 5;
    std::uint32_t bits = A->start[w] & (0xffffffffu << (g & 31));
    while (bits == 0) {
        if (++w >= A->words)
            return A->ngran;
        bits = A->start[w];
    }
    return w * 32 + static_cast<std::uint32_t>(__builtin_ctz(bits));
}

/* The longest run of granules without a start that a mark has walked back over: from the block
 * start `from` to `to`. Many stale words may point into one large free block, whose bitmap each
 * would walk again. Only while marking, when no start changes. */
struct Walked {
    const Arena *arena = nullptr;
    std::uint32_t from = 0, to = 0;
};
Walked walked;
bool walks_kept = false;
constexpr std::uint32_t long_walk = 8;   /* words of the bitmap */

/* The last block start at or before g. */
std::uint32_t prev_start(std::uint32_t g) noexcept
{
    if (btest(A->start, g))
        return g;   /* (a reference to an object: most of them) */
    if (g <= walked.to && g > walked.from && walked.arena == A)
        return walked.from;
    const std::int32_t first = static_cast<std::int32_t>(g >> 5);
    std::int32_t w = first;
    std::uint32_t bits = A->start[w] & (0xffffffffu >> (31 - (g & 31)));
    while (bits == 0) {
        if (--w < 0)
            return 0; /* granule 0 always starts a block */
        bits = A->start[w];
    }
    const std::uint32_t s = static_cast<std::uint32_t>(w) * 32 + (31 - static_cast<std::uint32_t>(__builtin_clz(bits)));
    if (walks_kept && first - w >= static_cast<std::int32_t>(long_walk) && (walked.arena != A || g - s > walked.to - walked.from))
        walked = Walked{A, s, g};
    return s;
}

void free_push(std::uint32_t g, std::uint32_t n) noexcept
{
    auto *b = reinterpret_cast<FreeBlock *>(gptr(g));
    b->n = n;
    FreeBlock **list = n <= 16 ? &A->small_free[n] : &A->large_free;
    b->next = *list;
    *list = b;
#if defined(SNAKEHEAD_GC_MINI_HOST)
    if (n <= 16)
        A->small_sizes |= 1u << n;
#endif
    SNAKEHEAD_MINI_POISON(b, std::size_t{n} * gran);
}

void init_arena(void *mem, std::size_t bytes) noexcept
{
    auto *p = reinterpret_cast<std::uint8_t *>((reinterpret_cast<std::uintptr_t>(mem) + 7) & ~std::uintptr_t{7});
    bytes -= static_cast<std::size_t>(p - static_cast<std::uint8_t *>(mem));
    A->region_lo = p;
    A->region_hi = p + bytes;
    A->stack = reinterpret_cast<Object **>(p);
    p += mark_stack_cap * sizeof(Object *);
    bytes -= mark_stack_cap * sizeof(Object *);
    /* n granules: 8n bytes of blocks and 4n bits of bitmaps */
    std::uint32_t n = static_cast<std::uint32_t>((bytes * 2) / 17) & ~31u;
    A->words = n / 32;
    A->start = reinterpret_cast<std::uint32_t *>(p);
    A->alloc = A->start + A->words;
    A->mark = A->alloc + A->words;
    A->shifted = A->mark + A->words;
    p += std::size_t{A->words} * 16;
    p = reinterpret_cast<std::uint8_t *>((reinterpret_cast<std::uintptr_t>(p) + 15) & ~std::uintptr_t{15});
    while (p + std::size_t{n} * gran > A->region_hi)
        n -= 32;
    A->lo = p;
    A->ngran = n;
    A->hi = p + std::size_t{n} * gran;
#if defined(SNAKEHEAD_GC_MINI_HOST)
    if (mem != default_arena)   /* (static, so zero already: a large one's bitmaps, unwritten, take no pages and no time at the start) */
#endif
    std::memset(A->start, 0, std::size_t{A->words} * 16);
    bset(A->start, 0);
    free_push(0, n);
    A->free_bytes = std::size_t{n} * gran;
    fig.arena_bytes += A->free_bytes;
    fig.free_bytes += A->free_bytes;
    if (A->free_bytes > fig.largest_free)
        fig.largest_free = A->free_bytes;
    A->ready = true;
}

/* Another arena, over [mem, mem + bytes): false when there is no slot left or it is too small */
bool add_arena(void *mem, std::size_t bytes, bool large) noexcept
{
    if (narenas == max_arenas || bytes < 4096)
        return false;
    {
        InArena in(&arenas[narenas]);
        init_arena(mem, bytes);
        A->large = large;
        if (reinterpret_cast<std::uintptr_t>(A->lo) < arenas_lo)
            arenas_lo = reinterpret_cast<std::uintptr_t>(A->lo);
        if (reinterpret_cast<std::uintptr_t>(A->hi) > arenas_hi)
            arenas_hi = reinterpret_cast<std::uintptr_t>(A->hi);
    }
    narenas += 1;
    return true;
}

/* the region an arena needs for a block of n granules: its mark stack, the bitmaps, alignment */
std::size_t region_for(std::uint32_t n) noexcept
{
    return mark_stack_cap * sizeof(Object *) + (std::size_t{n} + 64) * gran * 17 / 16 + 64;
}

std::size_t total_free() noexcept
{
    std::size_t f = 0;
    for (std::uint32_t i = 0; i < narenas; i++)
        f += arenas[i].free_bytes;
    return f;
}

#if defined(SNAKEHEAD_GC_MINI_HOST)
/* SNAKEHEAD_GC_MINI_REPORT set: the figures on stderr at exit (tests) */
void report_at_exit() noexcept
{
    const mini::Figures f = mini::figures();
    // (%lu, not %zu or %llu: newlib-nano's printf, a board's, has neither)
    std::fprintf(stderr, "gc-mini: arena %lu, live %lu, free %lu, largest free %lu, scanned %lu, collections %lu (compacting %lu, longest %lu us), last pause %lu us, longest %lu us\n",
                 static_cast<unsigned long>(f.arena_bytes), static_cast<unsigned long>(f.live_bytes),
                 static_cast<unsigned long>(f.free_bytes), static_cast<unsigned long>(f.largest_free),
                 static_cast<unsigned long>(f.scanned_bytes), static_cast<unsigned long>(f.collections),
                 static_cast<unsigned long>(f.compactions), static_cast<unsigned long>(f.longest_compacting_pause_us),
                 static_cast<unsigned long>(f.last_pause_us), static_cast<unsigned long>(f.longest_pause_us));
#if defined(SNAKEHEAD_GC_MINI_MEASURE)
    std::fprintf(stderr, "gc-mini measure: peak live %lu\n", static_cast<unsigned long>(measured.peak_live));
#endif
}
#endif

void ensure_arena() noexcept
{
    if (narenas != 0)
        return;
    add_arena(default_arena, sizeof default_arena, false);
#if defined(SNAKEHEAD_GC_MINI_LARGE_ARENA)
    add_arena(default_large_arena, sizeof default_large_arena, true);
#endif
#if defined(SNAKEHEAD_GC_MINI_HOST)
    if (std::getenv("SNAKEHEAD_GC_MINI_REPORT") != nullptr)
        std::atexit([] { report_at_exit(); });
    if (const char *n = std::getenv("SNAKEHEAD_GC_MINI_STRESS"); n != nullptr)
        stress_every = std::strtoull(n, nullptr, 10);
    if (const char *m = std::getenv("SNAKEHEAD_GC_MINI_MOVE"); m != nullptr && *m != '\0' && *m != '0')
        move_stress = true;
#if defined(SNAKEHEAD_GC_FREEZE)
    /* SNAKEHEAD_GC_MINI_FREEZE_TEST=N (tests): a collection at every Nth safe point (ever fewer), checked by a whole one, and what it leaves frozen */
    if (const char *n = std::getenv("SNAKEHEAD_GC_MINI_FREEZE_TEST"); n != nullptr)
        freeze_test = std::strtoull(n, nullptr, 10);
#endif
#if defined(SNAKEHEAD_GC_MINI_STEPS)
    /* SNAKEHEAD_GC_MINI_STEPS_TEST=1 (tests): the test mode from the start: a step at every safe point, each mark checked */
    if (std::getenv("SNAKEHEAD_GC_MINI_STEPS_TEST") != nullptr)
        test_mode = true;
#endif
#endif
}

/* Take n granules from the free block at g of m granules: the rest goes back. */
std::uint8_t *carve(FreeBlock *b, std::uint32_t m, std::uint32_t n) noexcept
{
    const std::uint32_t g = gidx(b);
    if (m - n >= min_gran) {
        bset(A->start, g + n);
        free_push(g + n, m - n);
    }
    return reinterpret_cast<std::uint8_t *>(b);
}

/* A large block from the free block's end, the rest staying at its start: small blocks are
   carved from the starts and large ones from the ends, so that a small one made after a large
   one does not sit next to it and split the space the large one leaves when it dies (a 64 KiB
   list freed in a 128 KiB arena gave back a 64 KiB hole, not the whole arena). */
constexpr std::uint32_t large_gran = 1024 / gran;

std::uint8_t *carve_high(FreeBlock *b, std::uint32_t m, std::uint32_t n) noexcept
{
    const std::uint32_t g = gidx(b);
    if (m - n < min_gran)
        return reinterpret_cast<std::uint8_t *>(b);
    bset(A->start, g + (m - n));
    free_push(g, m - n);
    return gptr(g + (m - n));
}

std::uint8_t *take(std::uint32_t n) noexcept
{
    if (n <= 16) {
        if (FreeBlock *b = A->small_free[n]) {
            A->small_free[n] = b->next;
            return reinterpret_cast<std::uint8_t *>(b);
        }
#if defined(SNAKEHEAD_GC_MINI_HOST)
        /* (the sizes that have none are passed over at once) */
        while (const std::uint32_t sizes = A->small_sizes >> (n + min_gran)) {
            const std::uint32_t m = n + min_gran + static_cast<std::uint32_t>(__builtin_ctz(sizes));
#else
        for (std::uint32_t m = n + min_gran; m <= 16; m++) {
#endif
            if (FreeBlock *b = A->small_free[m]) {
                A->small_free[m] = b->next;
                return carve(b, m, n);
            }
#if defined(SNAKEHEAD_GC_MINI_HOST)
            A->small_sizes &= ~(1u << m);
#endif
        }
    }
    for (FreeBlock **pp = &A->large_free; *pp != nullptr; pp = &(*pp)->next) {
        FreeBlock *b = *pp;
        const std::uint32_t m = b->n;
        if (m == n || m >= n + min_gran) {
            *pp = b->next;
            return n >= large_gran ? carve_high(b, m, n) : carve(b, m, n);
        }
    }
    /* last, a block one granule too big, taken whole (its spare granule cannot be a block) */
    if (n + 1 <= 16) {
        if (FreeBlock *b = A->small_free[n + 1]) {
            A->small_free[n + 1] = b->next;
            return reinterpret_cast<std::uint8_t *>(b);
        }
    }
    for (FreeBlock **pp = &A->large_free; *pp != nullptr; pp = &(*pp)->next) {
        if ((*pp)->n == n + 1) {
            FreeBlock *b = *pp;
            *pp = b->next;
            return reinterpret_cast<std::uint8_t *>(b);
        }
    }
    return nullptr;
}

/* n granules from the arenas of the kind asked for (large: a large arena's, where there is
   one), then from the others; A is left on the arena they come from */
std::uint8_t *take_any(std::uint32_t n, bool large) noexcept
{
#if defined(SNAKEHEAD_GC_MINI_HOST)
    if (!large) {   /* (the first arena, where a small block nearly always is) */
        A = &arenas[0];
        if (std::uint8_t *p = take(n))
            return p;
    }
#endif
    for (int pass = 0; pass < 2; pass++) {
        for (std::uint32_t i = 0; i < narenas; i++) {
            if (arenas[i].large != (pass == 0 ? large : !large))
                continue;
            A = &arenas[i];
            if (std::uint8_t *p = take(n))
                return p;
        }
    }
    A = &arenas[0];
    return nullptr;
}

/* the free bytes of the arenas a compaction slides */
std::size_t movable_free() noexcept
{
    std::size_t f = 0;
    for (std::uint32_t i = 0; i < narenas; i++)
        if (!arenas[i].large)
            f += arenas[i].free_bytes;
    return f;
}

#if defined(SNAKEHEAD_GC_MINI_HOST_GROW)
/* A desktop's mini::Port::more when the port gives none: pages of the system's, which it gives as they
   are first written. Not the C heap's (mini_host_malloc.inc): its region has an end, and rounds a block up
   to a power of two. */
void *host_more(std::size_t at_least, bool, std::size_t *got) noexcept
{
#if defined(_WIN32)
    void *m = VirtualAlloc(nullptr, at_least, MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE);
#else
    void *m = mmap(nullptr, at_least, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    if (m == MAP_FAILED)
        m = nullptr;
#endif
    *got = m != nullptr ? at_least : 0;
    return m;
}
#endif

/* Another arena for a block of n granules, from the port's `more`: false when it gives none.
   As large as the arenas of its kind so far (so that their room doubles, and 16 arenas go far;
   a first large one, a quarter of the first arena), or as the block needs; half of that, and half
   again, where the port has no more so much. */
bool grow(std::uint32_t n, bool large) noexcept
{
    auto more = port.more;
#if defined(SNAKEHEAD_GC_MINI_HOST_GROW)
    if (more == nullptr)
        more = host_more;
#endif
    if (more == nullptr || narenas == max_arenas)
        return false;
    std::size_t want = 0;
    for (std::uint32_t i = 0; i < narenas; i++)
        if (arenas[i].large == large)
            want += static_cast<std::size_t>(arenas[i].region_hi - arenas[i].region_lo);
    if (want == 0)
        want = static_cast<std::size_t>(arenas[0].region_hi - arenas[0].region_lo) / 4;
    if (want < region_for(n))
        want = region_for(n);
    std::size_t got = 0;
    void *m = more(want, large, &got);
    while (m == nullptr && want > region_for(n)) {
        want /= 2;
        if (want < region_for(n))
            want = region_for(n);
        m = more(want, large, &got);
    }
    if (m == nullptr)
        return false;
    if (got < region_for(n) || !add_arena(m, got, large))
        return false;   /* (kept: the port gave it for good) */
    return true;
}

#if defined(SNAKEHEAD_GC_MINI_HOST_GROW)
/* On a desktop, after a collection: whether less than an eighth of the arenas for small objects is
   free. Then another arena is due: the next collection is near and as long as this one, and a
   compaction, which takes several times as long, would gain little. */
bool crowded() noexcept
{
    if (port.more != nullptr)
        return false;
    std::size_t free = 0, all = 0;
    for (std::uint32_t i = 0; i < narenas; i++)
        if (!arenas[i].large) {
            free += arenas[i].free_bytes;
            all += static_cast<std::size_t>(arenas[i].region_hi - arenas[i].region_lo);
        }
    return free < all / 8;
}
#elif defined(SNAKEHEAD_MCU)
/* On a board whose port has more memory: whether the last collection left less than a quarter free. With more the next one is
   further off, and an allocation is less likely to need a compaction. */
bool crowded() noexcept
{
    return port.more != nullptr && narenas != max_arenas && fig.arena_bytes - fig.live_bytes < fig.arena_bytes / 4;
}
#endif

/* -- marking ----------------------------------------------------------------- */

/* The allocated block that holds address p (at its start or inside), or ngran. */
std::uint32_t find_block(std::uintptr_t p) noexcept
{
    if (p < reinterpret_cast<std::uintptr_t>(A->lo) || p >= reinterpret_cast<std::uintptr_t>(A->hi))
        return A->ngran;
    const std::uint32_t s = prev_start(static_cast<std::uint32_t>((p - reinterpret_cast<std::uintptr_t>(A->lo)) / gran));
    return btest(A->alloc, s) ? s : A->ngran;
}

/* Pins (docs/design/moving_gc.md): which blocks a compaction leaves in place. A block is pinned
   by a root when a word of the RAM scanned conservatively points into it, by a slot when an
   untyped slot of a heap object does (mark_maybe, scan_block), and by a value when a trace marks
   a reference it does not give the field of (Tracer::mark), which a move could not update; a
   field (Tracer::edge) and the collector's own tables pin nothing.

   A block is at least two granules, and the bitmaps' bits are read only at a block's start, so
   the bits of its second granule are spare: mark's is the pin of this collection (cleared by the
   sweep). An object asked its identity is not pinned: its number is kept in `ids`, whose key a
   compaction forwards. */
enum class Source : std::uint8_t { root, slot, value, precise };
Source source = Source::root;
struct SourceScope {
    Source saved;
    explicit SourceScope(Source s) noexcept : saved(source) { source = s; }
    ~SourceScope() { source = saved; }
};
#define SNAKEHEAD_MINI_SOURCE(s) const SourceScope source_scope_(Source::s)

inline bool pinned(std::uint32_t s) noexcept { return btest(A->mark, s + 1); }

/* while a compaction updates the references: an untyped slot is not marked again */
bool updating = false;

#if defined(SNAKEHEAD_GC_MINI_MEASURE)
/* SNAKEHEAD_GC_MINI_MEASURE (a measurement): the pins by where they come from */
std::uint32_t pin_root[(SNAKEHEAD_GC_MINI_ARENA / gran + 31) / 32];
std::uint32_t pin_slot[(SNAKEHEAD_GC_MINI_ARENA / gran + 31) / 32];
std::uint32_t pin_value[(SNAKEHEAD_GC_MINI_ARENA / gran + 31) / 32];
#endif

inline void overflowed(Arena &a, [[maybe_unused]] std::uint32_t s) noexcept
{
    a.overflow = true;
#if defined(SNAKEHEAD_GC_MINI_STEPS)
    if (s < a.redo)
        a.redo = s;
#endif
}

void mark_word(std::uintptr_t p) noexcept
{
    Arena *const a = arena_of(p);
    if (a == nullptr)
        return;
    InArena in(a);
    const std::uint32_t s = find_block(p);
    if (s != A->ngran && source != Source::precise) {
        bset(A->mark, s + 1);
#if defined(SNAKEHEAD_GC_MINI_MEASURE)
        if (A == &arenas[0])   /* (measured in the first arena only) */
            bset(source == Source::root ? pin_root : source == Source::slot ? pin_slot : pin_value, s);
#endif
    }
    if (s == A->ngran || btest(A->mark, s))
        return;
    bset(A->mark, s);
    live_objects += 1;
    if (A->stack_n < mark_stack_cap)
        A->stack[A->stack_n++] = reinterpret_cast<Object *>(gptr(s));
    else
        overflowed(*A, s);
}

/* mark_word() of a field that refers to an object, where it is quick to say: in the first arena,
 * in the granule its block starts at (a header after a vtable is in the same one). It pins
 * nothing. False: mark_word() is to say. */
SNAKEHEAD_GC_INLINE bool mark_reference(std::uintptr_t p) noexcept
{
    Arena &a = arenas[0];
    if (p < reinterpret_cast<std::uintptr_t>(a.lo) || p >= reinterpret_cast<std::uintptr_t>(a.hi))
        return false;
    const std::uint32_t g = static_cast<std::uint32_t>((p - reinterpret_cast<std::uintptr_t>(a.lo)) / gran);
    const std::uint32_t w = g >> 5, bit = 1u << (g & 31);
    if ((a.alloc[w] & bit) == 0)   /* (set at a block's start alone) */
        return false;
    const std::uint32_t marks = a.mark[w];
    if ((marks & bit) != 0)
        return true;
    a.mark[w] = marks | bit;
    live_objects += 1;
    if (a.stack_n < mark_stack_cap)
        a.stack[a.stack_n++] = reinterpret_cast<Object *>(a.lo + std::size_t{g} * gran);
    else
        overflowed(a, g);
    return true;
}

Object *header_of(std::uint32_t s) noexcept
{
    std::uint8_t *cell = gptr(s);
    return reinterpret_cast<Object *>(btest(A->shifted, s) ? cell + header_after_vtable : cell);
}

SNAKEHEAD_GC_INLINE void trace_object(Object *o, Tracer &t) noexcept
{
    const Type *ty = o->type;
    if (ty == nullptr)
        return; /* a cell whose type is not written yet: zeroed, nothing in it */
    if (ty->trace != nullptr) {
        ty->trace(o, t);
    } else if (ty->trace_range != nullptr) {
        std::size_t from = 0;
        while (from != trace_done)
            from = ty->trace_range(o, t, from, ~std::uint64_t{0});
    }
}

/* The current arena's mark stack emptied (a trace may push onto any arena's). A long list goes on in pieces, with what each
   holds traced before the next: whole, one of more elements than the stack has room for overflowed it, after which every
   marked block is traced again. So do lists within lists, to a depth. */
void pop_all(Tracer &t) noexcept
{
    constexpr std::uint32_t depth = 6;
    struct Partway {
        Object *o;
        std::size_t next;      /* the element it goes on from */
        std::uint32_t before;  /* the stack's height below what it holds */
    } part[depth];
    std::uint32_t parts = 0, below = 0;
    for (;;) {
        Object *o = nullptr;
        std::size_t from = 0;
        while (A->stack_n > below) {
            o = header_of(gidx(A->stack[--A->stack_n]));
            if (o->type != nullptr && o->type->trace_range != nullptr && parts < depth)
                break;
            trace_object(o, t);
            o = nullptr;
        }
        if (o == nullptr) {
            if (parts == 0)
                return;
            o = part[--parts].o;
            from = part[parts].next;
            below = part[parts].before;
        }
        /* (half of the room: what a list in it holds has room as well) */
        const std::uint32_t before = A->stack_n;
        const std::size_t next = o->type->trace_range(o, t, from, (mark_stack_cap - before) / 2 + 1);
        if (next != trace_done) {
            part[parts++] = Partway{o, next, below};
            below = before;
        }
    }
}

#if defined(SNAKEHEAD_GC_MINI_STEPS)
std::size_t partial_next = 0;   /* the element to go on from in the object partway traced (State::partial) */
std::uint32_t restarts = 0;     /* ... how often it was begun anew in this mark */

/* A part of the object partway traced: `most` references of it */
void trace_partial(Tracer &t, std::uint64_t most) noexcept
{
    detail::State &s = detail::current->state;
    auto *const o = const_cast<Object *>(s.partial);
    partial_next = o->type->trace_range(o, t, partial_next, most);
    if (partial_next == trace_done)
        s.partial = nullptr;
}
#endif

void drain(Tracer &t) noexcept
{
    for (bool more = true; more;) {
        more = false;
#if defined(SNAKEHEAD_GC_MINI_STEPS)
        if (detail::current->state.partial != nullptr)
            trace_partial(t, ~std::uint64_t{0});
#endif
        for (std::uint32_t i = 0; i < narenas; i++) {
            InArena in(&arenas[i]);
            pop_all(t);
            if (!A->overflow)
                continue;
            /* the mark stack overflowed: trace every marked block again (by steps: from the first that had no room) */
            A->overflow = false;
#if defined(SNAKEHEAD_GC_MINI_STEPS)
            const std::uint32_t from = A->redo;
            A->redo = UINT32_MAX;
#else
            constexpr std::uint32_t from = 0;
#endif
            for (std::uint32_t g = from; g < A->ngran; g = next_start(g + 1)) {
                if (btest(A->alloc, g) && btest(A->mark, g)) {
                    A->stack[A->stack_n++] = reinterpret_cast<Object *>(gptr(g));   /* (it is empty) */
                    pop_all(t);
                }
            }
        }
        for (std::uint32_t i = 0; i < narenas; i++)
            if (arenas[i].stack_n > 0 || arenas[i].overflow)
                more = true;
    }
}

std::size_t scanned = 0;
const void *excluded_lo = nullptr, *excluded_hi = nullptr;   /* exclude_range */
bool roots_known = false;                                    /* set_roots_known */

void scan_range(const void *lo, const void *hi) noexcept
{
    auto a = (reinterpret_cast<std::uintptr_t>(lo) + sizeof(void *) - 1) & ~std::uintptr_t{sizeof(void *) - 1};
    auto e = reinterpret_cast<std::uintptr_t>(hi);
    /* an arena is never a root, nor the range a root tracer traces itself, nor the collector's
       own state (an arena's lo would pin its first block for good) */
    const void *left_out[max_arenas + 2][2] = {{excluded_lo, excluded_hi}, {&arena_set, &arena_set + 1}};
    for (std::uint32_t i = 0; i < narenas; i++) {
        left_out[i + 2][0] = arenas[i].region_lo;
        left_out[i + 2][1] = arenas[i].region_hi;
    }
    for (std::uint32_t k = 0; k < narenas + 2; k++) {
        const auto &x = left_out[k];
        const auto rlo = reinterpret_cast<std::uintptr_t>(x[0]), rhi = reinterpret_cast<std::uintptr_t>(x[1]);
        if (rlo < rhi && a < rhi && e > rlo) {
            if (a < rlo)
                scan_range(reinterpret_cast<const void *>(a), reinterpret_cast<const void *>(rlo));
            if (e > rhi)
                scan_range(reinterpret_cast<const void *>(rhi), reinterpret_cast<const void *>(e));
            return;
        }
    }
    if (e > a)
        scanned += static_cast<std::size_t>(e - a);
    /* most words are no address of an arena's: told here, without a call. (Read as an aligned word:
       an ARMv4 or MIPS core has no other load for a memcpy of one than byte by byte.) */
    using Word [[gnu::may_alias]] = std::uintptr_t;
    const std::uintptr_t low = arenas_lo, span = arenas_hi - low;
    for (; a + sizeof(void *) <= e; a += sizeof(void *)) {
        const std::uintptr_t w = *reinterpret_cast<const Word *>(a);
        if (w - low < span)
            mark_word(w);
    }
}

void add_range(const void *lo, const void *hi) noexcept
{
    if (lo < hi)
        scan_range(lo, hi);
}

#if defined(__linux__)
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wreserved-identifier"   // (the linker's names)
extern "C" char __data_start[];  // NOLINT (the linker's)
extern "C" char _end[];          // NOLINT
#pragma clang diagnostic pop
#endif

/* The host's own ranges: the program's data and bss, and the calling thread's
 * stack from here up. (On a microcontroller the port's add_ranges gives them.) */
__attribute__((noinline)) void scan_host_ranges(const void *sp) noexcept
{
#if defined(__linux__)
    if (port.add_ranges == nullptr) {
#if defined(SNAKEHEAD_GC_MINI_HOST_MALLOC) && !defined(SNAKEHEAD_GC_MINI_STATIC_REGION)
        const void *mlo, *mhi, *mend;
        hostmalloc::used(&mlo, &mhi, &mend);
        add_range(__data_start, _end);
        add_range(mlo, mhi);
#elif defined(SNAKEHEAD_GC_MINI_HOST_MALLOC)
        /* the C heap's region only as far as it is used */
        const void *mlo, *mhi, *mend;
        hostmalloc::used(&mlo, &mhi, &mend);
        add_range(__data_start, mlo);
        add_range(mlo, mhi);
        add_range(mend, _end);
#else
        add_range(__data_start, _end);
#endif
    }
    pthread_attr_t attr;
    void *base = nullptr;
    std::size_t size = 0;
    if (pthread_getattr_np(pthread_self(), &attr) == 0) {
        pthread_attr_getstack(&attr, &base, &size);
        pthread_attr_destroy(&attr);
        add_range(sp, static_cast<std::uint8_t *>(base) + size);
    }
#elif defined(SNAKEHEAD_GC_MINI_HOST)
    if (port.add_ranges == nullptr) {
#if defined(SNAKEHEAD_GC_MINI_HOST_MALLOC)
        const void *mlo, *mhi, *mend;
        hostmalloc::used(&mlo, &mhi, &mend);
        add_range(mlo, mhi);
#endif
#if defined(_WIN32)
        /* the executable's writable sections, from its header */
        const auto *image = reinterpret_cast<const std::uint8_t *>(GetModuleHandleW(nullptr));
        const auto *nt = reinterpret_cast<const IMAGE_NT_HEADERS *>(image + reinterpret_cast<const IMAGE_DOS_HEADER *>(image)->e_lfanew);
        const IMAGE_SECTION_HEADER *s = IMAGE_FIRST_SECTION(nt);
        for (unsigned i = 0; i < nt->FileHeader.NumberOfSections; i++)
            if ((s[i].Characteristics & IMAGE_SCN_MEM_WRITE) != 0)
                add_range(image + s[i].VirtualAddress, image + s[i].VirtualAddress + s[i].Misc.VirtualSize);
#else
        /* the executable's __DATA (its data and bss) */
        unsigned long size = 0;
        if (const std::uint8_t *data = getsegmentdata(&_mh_execute_header, "__DATA", &size); data != nullptr)
            add_range(data, data + size);
#endif
    }
#if defined(_WIN32)
    ULONG_PTR low = 0, high = 0;
    GetCurrentThreadStackLimits(&low, &high);
    add_range(sp, reinterpret_cast<const void *>(high));
#else
    add_range(sp, pthread_get_stackaddr_np(pthread_self()));   /* (the stack's high end) */
#endif
#else
    (void)sp;
#endif
}

/* granules [a, b) of bm set or cleared, a word at a time */
void set_range(std::uint32_t *bm, std::uint32_t a, std::uint32_t b, bool on) noexcept
{
    /* the whole words between at once (a free tail's are most of the arena's) */
    const std::uint32_t first = (a + 31) >> 5, last = b >> 5;
    if (last > first + 1) {
        std::memset(bm + first, on ? 0xff : 0, std::size_t{last - first} * sizeof(std::uint32_t));
        set_range(bm, a, first << 5, on);
        a = last << 5;
    }
    while (a < b) {
        const std::uint32_t w = a >> 5, lo = a & 31;
        const std::uint32_t n = b - a < 32 - lo ? b - a : 32 - lo;
        const std::uint32_t m = (n == 32 ? ~0u : ((1u << n) - 1u)) << lo;
        bm[w] = on ? bm[w] | m : bm[w] & ~m;
        a += n;
    }
}

/* The first block at or after g that this collection marked (ngran: none). The marks are read a word at
   a time, so the dead between two live blocks cost by the memory they lie in, not each. (A pin is a
   mark at no block's start.) */
std::uint32_t next_live(std::uint32_t g) noexcept
{
    if (g >= A->ngran)
        return A->ngran;
    const std::uint32_t *const mark = A->mark;
    std::uint32_t w = g >> 5;
    std::uint32_t bits = mark[w] & (0xffffffffu << (g & 31)) & A->start[w] & A->alloc[w];
    while (bits == 0) {
        if (++w >= A->words)
            return A->ngran;
        bits = mark[w];
        if (bits != 0)
            bits &= A->start[w] & A->alloc[w];
    }
    return w * 32 + static_cast<std::uint32_t>(__builtin_ctz(bits));
}

/* The first block at or after g that it did not mark, free or dead (ngran: none), as next_live. */
std::uint32_t next_dead(std::uint32_t g) noexcept
{
    if (g >= A->ngran)
        return A->ngran;
    const std::uint32_t *const start = A->start;
    std::uint32_t w = g >> 5;
    std::uint32_t bits = start[w] & ~(A->mark[w] & A->alloc[w]) & (0xffffffffu << (g & 31));
    while (bits == 0) {
        if (++w >= A->words)
            return A->ngran;
        bits = start[w];
        if (bits != 0)
            bits &= ~(A->mark[w] & A->alloc[w]);
    }
    return w * 32 + static_cast<std::uint32_t>(__builtin_ctz(bits));
}

/* the current arena swept: its live, free and largest free bytes added to the sums */
void sweep_arena(std::size_t &live, std::size_t &free_all, std::size_t &largest) noexcept
{
    for (auto &l : A->small_free)
        l = nullptr;
    A->large_free = nullptr;
#if defined(SNAKEHEAD_GC_MINI_HOST)
    A->small_sizes = 0;
#endif
    std::size_t free_b = 0;
    for (std::uint32_t g = 0;;) {
        const std::uint32_t first = next_dead(g);
        if (first == A->ngran)
            break;
        /* the free and dead blocks up to the next live one become one free block */
        g = next_live(first);
        const std::size_t bytes = std::size_t{g - first} * gran;
        set_range(A->start, first + 1, g, false);
        set_range(A->alloc, first, g, false);
        set_range(A->shifted, first, g, false);
#if defined(SNAKEHEAD_GC_POISON) || defined(SNAKEHEAD_GC_DEBUG) || defined(SNAKEHEAD_DEBUG)
        std::memset(gptr(first), 0xdb, bytes);
#endif
        free_push(first, g - first);
        free_b += bytes;
        if (bytes > largest)
            largest = bytes;
    }
    std::memset(A->mark, 0, std::size_t{A->words} * sizeof(std::uint32_t));   /* (and this collection's pins) */
    A->free_bytes = free_b;
    free_all += free_b;
    live += std::size_t{A->ngran} * gran - free_b;
}

void sweep() noexcept
{
    std::size_t live = 0, free_b = 0, largest = 0;
    for (std::uint32_t i = 0; i < narenas; i++) {
        InArena in(&arenas[i]);
        sweep_arena(live, free_b, largest);
    }
    fig.live_bytes = live;
    fig.free_bytes = free_b;
    fig.largest_free = largest;
}

/* -- compaction (docs/design/moving_gc.md) ----------------------------------- */

/* Between the mark and the sweep, every live block that is not pinned slides down, in address
   order, to the cursor; a pinned block stays and moves the cursor past itself. Each block only
   moves down, and never over a pinned one, which lies at or after its end.

   The forwarding addresses need no word in the objects. While the compaction runs, alloc has a
   bit for every granule of a block that moves (its start's only, elsewhere, as always), and a
   table in the mark stack (free then) has one entry a chunk of 2^chunk_shift granules: where a
   moving block's granule at the chunk's start would go. A block's destination is that plus the
   moving granules of its chunk before it, a popcount; in a chunk where a pinned block starts,
   the count starts again at the last pinned block's end before it. */
constexpr std::uint32_t chunk_has_pin = 0x80000000u;

inline bool live_at(std::uint32_t g) noexcept { return btest(A->alloc, g) && btest(A->mark, g); }

/* the set bits of bm in granules [a, b) */
std::uint32_t count_bits(const std::uint32_t *bm, std::uint32_t a, std::uint32_t b) noexcept
{
    std::uint32_t n = 0;
    while (a < b) {
        const std::uint32_t w = a >> 5, lo = a & 31;
        const std::uint32_t hi = (b - (a - lo)) >= 32 ? 32 : b - (a - lo);
        std::uint32_t bits = bm[w] >> lo;
        if (hi - lo < 32)
            bits &= (1u << (hi - lo)) - 1u;
        n += static_cast<std::uint32_t>(__builtin_popcount(bits));
        a += hi - lo;
    }
    return n;
}

/* the granule the live block at s goes to */
std::uint32_t destination(std::uint32_t s) noexcept
{
    if (pinned(s))
        return s;
    const std::uint32_t c = s >> A->chunk_shift, cs = c << A->chunk_shift;
    std::uint32_t base = A->cursor_at[c], from = cs;
    if (base & chunk_has_pin) {
        base &= ~chunk_has_pin;
        for (std::uint32_t g = next_start(cs); g < s;) {
            const std::uint32_t end = next_start(g + 1);
            if (live_at(g) && pinned(g)) {
                base = end;
                from = end;
            }
            g = end;
        }
    }
    return base + count_bits(A->alloc, from, s);
}

/* where p (a pointer to a live block's object, or into it) is once its block has moved */
std::uintptr_t forward(std::uintptr_t p) noexcept
{
    Arena *const a = arena_of(p);
    if (a == nullptr || !a->moving)
        return p;
    InArena in(a);
    const std::uint32_t s = find_block(p);
    if (s == A->ngran || !btest(A->mark, s))
        return p;
    return p - std::uintptr_t{s - destination(s)} * gran;
}

/* Whether any block moves; if so, the table and the bits destination() reads (a dead block's
   alloc bit cleared: the sweep would). */
bool plan_moves() noexcept
{
    bool moves = false;
    std::uint32_t cur = 0;
    for (std::uint32_t g = 0; g < A->ngran && !moves;) {
        const std::uint32_t end = next_start(g + 1);
        if (live_at(g)) {
            if (pinned(g)) {
                cur = end;
            } else {
                moves = cur != g;
                cur += end - g;
            }
        }
        g = end;
    }
    if (!moves)
        return false;
    const std::size_t cap = mark_stack_cap * sizeof(Object *) / sizeof(std::uint32_t);
    A->chunk_shift = 6;
    while ((std::size_t{A->ngran} >> A->chunk_shift) + 1 > cap)
        A->chunk_shift += 1;
    A->cursor_at = reinterpret_cast<std::uint32_t *>(A->stack);
    const std::uint32_t nchunks = ((A->ngran - 1) >> A->chunk_shift) + 1;
    std::uint32_t next_chunk = 0, moving_end = 0;
    cur = 0;
    for (std::uint32_t g = 0; g < A->ngran;) {
        const std::uint32_t end = next_start(g + 1);
        for (; next_chunk < nchunks && (next_chunk << A->chunk_shift) <= g; next_chunk++) {
            /* a moving block across the chunk's start counts its granules in the chunk */
            const std::uint32_t cs = next_chunk << A->chunk_shift;
            A->cursor_at[next_chunk] = cur - (moving_end > cs ? moving_end - cs : 0);
        }
        if (live_at(g)) {
            if (pinned(g)) {
                A->cursor_at[g >> A->chunk_shift] |= chunk_has_pin;
                cur = end;
            } else {
                set_range(A->alloc, g + 1, end, true);
                cur += end - g;
                moving_end = end;
            }
        } else if (btest(A->alloc, g)) {
            bclr(A->alloc, g);
        }
        g = end;
    }
    for (; next_chunk < nchunks; next_chunk++) {
        const std::uint32_t cs = next_chunk << A->chunk_shift;
        A->cursor_at[next_chunk] = cur - (moving_end > cs ? moving_end - cs : 0);
    }
    return true;
}

/* Every reference the collector knows the place of, rewritten with forward(): the fields of
   the live objects (their traces' edge()), the roots' and the collector's own tables. The
   objects are still where they were, so a trace reads its own elements before it changes the
   pointer it reads them through (HeapVec::trace_buffer). */
void update_references() noexcept
{
    updating = true;
    Tracer t(*detail::current, Tracer::Mode::update, nullptr);
    for (std::uint32_t i = 0; i < narenas; i++) {
        InArena in(&arenas[i]);
        for (std::uint32_t g = 0; g < A->ngran; g = next_start(g + 1))
            if (live_at(g))
                trace_object(header_of(g), t);
    }
    for (Root *r = roots; r != nullptr; r = r->next)
        if (r->trace_root != nullptr)
            r->trace_root(r, t);
    for (std::size_t i = 0; i < ntracers; i++)
        tracers[i].fn(t, tracers[i].data);
    HiddenTable *const tables[] = {&kept, &finalizable, &rescans};
    for (HiddenTable *h : tables)
        for (std::size_t i = 0; i < h->n; i++)
            h->v[i] = ~forward(~h->v[i]);
    for (std::size_t i = 0; i < ids.n; i++)
        ids.v[i].hidden = ~forward(~ids.v[i].hidden);
    ids.stale = true;
    updating = false;
}

/* granules [a, b) in all four bitmaps cleared */
void clear_bits(std::uint32_t a, std::uint32_t b) noexcept
{
    set_range(A->start, a, b, false);
    set_range(A->alloc, a, b, false);
    set_range(A->mark, a, b, false);
    set_range(A->shifted, a, b, false);
}

/* [a, b) left free by the slide: one free block for the sweep. A gap is the size of the dead
   and free blocks slid over, each at least two granules, so it is never one granule. */
void gap(std::uint32_t a, std::uint32_t b) noexcept
{
    if (a >= b)
        return;
    clear_bits(a, b);
    if (b - a >= min_gran)
        bset(A->start, a);
#if defined(SNAKEHEAD_GC_MINI_HOST)
    if (move_stress) {
        const std::uint32_t poison_end = b == A->ngran && A->dirty_end < b ? (A->dirty_end > a ? A->dirty_end : a) : b;
        std::memset(gptr(a), 0xdb, std::size_t{poison_end - a} * gran);
        if (b == A->ngran)
            A->dirty_end = a;
    }
#endif
}

void move_blocks() noexcept
{
    std::uint32_t cur = 0;
    for (std::uint32_t g = 0; g < A->ngran;) {
        const std::uint32_t end = next_start(g + 1);
        if (live_at(g)) {
            if (pinned(g)) {
                gap(cur, g);
                cur = end;
            } else {
                const std::uint32_t n = end - g;
                set_range(A->alloc, g + 1, end, false);   /* (destination()'s bits) */
                if (cur != g) {
                    const bool shifted = btest(A->shifted, g);
                    std::memmove(gptr(cur), gptr(g), std::size_t{n} * gran);
                    clear_bits(cur, end);
                    bset(A->start, cur);
                    bset(A->alloc, cur);
                    bset(A->mark, cur);
                    if (shifted)
                        bset(A->shifted, cur);
                }
                cur += n;
            }
        }
        g = end;
    }
    gap(cur, A->ngran);
}

std::uint64_t compactions = 0, longest_compacting_us = 0;

/* Whether a block may move: not on a desktop whose C heap is the system's (built with
   SNAKEHEAD_GC_MINI_NO_HOST_MALLOC, and no port naming the ranges). Its heap is not scanned (part
   of it is mmap()ed, nowhere a range could name), so a reference only it holds would not be
   updated; the collection then only sweeps. An object that only that heap holds is not kept
   alive either: the build is for programs whose references into the arena lie in data, bss,
   the stacks and the arena itself. */
bool may_move() noexcept
{
#if defined(SNAKEHEAD_GC_MINI_HOST) && !defined(SNAKEHEAD_GC_MINI_HOST_MALLOC)
    return port.add_ranges != nullptr;
#else
    return true;
#endif
}

/* Every arena but a large one slid, each on its own; the references updated once for all */
void compact() noexcept
{
    if (!may_move())
        return;
    bool any = false;
    for (std::uint32_t i = 0; i < narenas; i++) {
        InArena in(&arenas[i]);
        A->moving = !A->large && plan_moves();
        any = any || A->moving;
    }
    if (!any)
        return;
    update_references();
    for (std::uint32_t i = 0; i < narenas; i++) {
        InArena in(&arenas[i]);
        if (!A->moving)
            continue;
        move_blocks();
        std::memset(A->stack, 0, mark_stack_cap * sizeof(Object *));
        A->moving = false;
    }
    compactions += 1;
}

#if defined(SNAKEHEAD_GC_MINI_MEASURE)
/* What a sliding compaction (every movable live block slid down in address order, over the
   pinned ones) would leave as the largest free block, with the given pins */
std::size_t largest_after_slide(bool slots_pin, std::size_t *pinned_bytes, std::size_t *by_values = nullptr) noexcept
{
    std::size_t largest = 0, pinned = 0;
    std::uint32_t cursor = 0;
    for (std::uint32_t g = 0; g < A->ngran;) {
        const std::uint32_t end = next_start(g + 1);
        if (btest(A->alloc, g) && btest(A->mark, g)) {
            if (by_values != nullptr && btest(pin_value, g) && !btest(pin_root, g) && !btest(pin_slot, g))
                *by_values += std::size_t{end - g} * gran;
            if (btest(pin_root, g) || (slots_pin && (btest(pin_slot, g) || btest(pin_value, g)))) {
                pinned += std::size_t{end - g} * gran;
                if (std::size_t{g - cursor} * gran > largest)
                    largest = std::size_t{g - cursor} * gran;
                cursor = end;
            } else {
                cursor += end - g;
            }
        }
        g = end;
    }
    if (std::size_t{A->ngran - cursor} * gran > largest)
        largest = std::size_t{A->ngran - cursor} * gran;
    *pinned_bytes = pinned;
    return largest;
}

void measure_moves() noexcept
{
    mini::Measure &m = measured;
    m.pinned_by_values = 0;
    m.largest_after_slide = largest_after_slide(true, &m.pinned_bytes, &m.pinned_by_values);
    m.largest_after_slide_roots = largest_after_slide(false, &m.pinned_by_roots);
    std::memset(pin_root, 0, sizeof pin_root);
    std::memset(pin_slot, 0, sizeof pin_slot);
    std::memset(pin_value, 0, sizeof pin_value);
}
#endif

/* whether p is in a block this collection marked */
bool marked(std::uintptr_t p) noexcept
{
    Arena *const a = arena_of(p);
    if (a == nullptr)
        return false;
    InArena in(a);
    const std::uint32_t s = find_block(p);
    return s != A->ngran && btest(A->mark, s);
}

/* whether p is in an allocated block of some arena */
bool in_block(std::uintptr_t p) noexcept
{
    Arena *const a = arena_of(p);
    if (a == nullptr)
        return false;
    InArena in(a);
    return find_block(p) != A->ngran;
}

#if defined(SNAKEHEAD_GC_MINI_STEPS)
std::uint64_t work_done = 0, work_last = 0;   /* of this mark so far, and of the last whole one */
void begin_sweep() noexcept;
/* A step's part of the work: the references traced and the objects popped, and the free runs made. Together with
   the arenas' size it decides how long a step is. */
#ifndef SNAKEHEAD_GC_MINI_STEP_WORK
#define SNAKEHEAD_GC_MINI_STEP_WORK 48
#endif
#ifndef SNAKEHEAD_GC_MINI_STEP_RUNS
#define SNAKEHEAD_GC_MINI_STEP_RUNS 12
#endif
#endif

#if defined(SNAKEHEAD_GC_MINI_STEPS) || defined(SNAKEHEAD_GC_FREEZE)
void verify_mark(Tracer &t, const void *sp) noexcept;
#endif

#if defined(SNAKEHEAD_GC_FREEZE)
/* -- frozen blocks (docs/design/freeze.md) ------------------------------------------------------------------

   A block's second granule has its bit of `shifted` to spare: set, the block is frozen and refers to frozen ones alone. One that a
   store changed (gc::changed) is in `remembered` instead, and traced. Both are marked as a mark begins, and pinned. */

inline bool frozen_whole(std::uint32_t s) noexcept { return btest(A->shifted, s + 1); }

/* The allocated block of the current arena that p is in: mostly p is its start, or not far from it (a list in its object) */
inline std::uint32_t block_near(std::uintptr_t p) noexcept
{
    std::uint32_t g = static_cast<std::uint32_t>((p - reinterpret_cast<std::uintptr_t>(A->lo)) / gran);
    for (std::uint32_t k = 0; k < 4; k++, g--) {
        if (btest(A->start, g))
            return btest(A->alloc, g) ? g : A->ngran;
        if (g == 0)
            break;
    }
    return find_block(p);
}

/* p's block is marked; whether it is not frozen, or changed since */
bool reach(std::uintptr_t p) noexcept
{
    Arena &first = arenas[0];
    if (p >= reinterpret_cast<std::uintptr_t>(first.lo) && p < reinterpret_cast<std::uintptr_t>(first.hi)) {
        const std::uint32_t g = static_cast<std::uint32_t>((p - reinterpret_cast<std::uintptr_t>(first.lo)) / gran);
        if (btest(first.start, g)) {
            if (btest(first.shifted, g + 1))
                return false;
            if (btest(first.mark, g) && btest(first.mark, g + 1))
                return true;
        }
    }
    Arena *const a = arena_of(p);
    if (a == nullptr)
        return false;
    InArena in(a);
    const std::uint32_t s = block_near(p);
    if (s == A->ngran || frozen_whole(s))
        return false;
    bset(A->mark, s + 1);   /* (pinned: whether p is a field, which a move could rewrite, is not known here) */
    if (!btest(A->mark, s)) {
        bset(A->mark, s);
        live_objects += 1;
        if (A->stack_n < mark_stack_cap)
            A->stack[A->stack_n++] = reinterpret_cast<Object *>(gptr(s));
        else
            overflowed(*A, s);
    }
    return true;
}

/* The frozen blocks marked, and what the changed ones hold; one that no longer refers to a block that is not frozen is as the others */
void mark_frozen(Tracer &t) noexcept
{
    if (!detail::any_frozen)
        return;
    for (std::uint32_t i = 0; i < narenas; i++) {
        InArena in(&arenas[i]);
        for (std::uint32_t w = 0; w < A->words; w++) {
            const std::uint32_t second = A->shifted[w] & ~A->start[w];
            if (second == 0)
                continue;
            A->mark[w] |= second | second >> 1;
            if ((second & 1) != 0)
                A->mark[w - 1] |= 1u << 31;
            live_objects += static_cast<std::uint32_t>(__builtin_popcount(second));
        }
    }
    const auto block_of = [](Object *o) {
        A = arena_of(reinterpret_cast<std::uintptr_t>(o));
        return block_near(reinterpret_cast<std::uintptr_t>(o));
    };
    const InArena in(A);
    for (std::size_t i = 0; i < remembered.n; i++) {
        const std::uint32_t s = block_of(remembered.at(i));
        bset(A->mark, s);
        bset(A->mark, s + 1);
        live_objects += 1;
    }
    std::size_t left = 0;
    for (std::size_t i = 0; i < remembered.n; i++) {
        Object *const o = remembered.at(i);
        bool young = false;
        Tracer v(+[](const Object *x, void *seen) noexcept {
            if (reach(reinterpret_cast<std::uintptr_t>(x)))
                *static_cast<bool *>(seen) = true;
        }, &young);
        if (o->type != nullptr && o->type->trace_range != nullptr) {
            for (std::size_t from = 0; from != trace_done;) {
                from = o->type->trace_range(o, v, from, mark_stack_cap / 2);
                for (std::uint32_t k = 0; k < narenas; k++) {
                    InArena each(&arenas[k]);
                    pop_all(t);
                }
            }
        } else {
            trace_object(o, v);
        }
        for (std::uint32_t k = 0; k < narenas; k++)   /* (else what they hold overflows the stack) */
            if (arenas[k].stack_n > mark_stack_cap / 2) {
                InArena each(&arenas[k]);
                pop_all(t);
            }
        if (young) {
            remembered.v[left++] = remembered.v[i];
        } else {
            const std::uint32_t s = block_of(o);
            bset(A->shifted, s + 1);
        }
    }
    remembered.n = left;
    /* what changes without the barrier: a generator's frame */
    for (std::size_t i = 0; i < rescans.n; i++)
        if (Object *const o = rescans.at(i); marked(reinterpret_cast<std::uintptr_t>(o)))
            trace_object(o, t);
}

void thaw() noexcept
{
    for (std::uint32_t i = 0; i < narenas; i++)
        for (std::uint32_t w = 0; w < arenas[i].words; w++)
            arenas[i].shifted[w] &= arenas[i].start[w];
    remembered.n = 0;
    detail::any_frozen = false;
}
#endif

/* [by_steps] the mark was made by steps: what is left of it is its end, and the sweep is by steps too */
void mark_and_sweep(const void *sp, bool compacting, [[maybe_unused]] bool by_steps = false) noexcept
{
    Tracer t(*detail::current, Tracer::Mode::mark, nullptr);
    for (std::uint32_t i = 0; i < narenas; i++)   /* (a compaction moves blocks into free ones; the sweep makes the free list again) */
        SNAKEHEAD_MINI_UNPOISON(arenas[i].region_lo, static_cast<std::size_t>(arenas[i].region_hi - arenas[i].region_lo));
    scanned = 0;
#if defined(SNAKEHEAD_GC_MINI_STEPS)
    /* a mark under way is ended here: the blocks that it marked stay so, and those whose references change without the
       barrier (a generator's frame) are traced again */
    const bool fresh = !detail::current->state.marking;
    if (fresh)
        live_objects = 0;
    else
        for (std::size_t i = 0; i < rescans.n; i++)
            if (Object *const o = rescans.at(i); marked(reinterpret_cast<std::uintptr_t>(o)))
                trace_object(o, t);
#else
    live_objects = 0;
#endif
    walks_kept = true;
#if defined(SNAKEHEAD_GC_FREEZE)
#if defined(SNAKEHEAD_GC_MINI_STEPS)
    if (fresh)
#endif
        mark_frozen(t);
#endif
    /* roots: objects handed over and not taken yet, Roots, root tracers, then RAM */
    for (std::size_t i = 0; i < kept.n; i++) {
        SNAKEHEAD_MINI_SOURCE(precise);   /* the collector's own table */
        mark_word(reinterpret_cast<std::uintptr_t>(kept.at(i)));
    }
    for (Root *r = roots; r != nullptr; r = r->next)
        if (r->trace_root != nullptr)
            r->trace_root(r, t);
    for (std::size_t i = 0; i < ntracers; i++)
        tracers[i].fn(t, tracers[i].data);
    drain(t);
    if (!roots_known || compacting || move_stress || port.stop_world != nullptr) {
        if (port.add_ranges != nullptr)
            port.add_ranges(&add_range);
        scan_host_ranges(sp);
        drain(t);
    }
    walks_kept = false;
    walked = Walked{};
#if defined(SNAKEHEAD_GC_MINI_STEPS)
    detail::current->state.marking = false;
    if (fresh)
        work_last = t.marks() + live_objects;   /* (what the next one by steps has to expect) */
    else if (test_mode)
        verify_mark(t, sp);
#endif
#if defined(SNAKEHEAD_GC_FREEZE)
    if (freeze_test != 0)
        verify_mark(t, sp);
#endif
    /* objects whose type keeps them, unreached: handed over (Type::keep) */
    for (std::size_t i = 0; i < rescans.n; i++) {
        Object *o = rescans.at(i);
        if (!in_block(reinterpret_cast<std::uintptr_t>(o)) || marked(reinterpret_cast<std::uintptr_t>(o)) || o->type == nullptr || o->type->keep == nullptr || !o->type->keep(o))
            continue;
        mark_word(reinterpret_cast<std::uintptr_t>(o));
        drain(t);
        kept.push(o);
    }
    /* the finalizers of the unreached, then the tables cleared of them */
    detail::current->state.in_finalizer = true;
    for (std::size_t i = 0; i < finalizable.n;) {
        Object *o = finalizable.at(i);
        if (marked(reinterpret_cast<std::uintptr_t>(o))) {
            i++;
            continue;
        }
        if (o->type != nullptr && o->type->finalize != nullptr)
            o->type->finalize(o);
        finalizable.remove_at(i);
    }
    detail::current->state.in_finalizer = false;
    for (std::size_t i = 0; i < rescans.n;) {
        if (marked(reinterpret_cast<std::uintptr_t>(rescans.at(i))))
            i++;
        else
            rescans.remove_at(i);
    }
    /* the identity numbers of the unreached */
    std::size_t live_ids = 0;
    for (std::size_t i = 0; i < ids.n; i++) {
        if (marked(~ids.v[i].hidden))
            ids.v[live_ids++] = ids.v[i];
    }
    ids.stale |= ids.n != live_ids;
    ids.n = live_ids;
#if defined(SNAKEHEAD_GC_MINI_MEASURE)
    {
        InArena in(&arenas[0]);
        measure_moves();
    }
#endif
    if (compacting || move_stress)
        compact();
#if defined(SNAKEHEAD_GC_MINI_STEPS)
    if (by_steps)
        begin_sweep();
    else
#endif
    sweep();
    fig.scanned_bytes = scanned;
#if defined(SNAKEHEAD_GC_MINI_MEASURE)
    if (fig.live_bytes > measured.peak_live)
        measured.peak_live = fig.live_bytes;
#endif
}

/* Registers spilled into this frame, which stays under way while the stack is
 * scanned from below it. */
__attribute__((noinline)) void collect_spilled(bool compacting, bool by_steps = false) noexcept
{
    std::jmp_buf regs;
#if defined(__GNUC__)
    __builtin_unwind_init();
#endif
    setjmp(regs);
    volatile std::uintptr_t keep = reinterpret_cast<std::uintptr_t>(&regs);
    mark_and_sweep(const_cast<std::uintptr_t *>(&keep), compacting, by_steps);
}

/* What has to be allocated since the last collection before a step collects: a quarter of the
 * arenas, or as much as is live. */
std::uint64_t step_at() noexcept
{
    const std::uint64_t quarter = fig.arena_bytes / 4;
    const std::uint64_t at = fig.live_bytes > quarter ? fig.live_bytes : quarter;
    return at;
}

#if defined(SNAKEHEAD_GC_MINI_STEPS)
/* -- by steps (docs/design/mini-steps.md) ------------------------------------------------------------------ */

std::uint64_t step_bytes = 256;               /* what is allocated between two steps (pace) */
std::uint64_t next_step_at = 0;               /* since_mark's value at which the next step is due */
std::uint32_t runs_done = 0, runs_last = 256;     /* the free runs that this sweep has made, and the last whole one */
std::uint32_t sweep_arena_at = 0, sweep_at = 0;   /* the arena and the granule the sweep has come to */

/* `most` units of the mark's work; true: nothing is left to trace */
bool mark_some(Tracer &t, std::uint64_t most) noexcept
{
    detail::State &s = detail::current->state;
    const std::uint64_t before = t.marks();
    std::uint64_t objects = 0;
    const auto used = [&] { return objects + (t.marks() - before); };
    bool done = false;
    while (used() < most) {
        Arena *with = nullptr, *again = nullptr;
        for (std::uint32_t i = 0; i < narenas; i++) {
            if (arenas[i].stack_n > 0)
                with = &arenas[i];
            else if (arenas[i].overflow)
                again = &arenas[i];
        }
        objects += 1;
        if (with != nullptr) {
            InArena in(with);
            Object *const cell = A->stack[--A->stack_n], *const o = header_of(gidx(cell));
            /* (a long list goes on in pieces, with what it holds traced in between: the stack stays short) */
            if (s.partial == nullptr && o->type != nullptr && o->type->trace_range != nullptr) {
                s.partial = o;
                partial_next = 0;
            } else if (o->type != nullptr && o->type->trace_range != nullptr && o->type->trace_range(o, t, 0, 32) != trace_done) {
                /* (a second long one: after the first, whose elements it lies below) */
                if (A->stack_n < mark_stack_cap)
                    A->stack[A->stack_n++] = cell;
                else
                    overflowed(*A, gidx(cell));
                trace_partial(t, 16);
            } else if (o->type == nullptr || o->type->trace_range == nullptr) {
                trace_object(o, t);
            }
        } else if (s.partial != nullptr) {
            trace_partial(t, 16);
        } else if (again != nullptr) {
            InArena in(again);
            const std::uint32_t g = next_live(A->redo);
            A->redo = UINT32_MAX;
            A->overflow = false;
            if (g == A->ngran)
                continue;
            trace_object(header_of(g), t);
            if (const std::uint32_t next = next_start(g + 1); next < A->ngran)
                overflowed(*A, next);
        } else {
            done = true;
            break;
        }
    }
    work_done += used();
    return done;
}

#endif
#if defined(SNAKEHEAD_GC_MINI_STEPS) || defined(SNAKEHEAD_GC_FREEZE)
/* In test mode a mark made by steps, or one beside frozen objects, is checked by a whole one: a block that this one marks and
   that one did not is an object the barrier missed. */
void verify_mark([[maybe_unused]] Tracer &t, [[maybe_unused]] const void *sp) noexcept
{
#if defined(SNAKEHEAD_GC_MINI_HOST)
    std::uint32_t *was[max_arenas];
    for (std::uint32_t i = 0; i < narenas; i++) {
        const std::size_t bytes = std::size_t{arenas[i].words} * sizeof(std::uint32_t);
        was[i] = static_cast<std::uint32_t *>(std::malloc(bytes));
        if (was[i] == nullptr)
            std::abort();
        std::memcpy(was[i], arenas[i].mark, bytes);
        std::memset(arenas[i].mark, 0, bytes);
    }
    const std::uint32_t objects = live_objects;
    for (std::size_t i = 0; i < kept.n; i++)
        mark_word(reinterpret_cast<std::uintptr_t>(kept.at(i)));
    for (Root *r = roots; r != nullptr; r = r->next)
        if (r->trace_root != nullptr)
            r->trace_root(r, t);
    for (std::size_t i = 0; i < ntracers; i++)
        tracers[i].fn(t, tracers[i].data);
    drain(t);
    if (!roots_known) {
        scan_host_ranges(sp);
        drain(t);
    }
    for (std::uint32_t i = 0; i < narenas; i++) {
        InArena in(&arenas[i]);
        for (std::uint32_t g = next_live(0); g < A->ngran; g = next_live(g + 1))
            if (!btest(was[i], g)) {
                std::fprintf(stderr, "gc-mini: the mark missed the object at granule %lu\n", static_cast<unsigned long>(g));
                std::abort();
            }
        for (std::uint32_t w = 0; w < A->words; w++)
            A->mark[w] |= was[i][w];
        std::free(was[i]);
    }
    live_objects = objects;
#endif
}

#endif
#if defined(SNAKEHEAD_GC_MINI_STEPS)
void begin_sweep() noexcept
{
    detail::current->state.sweeping = true;
    sweep_arena_at = sweep_at = 0;
    runs_done = 0;
    for (std::uint32_t i = 0; i < narenas; i++) {
        Arena &a = arenas[i];
        for (auto &l : a.small_free)
            l = nullptr;
        a.large_free = nullptr;
#if defined(SNAKEHEAD_GC_MINI_HOST)
        a.small_sizes = 0;
#endif
        a.free_bytes = 0;
    }
}

/* `most` free runs made: what the program takes meanwhile comes from those that are */
void sweep_some(std::uint32_t most) noexcept
{
    while (detail::current->state.sweeping && most-- > 0) {
        InArena in(&arenas[sweep_arena_at]);
        const std::uint32_t first = next_dead(sweep_at);
        if (first != A->ngran) {
            const std::uint32_t end = next_live(first);
            set_range(A->start, first + 1, end, false);
            set_range(A->alloc, first, end, false);
            set_range(A->shifted, first, end, false);
            SNAKEHEAD_MINI_UNPOISON(gptr(first), std::size_t{end - first} * gran);
#if defined(SNAKEHEAD_GC_POISON) || defined(SNAKEHEAD_GC_DEBUG) || defined(SNAKEHEAD_DEBUG)
            std::memset(gptr(first), 0xdb, std::size_t{end - first} * gran);
#endif
            free_push(first, end - first);
            runs_done += 1;
            A->free_bytes += std::size_t{end - first} * gran;
            sweep_at = end;
            if (end != A->ngran)
                continue;
        }
        std::memset(A->mark, 0, std::size_t{A->words} * sizeof(std::uint32_t));
        sweep_at = 0;
        if (++sweep_arena_at < narenas)
            continue;
        detail::current->state.sweeping = false;
        runs_last = runs_done;
        std::size_t live = 0, free_b = 0;
        for (std::uint32_t i = 0; i < narenas; i++) {
            free_b += arenas[i].free_bytes;
            live += std::size_t{arenas[i].ngran} * gran - arenas[i].free_bytes;
        }
        fig.live_bytes = live;
        fig.free_bytes = free_b;
        last_stats.live_bytes = live;
    }
}

/* The mark under way given up, for a whole one: that one frees what died since this one began, too */
void drop_mark() noexcept
{
    detail::State &s = detail::current->state;
    if (!s.marking)
        return;
    s.marking = false;
    s.partial = nullptr;
    for (std::uint32_t i = 0; i < narenas; i++) {
        arenas[i].stack_n = 0;
        arenas[i].overflow = false;
        arenas[i].redo = UINT32_MAX;
        std::memset(arenas[i].mark, 0, std::size_t{arenas[i].words} * sizeof(std::uint32_t));
    }
}

/* How many steps' parts this one is: more than one where more was allocated since the last than a step is for, up to four */
std::uint32_t steps_due() noexcept
{
    const std::uint64_t behind = since_mark > next_step_at ? (since_mark - next_step_at) / step_bytes : 0;
    return behind < 3 ? static_cast<std::uint32_t>(behind) + 1 : 4;
}

/* The units of work that a mark has before it, if it began now or is under way: the last one's, and what may be live of all that
   was allocated since */
std::uint64_t work_ahead() noexcept
{
    const std::uint64_t all = work_last == 0 ? (fig.arena_bytes - total_free()) / 10 : work_last + work_last / 8 + since_mark / 16;
    const std::uint64_t done = detail::current->state.marking ? work_done : 0;
    return all > done + all / 8 ? all - done : all / 8 + 1;
}

/* The free bytes that the program may take before the mark has to be done: not the last of them, which lie in pieces too small for
   most of what is asked for */
std::uint64_t usable_room() noexcept
{
    const std::uint64_t room = total_free(), kept_back = fig.arena_bytes / 24;
    return room > kept_back ? (room - kept_back) / 8 * 7 : 0;
}

/* since_mark's value at which a mark is to begin: the usual one (step_at), or before that, while twice the room is left that the
   program takes beside the mark at an easy pace */
#ifndef SNAKEHEAD_GC_MINI_STEP_BYTES
#define SNAKEHEAD_GC_MINI_STEP_BYTES 64
#endif
std::uint64_t begin_at() noexcept
{
    const std::uint64_t room = usable_room(), wanted = 2 * SNAKEHEAD_GC_MINI_STEP_BYTES * (work_ahead() / SNAKEHEAD_GC_MINI_STEP_WORK + 1);
    const std::uint64_t early = since_mark + (room > wanted ? room - wanted : 0), usual = step_at();
    return early < usual ? early : usual;
}

/* How much may be allocated before the next step: so much that the mark ends before the room does */
void pace() noexcept
{
    step_bytes = 256;
    if (detail::current->state.sweeping) {
        /* (no mark can begin before the sweep ends: it takes a sixteenth of what the last one left free) */
        const std::uint64_t each = (fig.arena_bytes - fig.live_bytes) / 16 * SNAKEHEAD_GC_MINI_STEP_RUNS / (runs_last + 1);
        step_bytes = each < 16 ? 16 : each > 256 ? 256 : each;
    } else if (detail::current->state.marking) {
        /* (what is allocated beside the mark is marked too, a unit for every 12 bytes or so: at 576 bytes a step the mark
           would never end, and it is the shorter the smaller they are) */
        const std::uint64_t room = usable_room(), each = room * SNAKEHEAD_GC_MINI_STEP_WORK / (work_ahead() + room / 12);
        step_bytes = each < 16 ? 16 : each > 256 ? 256 : each;
    }
    next_step_at = since_mark + step_bytes;
}
#endif

/* On a microcontroller, how far the current heap is from its next step (State::to_step, negative
 * until then; count_allocated() advances it), so that a safe point (step_due()) is a test of its
 * sign: unplanned it is never negative, and each iteration of a loop calls collect_step() to learn
 * that nothing is due. In test mode every step is due. */
void plan_step() noexcept
{
#if defined(SNAKEHEAD_MCU)
    detail::State &s = detail::current->state;
#if defined(SNAKEHEAD_GC_MINI_STEPS)
    s.due_at = s.marking || s.sweeping ? next_step_at : begin_at();
#else
    s.due_at = step_at();
#endif
    s.to_step = test_mode ? 0 : static_cast<std::int64_t>(since_mark - s.due_at);
#endif
}

void collect_locked(bool compacting = false) noexcept
{
    if (collecting || detail::current->state.in_finalizer)
        return;
    ensure_arena();
    collecting = true;
    const std::uint64_t t0 = micros();
#if defined(SNAKEHEAD_GC_MINI_STEPS)
    while (detail::current->state.sweeping)
        sweep_some(UINT32_MAX);
    if (compacting)   /* (its pins are of a while ago) */
        drop_mark();
#endif
    const std::uint64_t compactions_before = compactions;
    if (port.stop_world)
        port.stop_world();
    collect_spilled(compacting);
    if (port.start_world)
        port.start_world();
    const std::uint64_t us = micros() - t0;
    fig.collections += 1;
    if (compactions != compactions_before && us > longest_compacting_us)
        longest_compacting_us = us;
    fig.last_pause_us = us;
    if (us > fig.longest_pause_us)
        fig.longest_pause_us = us;
    last_stats.collections = fig.collections;
    last_stats.live_bytes = fig.live_bytes;
    last_stats.live_objects = live_objects;
    since_mark = 0;
    detail::current->state.mark_asked = false;
    plan_step();
    collecting = false;
}

}  // namespace

/* -- the API ----------------------------------------------------------------- */

namespace mini {

void set_port(const Port &p) noexcept { port = p; }

bool set_arena(void *mem, std::size_t bytes) noexcept
{
    lock();
    const bool ok = narenas == 0 && add_arena(mem, bytes, false);
    unlock();
    return ok;
}

bool set_large_arena(void *mem, std::size_t bytes) noexcept
{
    lock();
    ensure_arena();
    const bool ok = add_arena(mem, bytes, true);
    unlock();
    return ok;
}

void mark_maybe(std::uintptr_t word) noexcept
{
    if (updating)
        return;   /* (a compaction's update: the slot's block is pinned) */
    SNAKEHEAD_MINI_SOURCE(slot);
    mark_word(word);
}

void scan_block(const void *p) noexcept
{
    if (updating)
        return;
    SNAKEHEAD_MINI_SOURCE(slot);
    Arena *const a = arena_of(reinterpret_cast<std::uintptr_t>(p));
    if (a == nullptr)
        return;
    InArena in(a);
    const std::uint32_t s = find_block(reinterpret_cast<std::uintptr_t>(p));
    if (s == A->ngran)
        return;
    const std::uint32_t e = next_start(s + 1);
    for (std::uint8_t *w = gptr(s); w + sizeof(void *) <= gptr(e); w += sizeof(void *)) {
        std::uintptr_t x;
        std::memcpy(&x, w, sizeof x);
        mark_word(x);
    }
}

#if defined(SNAKEHEAD_GC_MINI_MEASURE)
Measure measure() noexcept { return measured; }
#endif

Figures figures() noexcept
{
    ensure_arena();
    Figures f = fig;
    f.free_bytes = total_free();
    f.arenas = narenas;
    f.compactions = compactions;
    f.longest_compacting_pause_us = longest_compacting_us;
    return f;
}

}  // namespace mini

const char *status_text(Status s) noexcept
{
    switch (s) {
    case Status::ok: return "ok";
    case Status::out_of_memory: return "out of memory";
    case Status::in_finalizer: return "not allowed in a finalizer";
    case Status::not_idle: return "not at an idle point";
    case Status::bad_layout: return "an object's header is neither at its cell's start nor after its vtable pointer";
    case Status::mark_missed: return "the incremental mark missed an object";
    case Status::cross_heap: return "an object refers to another heap's";
    case Status::not_owned: return "an object of another heap or of the shared space";
    }
    return "?";
}

namespace detail {

/* (a block's granules are counted in 32 bits) */
constexpr std::size_t max_block = std::size_t{1} << (UINTPTR_MAX > 0xffffffffu ? 35 : 31);

#if defined(SNAKEHEAD_GC_MINI_HOST)
/* A block's n granules (min_gran or more) zeroed: up to 16 by stores of a fixed size, its two halves
   overlapping, as a call of memset costs more than they do */
inline void clear_block(std::uint8_t *p, std::uint32_t n) noexcept
{
    const std::size_t bytes = std::size_t{n} * gran;
    if (n <= 4) {
        std::memset(p, 0, 16);
        std::memset(p + bytes - 16, 0, 16);
    } else if (n <= 8) {
        std::memset(p, 0, 32);
        std::memset(p + bytes - 32, 0, 32);
    } else if (n <= 16) {
        std::memset(p, 0, 64);
        std::memset(p + bytes - 64, 0, 64);
    } else {
        std::memset(p, 0, bytes);
    }
}

/* n granules, 16 at most, from the first arena where take() would find them at once: a free block of just
   that size, or the first large one's start while no smaller block is free. Null: take() looks. */
inline std::uint8_t *take_at_once(Arena &a, std::uint32_t n) noexcept
{
    FreeBlock *const b = a.small_free[n];
    if (b != nullptr) [[likely]] {
        a.small_free[n] = b->next;
        return reinterpret_cast<std::uint8_t *>(b);
    }
    FreeBlock *const l = a.large_free;
    if (a.small_sizes >> (n + min_gran) != 0 || l == nullptr || l->n <= n + 16)
        return nullptr;
    auto *const p = reinterpret_cast<std::uint8_t *>(l);
    const FreeBlock was = *l;
    auto *const rest = reinterpret_cast<FreeBlock *>(p + std::size_t{n} * gran);
    rest->next = was.next;
    rest->n = was.n - n;
    a.large_free = rest;
    bset(a.start, static_cast<std::uint32_t>((p - a.lo) / gran) + n);
    return p;
}
#endif

Status mini_allocate(Heap &h, std::size_t bytes, void **out) noexcept
{
    if (h.state.in_finalizer) [[unlikely]]
        return Status::in_finalizer;
    if (bytes > max_block) [[unlikely]]
        return Status::out_of_memory;
    std::uint32_t n = static_cast<std::uint32_t>((bytes + gran - 1) / gran);
    if (n < min_gran)
        n = min_gran;
#if defined(SNAKEHEAD_GC_MINI_HOST)
    if (n <= 16 && narenas != 0 && port.lock == nullptr && stress_every == 0) [[likely]] {
        Arena &a = arenas[0];
        if (std::uint8_t *const p = take_at_once(a, n)) [[likely]] {
            const std::uint32_t g = static_cast<std::uint32_t>((p - a.lo) / gran);
            if (g + n > a.dirty_end)
                a.dirty_end = g + n;
            bset(a.alloc, g);
            SNAKEHEAD_MINI_UNPOISON(p, std::size_t{n} * gran);
            clear_block(p, n);
            a.free_bytes -= std::size_t{n} * gran;
            detail::count_allocated(h, std::size_t{n} * gran);
            since_mark += std::size_t{n} * gran;
            *out = p;
            return Status::ok;
        }
    }
#endif
    const bool large = bytes >= SNAKEHEAD_GC_MINI_LARGE;
    lock();
    ensure_arena();
#if defined(SNAKEHEAD_GC_MINI_HOST)
    if (stress_every != 0 && ++stress_count % stress_every == 0 && !collecting)
        collect_locked();
#endif
    std::uint8_t *p = take_any(n, large);
    /* (collections held off: more memory first; one that is all taken is collected all the same, rather
     * than have the program end for what it let go of) */
#if defined(SNAKEHEAD_GC_MINI_STEPS)
    while (p == nullptr && detail::current->state.sweeping && !collecting) {   /* (what is not swept yet) */
        sweep_some(16);
        p = take_any(n, large);
    }
#endif
    if (p == nullptr && detail::grow_first && grow(n, large))
        p = take_any(n, large);
    if (p == nullptr) {
#if defined(SNAKEHEAD_GC_MINI_STEPS)
        if (detail::current->state.marking) {   /* (the mark under way ended now: it keeps what died since it began) */
            collect_locked();
            p = take_any(n, large);
        }
        if (p == nullptr)
#endif
        collect_locked();
#if defined(SNAKEHEAD_GC_MINI_HOST_GROW) || defined(SNAKEHEAD_MCU)
        if (!large && crowded())
            grow(n, large);
#endif
        p = take_any(n, large);
    }
    if (p == nullptr && movable_free() >= std::size_t{n} * gran) {
        /* enough free, but in pieces: a collection that compacts */
        collect_locked(true);
        p = take_any(n, large);
    }
    if (p == nullptr && grow(n, large))
        p = take_any(n, large);
    if (p == nullptr) {
        // what a small board's user needs to tell a full arena from a fragmented one
        // (%lu: newlib-nano's printf has no %zu)
        std::fprintf(stderr, "gc-mini: %lu bytes asked for: live %lu, free %lu, largest free block %lu (arena %lu)\n",
                     static_cast<unsigned long>(bytes), static_cast<unsigned long>(fig.live_bytes),
                     static_cast<unsigned long>(fig.free_bytes), static_cast<unsigned long>(fig.largest_free),
                     static_cast<unsigned long>(fig.arena_bytes));
#if defined(SNAKEHEAD_GC_MINI_MEASURE)
        std::fprintf(stderr, "gc-mini measure: pinned %lu (by roots %lu, by values only %lu); largest free block after a sliding compaction %lu, %lu with only the roots' pins\n",
                     static_cast<unsigned long>(measured.pinned_bytes), static_cast<unsigned long>(measured.pinned_by_roots),
                     static_cast<unsigned long>(measured.pinned_by_values),
                     static_cast<unsigned long>(measured.largest_after_slide),
                     static_cast<unsigned long>(measured.largest_after_slide_roots));
#endif
        unlock();
        return Status::out_of_memory;
    }
    /* (take_any left A on the arena it took p from) */
    const std::uint32_t g = gidx(p);
#if defined(SNAKEHEAD_GC_MINI_HOST)
    /* (a granule more where the block had one to spare) */
    const std::uint32_t size = g + n == A->ngran || btest(A->start, g + n) ? n : next_start(g + 1) - g;
#else
    const std::uint32_t size = next_start(g + 1) - g;
#endif
#if defined(SNAKEHEAD_GC_MINI_HOST)
    if (g + size > A->dirty_end)
        A->dirty_end = g + size;
#endif
    bset(A->alloc, g);
    SNAKEHEAD_MINI_UNPOISON(p, std::size_t{size} * gran);
#if defined(SNAKEHEAD_GC_MINI_HOST)
    clear_block(p, size);
#else
    std::memset(p, 0, std::size_t{size} * gran);
#endif
    A->free_bytes -= std::size_t{size} * gran;
    detail::count_allocated(h, std::size_t{size} * gran);
    since_mark += std::size_t{size} * gran;
    A = &arenas[0];
    unlock();
    *out = p;
    return Status::ok;
}

Status allocate_slow(Heap &h, std::size_t bytes, void **out) noexcept { return mini_allocate(h, bytes, out); }
void taken_while_sweeping(Heap &, PageHeader *, std::size_t) noexcept {}

Status note_shifted(Heap &, void *cell, std::size_t offset) noexcept
{
    if (offset != header_after_vtable)
        return Status::bad_layout;
    Arena *const a = arena_of(reinterpret_cast<std::uintptr_t>(cell));
    if (a == nullptr)
        return Status::not_owned;
    bset(a->shifted, static_cast<std::uint32_t>((static_cast<std::uint8_t *>(cell) - a->lo) / gran));
    return Status::ok;
}

Status note_rescan(Heap &, Object *o) noexcept
{
    lock();
    const bool ok = rescans.push(o);
    unlock();
    return ok ? Status::ok : Status::out_of_memory;
}

Status note_finalizable(Heap &, Object *o) noexcept
{
    lock();
    const bool ok = finalizable.push(o);
    unlock();
    return ok ? Status::ok : Status::out_of_memory;
}

#if defined(SNAKEHEAD_GC_MINI_STEPS)
void finish_partial(Heap &h) noexcept
{
    Tracer t(h, Tracer::Mode::mark, nullptr);
    if (h.state.partial != nullptr)
        trace_partial(t, ~std::uint64_t{0});
}
std::size_t partial_from(Heap &) noexcept { return partial_next; }
void restart_partial(Heap &h) noexcept
{
    if (++restarts > 4)
        finish_partial(h);
    else
        partial_next = 0;
}
#else
void finish_partial(Heap &) noexcept {}
std::size_t partial_from(Heap &) noexcept { return trace_done; }
void restart_partial(Heap &) noexcept {}
#endif
void settle(const Object *) noexcept {}
#if defined(SNAKEHEAD_GC_FREEZE)
void changed_slow(const void *holder) noexcept
{
    const auto p = reinterpret_cast<std::uintptr_t>(holder);
    if (p < arenas_lo || p >= arenas_hi)
        return;
    /* (mostly an object that is not frozen, by its start) */
    if (const Arena &first = arenas[0]; p >= reinterpret_cast<std::uintptr_t>(first.lo) && p < reinterpret_cast<std::uintptr_t>(first.hi)) {
        const std::uint32_t g = static_cast<std::uint32_t>((p - reinterpret_cast<std::uintptr_t>(first.lo)) / gran);
        const std::uint32_t starts = first.start[g >> 5] >> (g & 31), frozen = first.shifted[g >> 5] >> (g & 31);
        if ((starts & 1) != 0 && (g & 31) != 31 && (frozen & 2) == 0)
            return;
    }
    Arena *const a = arena_of(p);
    if (a == nullptr)
        return;
    lock();
    {
        InArena in(a);
        const std::uint32_t s = block_near(p);
        if (s != A->ngran && frozen_whole(s)) {
            bclr(A->shifted, s + 1);
            if (!remembered.push(header_of(s)))   /* (no room to remember it: nothing stays frozen) */
                thaw();
        }
    }
    unlock();
}
#endif
#if defined(SNAKEHEAD_GC_MINI_STEPS)
/* (no log: a store that the mark has to hear of marks its object at once) */
void log_slow(Heap &, const Object *o) noexcept
{
    if (o == nullptr)
        return;
    SNAKEHEAD_MINI_SOURCE(value);
    mark_word(reinterpret_cast<std::uintptr_t>(o));
}
#else
void log_slow(Heap &, const Object *) noexcept {}
#endif
void shade_now(const Object *o) noexcept
{
    if (current->state.marking)
        log_slow(*current, o);
}
void fail_chunks(std::uint32_t) noexcept {}

}  // namespace detail

Heap::~Heap() noexcept {}

void Tracer::mark(const Object *o) noexcept
{
    marks_ += 1;
    if (o == nullptr)
        return;
#if defined(SNAKEHEAD_GC_MINI_STEPS)
    if (mode_ == Mode::barrier) {   /* (a store of a value with references in it, a tuple's) */
        shade(o);
        return;
    }
#endif
    if (mode_ == Mode::mark) {
        SNAKEHEAD_MINI_SOURCE(value);
        mark_word(reinterpret_cast<std::uintptr_t>(o));
    }
    else if (mode_ == Mode::visit)
        visit_(o, context_);
}

void Tracer::edge_at(void *field, const Object *o) noexcept
{
    marks_ += 1;
    if (o == nullptr)
        return;
#if defined(SNAKEHEAD_GC_MINI_STEPS)
    if (mode_ == Mode::barrier) {   /* (a store of a value with references in it, a tuple's) */
        shade(o);
        return;
    }
#endif
    if (mode_ == Mode::mark) {
        if (mark_reference(reinterpret_cast<std::uintptr_t>(o)))
            return;
        SNAKEHEAD_MINI_SOURCE(precise);   /* a field: a move would update it */
        mark_word(reinterpret_cast<std::uintptr_t>(o));
    } else if (mode_ == Mode::update) {
        /* the field holds o, or a pointer into o's block (a T* of a type with a vtable): it
           moves by as much as the block does */
        const auto from = reinterpret_cast<std::uintptr_t>(o);
        const std::uintptr_t to = forward(from);
        if (to != from) {
            std::uintptr_t v;
            std::memcpy(&v, field, sizeof v);
            v -= from - to;
            std::memcpy(field, &v, sizeof v);
        }
    } else if (mode_ == Mode::visit) {
        visit_(o, context_);
    }
}

void Tracer::tagged_edge_at(std::uint64_t &field, std::uint64_t tag) noexcept
{
    marks_ += 1;
    const auto from = static_cast<std::uintptr_t>(field - tag);
#if defined(SNAKEHEAD_GC_MINI_STEPS)
    if (mode_ == Mode::barrier) {   /* (a store of a value with references in it, a tuple's) */
        shade(reinterpret_cast<const Object *>(from));
        return;
    }
#endif
    if (mode_ == Mode::mark) {
        SNAKEHEAD_MINI_SOURCE(precise);   /* a field: a move would update it */
        mark_word(from);
    } else if (mode_ == Mode::update) {
        /* the whole word, not the pointer's bytes of it: the same on a 32-bit target, whatever
           its byte order */
        const std::uintptr_t to = forward(from);
        if (to != from)
            field -= static_cast<std::uint64_t>(from - to);
    } else if (mode_ == Mode::visit) {
        visit_(reinterpret_cast<const Object *>(from), context_);
    }
}

void Tracer::slot(Object **slot) noexcept { edge_at(slot, *slot); }
void Tracer::other(const Object *) noexcept {}

namespace mini {

void set_roots_known(bool known) noexcept { roots_known = known; }

#if defined(SNAKEHEAD_GC_FREEZE)
std::uint64_t freeze() noexcept
{
    lock();
    ensure_arena();
#if defined(SNAKEHEAD_GC_MINI_STEPS)
    drop_mark();
    while (detail::current->state.sweeping)
        sweep_some(UINT32_MAX);
#endif
    std::uint64_t n = 0;
    for (std::uint32_t i = 0; i < narenas; i++) {
        InArena in(&arenas[i]);
        for (std::uint32_t g = 0; g < A->ngran; g = next_start(g + 1))
            if (btest(A->alloc, g)) {
                bset(A->shifted, g + 1);
                n += 1;
            }
    }
    remembered.n = 0;
    detail::any_frozen = n != 0;
    unlock();
    return n;
}

void unfreeze() noexcept
{
    lock();
    thaw();
    unlock();
}
#endif

void exclude_range(const void *lo, const void *hi) noexcept
{
    lock();
    excluded_lo = lo;
    excluded_hi = hi;
    unlock();
}

bool is_reference(const void *p) noexcept
{
    const auto w = reinterpret_cast<std::uintptr_t>(p);
    Arena *const a = p != nullptr ? arena_of(w) : nullptr;
    if (a == nullptr)
        return true;
    InArena in(a);
    const std::uint32_t s = find_block(w);
    return s != A->ngran && header_of(s) == p;
}

}  // namespace mini

Status identity(const Object *o, std::uint64_t *out) noexcept
{
    lock();
    const auto w = reinterpret_cast<std::uintptr_t>(o);
    Status st = Status::ok;
    if (!in_block(w)) {
        /* outside the arena: an object in its function's frame (never moves; even, as aligned) */
        *out = static_cast<std::uint64_t>(w);
    } else if (!ids.number_of(o, out)) {
        st = Status::out_of_memory;
    }
    unlock();
    return st;
}

bool contains(Heap &, const void *p) noexcept
{
    return in_block(reinterpret_cast<std::uintptr_t>(p));
}

/* Eager freeing (gc.hpp) is a hint the mini collector does not take: the cell stays allocated
   until a collection finds nothing holds it. Freeing early is never needed for correctness,
   and a block given back here could still be named by a stale word the conservative scan
   reads. */
void release(const void *) noexcept {}

Status link_root(Root *r) noexcept
{
    if (detail::current->state.in_finalizer)
        return Status::in_finalizer;
    lock();
    r->prev = nullptr;
    r->next = roots;
    if (roots != nullptr)
        roots->prev = r;
    roots = r;
    unlock();
    return Status::ok;
}

void unlink_root(Root *r) noexcept
{
    lock();
    if (r->prev != nullptr)
        r->prev->next = r->next;
    else if (roots == r)
        roots = r->next;
    if (r->next != nullptr)
        r->next->prev = r->prev;
    r->prev = r->next = nullptr;
    unlock();
}

Status add_root_tracer(RootTracerFn fn, void *data) noexcept
{
    if (detail::current->state.in_finalizer)
        return Status::in_finalizer;
    lock();
    if (ntracers == tracers_cap) {
        const std::size_t c = tracers_cap ? tracers_cap * 2 : 16;
        auto *nt = static_cast<RootTracerEntry *>(std::realloc(tracers, c * sizeof *tracers));
        if (nt == nullptr) {
            unlock();
            return Status::out_of_memory;
        }
        tracers = nt;
        tracers_cap = c;
    }
    tracers[ntracers++] = RootTracerEntry{fn, data};
    unlock();
    return Status::ok;
}

void remove_root_tracer(RootTracerFn fn, void *data) noexcept
{
    lock();
    for (std::size_t i = 0; i < ntracers; i++) {
        if (tracers[i].fn == fn && tracers[i].data == data) {
            std::memmove(tracers + i, tracers + i + 1, (ntracers - i - 1) * sizeof *tracers);
            ntracers -= 1;
            break;
        }
    }
    unlock();
}

Status collect() noexcept
{
    lock();
#if defined(SNAKEHEAD_GC_MINI_STEPS)
    if (!collecting && !detail::current->state.in_finalizer)
        drop_mark();
#endif
    collect_locked();
    unlock();
    return Status::ok;
}

/* Test mode (set_test_mode): the incremental collector's marks one object a step and checks each
 * mark; this one has no incremental mark, so a step collects whole every test_period steps, as
 * a mark finishing by steps would, so that a host's test of its steps sees collections. */
static std::uint64_t test_steps = 0;
constexpr std::uint64_t test_period = 64;

#if defined(SNAKEHEAD_GC_MINI_STEPS)
static bool due_now = false;   /* (a step whose time the host gives: not put off until more is allocated) */
/* The mark or the sweep under way, or one that is due, for `ns` of the clock: a step more while time is left */
Status collect_within(std::int64_t ns) noexcept
{
    const std::int64_t until = now_ns() + ns;
    const detail::State &s = detail::current->state;
    due_now = s.marking || s.sweeping;
    Status st = collect_step();
    while (st == Status::ok && (s.marking || s.sweeping) && now_ns() < until) {
        due_now = true;
        st = collect_step();
    }
    due_now = false;
    return st;
}
#else
Status collect_within(std::int64_t) noexcept { return collect_step(); }
#endif
Status collect_paced(std::int64_t) noexcept { return collect_step(); }

#if defined(SNAKEHEAD_GC_MINI_STEPS)
Status collect_step() noexcept
{
    ensure_arena();
#if defined(SNAKEHEAD_GC_FREEZE)
    if (static std::uint64_t points = 0, times = 0; freeze_test != 0 && ++points >= freeze_test) {
        points = 0;
        (void)collect();
        if (++times % 64 == 0)   /* (a long loop's points: ever fewer of them) */
            freeze_test *= 2;
        if (times % 8 == 0)
            mini::unfreeze();
        else
            (void)mini::freeze();
        return Status::ok;
    }
#endif
    detail::State &s = detail::current->state;
    if (collecting || s.in_finalizer)
        return Status::ok;
    if (!test_mode && !due_now && (s.marking || detail::current->state.sweeping ? since_mark < next_step_at : since_mark < begin_at() && !s.mark_asked)) {
        plan_step();
        return Status::ok;
    }
    lock();
    collecting = true;
    const std::uint64_t t0 = micros();
    if (port.stop_world)
        port.stop_world();
    if (detail::current->state.sweeping) {
        sweep_some(test_mode ? 1 : SNAKEHEAD_GC_MINI_STEP_RUNS * steps_due());
    } else if (!s.marking) {
#if defined(SNAKEHEAD_MCU)
        if (crowded())
            grow(min_gran, false);
#endif
        /* the mark begins: from the roots, which its end reads again */
        live_objects = 0;
        work_done = 0;
        restarts = 0;
        s.marking = true;
        Tracer t(*detail::current, Tracer::Mode::mark, nullptr);
#if defined(SNAKEHEAD_GC_FREEZE)
        mark_frozen(t);
#endif
        for (std::size_t i = 0; i < kept.n; i++)
            mark_word(reinterpret_cast<std::uintptr_t>(kept.at(i)));
        for (Root *r = roots; r != nullptr; r = r->next)
            if (r->trace_root != nullptr)
                r->trace_root(r, t);
        for (std::size_t i = 0; i < ntracers; i++)
            tracers[i].fn(t, tracers[i].data);
    } else {
        Tracer t(*detail::current, Tracer::Mode::mark, nullptr);
        if (mark_some(t, test_mode ? 1 : SNAKEHEAD_GC_MINI_STEP_WORK * steps_due())) {
            collect_spilled(false, true);
            work_last = work_done;
            fig.collections += 1;
            last_stats.collections = fig.collections;
            last_stats.live_objects = live_objects;
            since_mark = 0;
            s.mark_asked = false;
        }
    }
    if (port.start_world)
        port.start_world();
    const std::uint64_t us = micros() - t0;
    fig.last_pause_us = us;
    if (us > fig.longest_pause_us)
        fig.longest_pause_us = us;
    pace();
    plan_step();
    collecting = false;
    unlock();
    return Status::ok;
}
#else
Status collect_step() noexcept
{
    ensure_arena();
#if defined(SNAKEHEAD_GC_FREEZE)
    if (static std::uint64_t points = 0, times = 0; freeze_test != 0 && ++points >= freeze_test) {
        points = 0;
        (void)collect();
        if (++times % 64 == 0)   /* (a long loop's points: ever fewer of them) */
            freeze_test *= 2;
        if (times % 8 == 0)
            mini::unfreeze();
        else
            (void)mini::freeze();
        return Status::ok;
    }
#endif
    if (test_mode && ++test_steps % test_period == 0)
        return collect();
    /* (request_mark(): memory outside the heap waits for the finalizers of what owns it) */
    if (since_mark >= step_at() || detail::current->state.mark_asked)
        return collect();
    plan_step();
    return Status::ok;
}
#endif

Status collect_until(std::int64_t deadline_ns, BoxReport *report) noexcept
{
    const std::int64_t t0 = now_ns();
    const std::uint64_t before = fig.collections;
#if defined(SNAKEHEAD_GC_MINI_STEPS)
    const Status st = collect_within(deadline_ns - t0);
#else
    const Status st = collect_step();
#endif
    if (report != nullptr) {
        *report = BoxReport{};
        report->box_ns = deadline_ns - t0;
        report->used_ns = now_ns() - t0;
        report->started_mark = report->finished_mark = fig.collections != before;
        report->idle = !detail::current->state.marking && !detail::current->state.sweeping;
        report->overrun = report->used_ns > report->box_ns + the_settings.overrun_margin_ns;
    }
    return st;
}

Object *take_kept() noexcept
{
    if (kept.n == 0)
        return nullptr;
    Object *o = kept.at(kept.n - 1);
    kept.n -= 1;
    return o;
}

std::size_t kept_count() noexcept { return kept.n; }

Object *next_keeper(std::size_t &cursor) noexcept
{
    while (cursor < rescans.n) {
        Object *o = rescans.at(cursor++);
        if (o->type != nullptr && o->type->keep != nullptr && o->type->keep(o))
            return o;
    }
    return nullptr;
}

Status seal_heap() noexcept { return collect(); }
Status adopt_heap(Heap &) noexcept { return Status::ok; }
void set_test_mode(bool on) noexcept
{
    test_mode = on;
    plan_step();
}

Stats stats() noexcept { return last_stats; }
std::uint64_t allocated_bytes() noexcept { return detail::allocated(detail::current->state); }

std::uint64_t allocated_since_mark() noexcept { return since_mark; }
void postpone_step() noexcept {}  /* (collect_step() asks what is due itself) */

Settings settings() noexcept { return the_settings; }
void set_settings(const Settings &s) noexcept { the_settings = s; }

void set_clock(ClockFn clock, void *data) noexcept
{
    clock_fn = clock;
    clock_data = data;
}

std::int64_t now_ns() noexcept
{
    if (clock_fn != nullptr)
        return clock_fn(clock_data);
    return static_cast<std::int64_t>(micros() * 1000u);
}

bool over_heap_limit() noexcept { return heap_pressure() > 1.0; }

double heap_pressure() noexcept
{
    ensure_arena();
    return static_cast<double>(fig.arena_bytes - total_free()) / static_cast<double>(fig.arena_bytes);
}

LogStats log_stats() noexcept { return LogStats{}; }

}  // namespace snakehead::gc

#if defined(SNAKEHEAD_MINI_ASAN)
#pragma clang attribute pop
#endif

#endif
