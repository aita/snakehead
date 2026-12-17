// SPDX-License-Identifier: MIT
/*
 * The mini collector: gc.hpp's API over one arena, stop-the-world, scanning RAM
 * conservatively (snakehead/gc/mini.hpp has the design; built instead of gc.cpp
 * when SNAKEHEAD_GC_MINI is defined). docs/design/microcontroller.md.
 *
 * Single heap: every gc::Heap is the same arena (seal_heap collects, adopt_heap has
 * nothing to do), so a program's jobs, which need heaps of their own, are not
 * supported with it.
 */
#if defined(SNAKEHEAD_GC_MINI)

#include "snakehead/gc/gc.hpp"
#include "snakehead/gc/mini.hpp"

#include <csetjmp>
#include <cstdlib>
#include <cstdio>
#include <cstring>

#if defined(__linux__)
#include <pthread.h>
#include <time.h>
#define SNAKEHEAD_GC_MINI_LINUX 1
#endif

#if defined(SNAKEHEAD_GC_MINI_LINUX) && !defined(SNAKEHEAD_GC_MINI_NO_HOST_MALLOC)
#define SNAKEHEAD_GC_MINI_HOST_MALLOC 1
#include "mini_host_malloc.inc"
#endif

#ifndef SNAKEHEAD_GC_MINI_ARENA
#if UINTPTR_MAX > 0xffffffffu
#define SNAKEHEAD_GC_MINI_ARENA (8u << 20)
#else
#define SNAKEHEAD_GC_MINI_ARENA (128u << 10)
#endif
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

struct RootTracerEntry {
    RootTracerFn fn;
    void *data;
};

struct Arena {
    bool ready = false;
    std::uint8_t *region_lo = nullptr, *region_hi = nullptr; /* all of it: never scanned as a root */
    std::uint8_t *lo = nullptr, *hi = nullptr;               /* the blocks */
    std::uint32_t ngran = 0, words = 0;
    std::uint32_t *start = nullptr, *alloc = nullptr, *mark = nullptr, *shifted = nullptr;
    FreeBlock *small_free[17] = {};
    FreeBlock *large_free = nullptr;
    Object **stack = nullptr;
    std::uint32_t stack_n = 0;
    bool overflow = false;
    std::size_t free_bytes = 0;
};

Arena A;
mini::Port port;
mini::Figures fig;
Stats last_stats;
std::uint64_t since_mark = 0;
HiddenTable finalizable, rescans, kept;
Root *roots = nullptr;
RootTracerEntry *tracers = nullptr;
std::size_t ntracers = 0, tracers_cap = 0;
Settings the_settings;
ClockFn clock_fn = nullptr;
void *clock_data = nullptr;
bool collecting = false;
std::uint64_t live_objects = 0;

alignas(16) std::uint8_t default_arena[SNAKEHEAD_GC_MINI_ARENA];
#if defined(SNAKEHEAD_GC_MINI_MEASURE)
mini::Measure measured;
#endif
#if defined(SNAKEHEAD_GC_MINI_LINUX)
/* SNAKEHEAD_GC_MINI_STRESS=N (tests): a collection before every N-th allocation, so that an
   object reached only from where the scan does not look is freed while it is still used */
std::uint64_t stress_every = 0, stress_count = 0;
#endif

inline void bset(std::uint32_t *bm, std::uint32_t g) noexcept { bm[g >> 5] |= 1u << (g & 31); }
inline void bclr(std::uint32_t *bm, std::uint32_t g) noexcept { bm[g >> 5] &= ~(1u << (g & 31)); }
inline bool btest(const std::uint32_t *bm, std::uint32_t g) noexcept { return (bm[g >> 5] >> (g & 31)) & 1u; }
inline std::uint32_t gidx(const void *p) noexcept { return static_cast<std::uint32_t>((static_cast<const std::uint8_t *>(p) - A.lo) / gran); }
inline std::uint8_t *gptr(std::uint32_t g) noexcept { return A.lo + std::size_t{g} * gran; }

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
#if defined(SNAKEHEAD_GC_MINI_LINUX)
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
    if (g >= A.ngran)
        return A.ngran;
    std::uint32_t w = g >> 5;
    std::uint32_t bits = A.start[w] & (0xffffffffu << (g & 31));
    while (bits == 0) {
        if (++w >= A.words)
            return A.ngran;
        bits = A.start[w];
    }
    return w * 32 + static_cast<std::uint32_t>(__builtin_ctz(bits));
}

/* The last block start at or before g. */
std::uint32_t prev_start(std::uint32_t g) noexcept
{
    std::int32_t w = static_cast<std::int32_t>(g >> 5);
    std::uint32_t bits = A.start[w] & (0xffffffffu >> (31 - (g & 31)));
    while (bits == 0) {
        if (--w < 0)
            return 0; /* granule 0 always starts a block */
        bits = A.start[w];
    }
    return static_cast<std::uint32_t>(w) * 32 + (31 - static_cast<std::uint32_t>(__builtin_clz(bits)));
}

void free_push(std::uint32_t g, std::uint32_t n) noexcept
{
    auto *b = reinterpret_cast<FreeBlock *>(gptr(g));
    b->n = n;
    FreeBlock **list = n <= 16 ? &A.small_free[n] : &A.large_free;
    b->next = *list;
    *list = b;
}

void init_arena(void *mem, std::size_t bytes) noexcept
{
    auto *p = reinterpret_cast<std::uint8_t *>((reinterpret_cast<std::uintptr_t>(mem) + 7) & ~std::uintptr_t{7});
    bytes -= static_cast<std::size_t>(p - static_cast<std::uint8_t *>(mem));
    A.region_lo = p;
    A.region_hi = p + bytes;
    A.stack = reinterpret_cast<Object **>(p);
    p += mark_stack_cap * sizeof(Object *);
    bytes -= mark_stack_cap * sizeof(Object *);
    /* n granules: 8n bytes of blocks and 4n bits of bitmaps */
    std::uint32_t n = static_cast<std::uint32_t>((bytes * 2) / 17) & ~31u;
    A.words = n / 32;
    A.start = reinterpret_cast<std::uint32_t *>(p);
    A.alloc = A.start + A.words;
    A.mark = A.alloc + A.words;
    A.shifted = A.mark + A.words;
    p += std::size_t{A.words} * 16;
    p = reinterpret_cast<std::uint8_t *>((reinterpret_cast<std::uintptr_t>(p) + 15) & ~std::uintptr_t{15});
    while (p + std::size_t{n} * gran > A.region_hi)
        n -= 32;
    A.lo = p;
    A.ngran = n;
    A.hi = p + std::size_t{n} * gran;
    std::memset(A.start, 0, std::size_t{A.words} * 16);
    bset(A.start, 0);
    free_push(0, n);
    A.free_bytes = std::size_t{n} * gran;
    fig.arena_bytes = A.free_bytes;
    fig.free_bytes = A.free_bytes;
    fig.largest_free = A.free_bytes;
    A.ready = true;
}

#if defined(SNAKEHEAD_GC_MINI_LINUX)
/* SNAKEHEAD_GC_MINI_REPORT set: the figures on stderr at exit (tests) */
void report_at_exit() noexcept
{
    const mini::Figures f = mini::figures();
    std::fprintf(stderr, "gc-mini: arena %zu, live %zu, free %zu, largest free %zu, scanned %zu, collections %llu, last pause %llu us, longest %llu us\n",
                 f.arena_bytes, f.live_bytes, f.free_bytes, f.largest_free, f.scanned_bytes,
                 static_cast<unsigned long long>(f.collections), static_cast<unsigned long long>(f.last_pause_us),
                 static_cast<unsigned long long>(f.longest_pause_us));
#if defined(SNAKEHEAD_GC_MINI_MEASURE)
    std::fprintf(stderr, "gc-mini measure: peak live %zu\n", measured.peak_live);
#endif
}
#endif

void ensure_arena() noexcept
{
    if (A.ready)
        return;
    init_arena(default_arena, sizeof default_arena);
#if defined(SNAKEHEAD_GC_MINI_LINUX)
    if (std::getenv("SNAKEHEAD_GC_MINI_REPORT") != nullptr)
        std::atexit([] { report_at_exit(); });
    if (const char *n = std::getenv("SNAKEHEAD_GC_MINI_STRESS"); n != nullptr)
        stress_every = std::strtoull(n, nullptr, 10);
#endif
}

/* Take n granules from the free block at g of m granules: the rest goes back. */
std::uint8_t *carve(FreeBlock *b, std::uint32_t m, std::uint32_t n) noexcept
{
    const std::uint32_t g = gidx(b);
    if (m - n >= min_gran) {
        bset(A.start, g + n);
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
    bset(A.start, g + (m - n));
    free_push(g, m - n);
    return gptr(g + (m - n));
}

std::uint8_t *take(std::uint32_t n) noexcept
{
    if (n <= 16) {
        if (FreeBlock *b = A.small_free[n]) {
            A.small_free[n] = b->next;
            return reinterpret_cast<std::uint8_t *>(b);
        }
        for (std::uint32_t m = n + min_gran; m <= 16; m++) {
            if (FreeBlock *b = A.small_free[m]) {
                A.small_free[m] = b->next;
                return carve(b, m, n);
            }
        }
    }
    for (FreeBlock **pp = &A.large_free; *pp != nullptr; pp = &(*pp)->next) {
        FreeBlock *b = *pp;
        const std::uint32_t m = b->n;
        if (m == n || m >= n + min_gran) {
            *pp = b->next;
            return n >= large_gran ? carve_high(b, m, n) : carve(b, m, n);
        }
    }
    return nullptr;
}

/* -- marking ----------------------------------------------------------------- */

/* The allocated block that holds address p (at its start or inside), or ngran. */
std::uint32_t find_block(std::uintptr_t p) noexcept
{
    if (p < reinterpret_cast<std::uintptr_t>(A.lo) || p >= reinterpret_cast<std::uintptr_t>(A.hi))
        return A.ngran;
    const std::uint32_t s = prev_start(static_cast<std::uint32_t>((p - reinterpret_cast<std::uintptr_t>(A.lo)) / gran));
    return btest(A.alloc, s) ? s : A.ngran;
}

#if defined(SNAKEHEAD_GC_MINI_MEASURE)
/* SNAKEHEAD_GC_MINI_MEASURE (a measurement, docs/design/moving_gc.md): which blocks a moving
   collector would have to leave in place. A block is pinned by a root when a word of the RAM
   scanned conservatively points into it, by a slot when an untyped slot of a heap object
   does (mark_maybe, scan_block), and by a value when a trace marks a reference it does not
   give the field of (Tracer::mark), which a move could not update; a field (Tracer::edge) and
   the collector's own tables pin nothing. */
enum class Source : std::uint8_t { root, slot, value, precise };
Source source = Source::root;
std::uint32_t pin_root[(SNAKEHEAD_GC_MINI_ARENA / gran + 31) / 32];
std::uint32_t pin_slot[(SNAKEHEAD_GC_MINI_ARENA / gran + 31) / 32];
std::uint32_t pin_value[(SNAKEHEAD_GC_MINI_ARENA / gran + 31) / 32];

struct SourceScope {
    Source saved;
    explicit SourceScope(Source s) noexcept : saved(source) { source = s; }
    ~SourceScope() { source = saved; }
};
#define SNAKEHEAD_MINI_SOURCE(s) const SourceScope source_scope_(Source::s)
#else
#define SNAKEHEAD_MINI_SOURCE(s) ((void)0)
#endif

void mark_word(std::uintptr_t p) noexcept
{
    const std::uint32_t s = find_block(p);
#if defined(SNAKEHEAD_GC_MINI_MEASURE)
    if (s != A.ngran && source != Source::precise)
        bset(source == Source::root ? pin_root : source == Source::slot ? pin_slot : pin_value, s);
#endif
    if (s == A.ngran || btest(A.mark, s))
        return;
    bset(A.mark, s);
    if (A.stack_n < mark_stack_cap)
        A.stack[A.stack_n++] = reinterpret_cast<Object *>(gptr(s));
    else
        A.overflow = true;
}

Object *header_of(std::uint32_t s) noexcept
{
    std::uint8_t *cell = gptr(s);
    return reinterpret_cast<Object *>(btest(A.shifted, s) ? cell + header_after_vtable : cell);
}

void trace_object(Object *o, Tracer &t) noexcept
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

void drain(Tracer &t) noexcept
{
    for (;;) {
        while (A.stack_n > 0) {
            Object *cell = A.stack[--A.stack_n];
            A.stack[A.stack_n] = nullptr;
            trace_object(header_of(gidx(cell)), t);
        }
        if (!A.overflow)
            return;
        /* the mark stack overflowed: trace every marked block again */
        A.overflow = false;
        for (std::uint32_t g = 0; g < A.ngran; g = next_start(g + 1)) {
            if (btest(A.alloc, g) && btest(A.mark, g)) {
                trace_object(header_of(g), t);
                while (A.stack_n > 0) {
                    Object *cell = A.stack[--A.stack_n];
                    A.stack[A.stack_n] = nullptr;
                    trace_object(header_of(gidx(cell)), t);
                }
            }
        }
    }
}

std::size_t scanned = 0;

void scan_range(const void *lo, const void *hi) noexcept
{
    auto a = (reinterpret_cast<std::uintptr_t>(lo) + sizeof(void *) - 1) & ~std::uintptr_t{sizeof(void *) - 1};
    auto e = reinterpret_cast<std::uintptr_t>(hi);
    const auto rlo = reinterpret_cast<std::uintptr_t>(A.region_lo), rhi = reinterpret_cast<std::uintptr_t>(A.region_hi);
    /* the arena is never a root */
    if (a < rhi && e > rlo) {
        if (a < rlo)
            scan_range(reinterpret_cast<const void *>(a), reinterpret_cast<const void *>(rlo));
        if (e > rhi)
            scan_range(reinterpret_cast<const void *>(rhi), reinterpret_cast<const void *>(e));
        return;
    }
    if (e > a)
        scanned += static_cast<std::size_t>(e - a);
    for (; a + sizeof(void *) <= e; a += sizeof(void *)) {
        std::uintptr_t w;
        std::memcpy(&w, reinterpret_cast<const void *>(a), sizeof w);
        mark_word(w);
    }
}

void add_range(const void *lo, const void *hi) noexcept
{
    if (lo < hi)
        scan_range(lo, hi);
}

#if defined(SNAKEHEAD_GC_MINI_LINUX)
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
#if defined(SNAKEHEAD_GC_MINI_LINUX)
    if (port.add_ranges == nullptr) {
#if defined(SNAKEHEAD_GC_MINI_HOST_MALLOC)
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
#else
    (void)sp;
#endif
}

void sweep() noexcept
{
    for (auto &l : A.small_free)
        l = nullptr;
    A.large_free = nullptr;
    std::size_t live = 0, free_b = 0, largest = 0;
    live_objects = 0;
    std::uint32_t g = 0;
    while (g < A.ngran) {
        std::uint32_t end = next_start(g + 1);
        if (btest(A.alloc, g) && btest(A.mark, g)) {
            bclr(A.mark, g);
            live += std::size_t{end - g} * gran;
            live_objects += 1;
            g = end;
            continue;
        }
        /* a run of free and dead blocks becomes one free block */
        const std::uint32_t first = g;
        while (g < A.ngran && !(btest(A.alloc, g) && btest(A.mark, g))) {
            end = next_start(g + 1);
            bclr(A.alloc, g);
            bclr(A.shifted, g);
            if (g != first)
                bclr(A.start, g);
            g = end;
        }
#if defined(SNAKEHEAD_GC_POISON) || defined(SNAKEHEAD_GC_DEBUG) || defined(SNAKEHEAD_DEBUG)
        std::memset(gptr(first), 0xdb, std::size_t{g - first} * gran);
#endif
        free_push(first, g - first);
        free_b += std::size_t{g - first} * gran;
        if (std::size_t{g - first} * gran > largest)
            largest = std::size_t{g - first} * gran;
    }
    A.free_bytes = free_b;
    fig.live_bytes = live;
    fig.free_bytes = free_b;
    fig.largest_free = largest;
}

#if defined(SNAKEHEAD_GC_MINI_MEASURE)
/* What a sliding compaction (every movable live block slid down in address order, over the
   pinned ones) would leave as the largest free block, with the given pins */
std::size_t largest_after_slide(bool slots_pin, std::size_t *pinned_bytes, std::size_t *by_values = nullptr) noexcept
{
    std::size_t largest = 0, pinned = 0;
    std::uint32_t cursor = 0;
    for (std::uint32_t g = 0; g < A.ngran;) {
        const std::uint32_t end = next_start(g + 1);
        if (btest(A.alloc, g) && btest(A.mark, g)) {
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
    if (std::size_t{A.ngran - cursor} * gran > largest)
        largest = std::size_t{A.ngran - cursor} * gran;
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

void mark_and_sweep(const void *sp) noexcept
{
    Tracer t(*detail::current, Tracer::Mode::mark, nullptr);
    scanned = 0;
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
    if (port.add_ranges != nullptr)
        port.add_ranges(&add_range);
    scan_host_ranges(sp);
    drain(t);
    /* objects whose type keeps them, unreached: handed over (Type::keep) */
    for (std::size_t i = 0; i < rescans.n; i++) {
        Object *o = rescans.at(i);
        const std::uint32_t s = find_block(reinterpret_cast<std::uintptr_t>(o));
        if (s == A.ngran || btest(A.mark, s) || o->type == nullptr || o->type->keep == nullptr || !o->type->keep(o))
            continue;
        mark_word(reinterpret_cast<std::uintptr_t>(o));
        drain(t);
        kept.push(o);
    }
    /* the finalizers of the unreached, then the tables cleared of them */
    detail::current->state.in_finalizer = true;
    for (std::size_t i = 0; i < finalizable.n;) {
        Object *o = finalizable.at(i);
        const std::uint32_t s = find_block(reinterpret_cast<std::uintptr_t>(o));
        if (s != A.ngran && btest(A.mark, s)) {
            i++;
            continue;
        }
        if (o->type != nullptr && o->type->finalize != nullptr)
            o->type->finalize(o);
        finalizable.remove_at(i);
    }
    detail::current->state.in_finalizer = false;
    for (std::size_t i = 0; i < rescans.n;) {
        const std::uint32_t s = find_block(reinterpret_cast<std::uintptr_t>(rescans.at(i)));
        if (s != A.ngran && btest(A.mark, s))
            i++;
        else
            rescans.remove_at(i);
    }
#if defined(SNAKEHEAD_GC_MINI_MEASURE)
    measure_moves();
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
__attribute__((noinline)) void collect_spilled() noexcept
{
    std::jmp_buf regs;
#if defined(__GNUC__)
    __builtin_unwind_init();
#endif
    setjmp(regs);
    volatile std::uintptr_t keep = reinterpret_cast<std::uintptr_t>(&regs);
    mark_and_sweep(const_cast<std::uintptr_t *>(&keep));
}

void collect_locked() noexcept
{
    if (collecting || detail::current->state.in_finalizer)
        return;
    ensure_arena();
    collecting = true;
    const std::uint64_t t0 = micros();
    if (port.stop_world)
        port.stop_world();
    collect_spilled();
    if (port.start_world)
        port.start_world();
    const std::uint64_t us = micros() - t0;
    fig.collections += 1;
    fig.last_pause_us = us;
    if (us > fig.longest_pause_us)
        fig.longest_pause_us = us;
    last_stats.collections = fig.collections;
    last_stats.live_bytes = fig.live_bytes;
    last_stats.live_objects = live_objects;
    since_mark = 0;
    collecting = false;
}

}  // namespace

/* -- the API ----------------------------------------------------------------- */

namespace mini {

void set_port(const Port &p) noexcept { port = p; }

bool set_arena(void *mem, std::size_t bytes) noexcept
{
    if (A.ready || bytes < 4096)
        return false;
    init_arena(mem, bytes);
    return true;
}

void mark_maybe(std::uintptr_t word) noexcept
{
    SNAKEHEAD_MINI_SOURCE(slot);
    mark_word(word);
}

void scan_block(const void *p) noexcept
{
    SNAKEHEAD_MINI_SOURCE(slot);
    const std::uint32_t s = find_block(reinterpret_cast<std::uintptr_t>(p));
    if (s == A.ngran)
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
    f.free_bytes = A.free_bytes;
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
    }
    return "?";
}

namespace detail {

Status mini_allocate(Heap &h, std::size_t bytes, void **out) noexcept
{
    if (h.state.in_finalizer) [[unlikely]]
        return Status::in_finalizer;
    std::uint32_t n = static_cast<std::uint32_t>((bytes + gran - 1) / gran);
    if (n < min_gran)
        n = min_gran;
    lock();
    ensure_arena();
    if (bytes > std::size_t{A.ngran} * gran) {
        unlock();
        return Status::out_of_memory;
    }
#if defined(SNAKEHEAD_GC_MINI_LINUX)
    if (stress_every != 0 && ++stress_count % stress_every == 0 && !collecting)
        collect_locked();
#endif
    std::uint8_t *p = take(n);
    if (p == nullptr) {
        collect_locked();
        p = take(n);
    }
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
    const std::uint32_t g = gidx(p);
    const std::uint32_t size = next_start(g + 1) - g;
    bset(A.alloc, g);
    std::memset(p, 0, std::size_t{size} * gran);
    A.free_bytes -= std::size_t{size} * gran;
    h.state.allocated_bytes += std::size_t{size} * gran;
    since_mark += std::size_t{size} * gran;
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
    bset(A.shifted, gidx(cell));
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

void finish_partial(Heap &) noexcept {}
void settle(const Object *) noexcept {}
void log_slow(Heap &, const Object *) noexcept {}
void fail_chunks(std::uint32_t) noexcept {}

}  // namespace detail

Heap::~Heap() noexcept {}

void Tracer::mark(const Object *o) noexcept
{
    marks_ += 1;
    if (o == nullptr)
        return;
    if (mode_ == Mode::mark) {
        SNAKEHEAD_MINI_SOURCE(value);
        mark_word(reinterpret_cast<std::uintptr_t>(o));
    }
    else if (mode_ == Mode::visit)
        visit_(o, context_);
}

void Tracer::edge_at(void *, const Object *o) noexcept
{
    marks_ += 1;
    if (o == nullptr)
        return;
    if (mode_ == Mode::mark) {
        SNAKEHEAD_MINI_SOURCE(precise);   /* a field: a move would update it */
        mark_word(reinterpret_cast<std::uintptr_t>(o));
    } else if (mode_ == Mode::visit) {
        visit_(o, context_);
    }
}

void Tracer::slot(Object **slot) noexcept { edge_at(slot, *slot); }
void Tracer::other(const Object *) noexcept {}

bool contains(Heap &, const void *p) noexcept
{
    return A.ready && find_block(reinterpret_cast<std::uintptr_t>(p)) != A.ngran;
}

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
    collect_locked();
    unlock();
    return Status::ok;
}

Status collect_step() noexcept
{
    ensure_arena();
    /* a collection once a quarter of the arena (or as much as is live) was allocated since the last */
    std::uint64_t due = fig.arena_bytes / 4;
    if (fig.live_bytes > due)
        due = fig.live_bytes;
    if (since_mark >= due)
        return collect();
    return Status::ok;
}

Status collect_until(std::int64_t deadline_ns, BoxReport *report) noexcept
{
    const std::int64_t t0 = now_ns();
    const std::uint64_t before = fig.collections;
    const Status st = collect_step();
    if (report != nullptr) {
        *report = BoxReport{};
        report->box_ns = deadline_ns - t0;
        report->used_ns = now_ns() - t0;
        report->started_mark = report->finished_mark = fig.collections != before;
        report->idle = true;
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
void set_test_mode(bool) noexcept {}

Stats stats() noexcept { return last_stats; }
std::uint64_t allocated_since_mark() noexcept { return since_mark; }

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
    return static_cast<double>(fig.arena_bytes - A.free_bytes) / static_cast<double>(fig.arena_bytes);
}

LogStats log_stats() noexcept { return LogStats{}; }

}  // namespace snakehead::gc

#endif
