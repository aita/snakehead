// SPDX-License-Identifier: MIT
/*
 * Snakehead's garbage collector, snakehead::gc: one heap of collected objects,
 * which a host's C++ may share with the code Snakehead compiles. Snakehead's
 * runtime uses it.
 *
 * - **The heap.** Small objects (up to small_max bytes) come from 64 KiB pages
 *   of one cell size each, in steps of `alignment` bytes; larger ones (large
 *   objects, recorded apart) from pages of a medium size class or from runs of
 *   pages. A page is aligned to its size and starts with bitmaps: which cells
 *   hold an object, which the last mark reached, and which hold an object whose
 *   header follows a vtable pointer. Cells are handed out zeroed.
 * - **The collector.** Incremental, non-moving, tri-colour mark-and-sweep. It
 *   runs only at an idle point: when no frame that may hold a reference in no
 *   root is under way (unrooted_frames() == 0), so the C++ stack is never
 *   scanned. A mark advances a part per collect_step(), paced by allocation;
 *   meanwhile a reference stored into the heap goes through the write barrier
 *   (shade(), or a Ref<T>'s assignment: Dijkstra's insertion barrier) and new
 *   objects start grey. The barrier does not mark: it records what was stored
 *   in the heap's log, and the collector marks from the log in its own steps
 *   (the write barrier, below). The sweep is lazy, a few large objects or
 *   pages per step.
 * - **Objects.** Every object starts with a header (Object) naming its Type:
 *   its size, its trace function (what it refers to), its finalizer (what it
 *   owns outside the heap), an id and an extension pointer. The type is in
 *   the header before the object's constructor runs (Snakehead SPEC.md 5.2 A1):
 *   see set_constructing(). A language binding keeps its own information
 *   about the type (Snakehead's Descriptor: the type's names and ancestors)
 *   behind the extension pointer, which the collector never reads.
 * - **Roots.** What holds objects from outside the heap: a Root (one holder,
 *   linked in while it lives) or a root tracer (a function that traces many).
 * - **Time boxes (S2).** At an idle point the host may run the same work
 *   in a time box instead, collect_until(deadline) (below). How long a box is,
 *   what a frame is and how much of it the collector gets, is the host's (its
 *   pacer).
 * - **Heaps (S1).** All of the above belongs to a Heap. Each thread works
 *   on its current heap, the process's default heap until a Heap::Scope
 *   switches it, so a program with one heap never names one. Several heaps
 *   (one per region, each used by one thread at a time) share nothing: an
 *   object of one heap must not refer to an unshared object of another, which
 *   test mode checks (Status::cross_heap).
 * - **One reserved range and its side table.** Every page of every
 *   heap, the large objects and the shared space come from one reserved range of
 *   address space, and a dense table holds two bytes per 64 KiB page of it: the
 *   id of the heap the page belongs to (0: no heap's; 1: the shared space), and
 *   a bit set while the page may hold promoted objects. So "whose is this
 *   object?" is one load from the table, with no search (detail::entry_of()).
 *   Large objects are cells too: up to medium_max bytes in pages of one cell
 *   size (medium classes), larger ones in runs of pages of their own.
 * - **The shared heap, the store entry and promotion.**
 *   In shared.hpp.
 *
 * Plain C++20 and the standard library, so that a host's C++ can build the
 * collector on its own, from the headers here and src/gc/ (the host's build
 * lists src/gc/gc.cpp, which includes space.inc and shared.inc; it needs none
 * of the rest of the runtime); gc.cpp also reserves, commits and gives back
 * address space, with the system's calls where there are any (VirtualAlloc,
 * mmap), and otherwise (32-bit targets, wasm) takes its pages from the
 * standard allocator. Built for C++ without exceptions: no exceptions, no
 * RTTI, every function noexcept, and a failure is a returned Status (the caller
 * turns it into its own error: Snakehead's runtime faults). A heap is used by one
 * thread at a time, and its collector runs on that thread.
 *
 * **Threads and jobs (Snakehead SPEC.md 5.3).**
 * A job is an isolated world on a Heap of its own, and the caller's heap adopts
 * it at the end (adopt_heap). A thread of a program is a region of shared.hpp
 * (T1): it allocates in a Heap of its own, with no lock, and what another thread
 * can reach is promoted into the shared heap, which the threads collect together
 * (T5; src/gc/world.inc, src/threads.cpp). So a heap is used by one thread at a
 * time in both, but while every thread is stopped, or while its own is blocked,
 * when another thread may mark it. A Root is
 * linked and unlinked by the heap's own thread; a RootCell (shared.hpp) may be
 * let go of by any (T6).
 *
 * **Where it is.** The headers are here (gc.hpp; ref.hpp, Ref<T>, a reference
 * field whose assignment is the write barrier; shared.hpp, the shared heap,
 * promotion and the threads' cycle, SPEC.md 5.3). The implementation is one
 * translation unit, src/gc/gc.cpp with space.inc, shared.inc and world.inc. Its tests are in tests/gc/ (`python
 * runtime/tests/gc/build.py` from snakehead/; --sanitize for ASan and UBSan,
 * --tsan for ThreadSanitizer); benchmarks and the promotion model are built by
 * hand (bench/gc/; see each file). A host that does not compile the
 * runtime builds the collector alone: src/gc/gc.cpp with the include directory
 * runtime/include, -fno-exceptions -fno-rtti, and Threads. The collector
 * includes nothing else of the runtime (a test keeps it so). Snakehead's
 * driver compiles src/gc/gc.cpp itself, with the program's flags, beside the
 * runtime.
 *
 * **The mini collector.** With SNAKEHEAD_GC_MINI defined, the same API is
 * implemented by src/gc/mini.cpp instead (gc.cpp is not built): a small
 * stop-the-world collector for microcontrollers, over one arena, that scans the
 * stacks and the rest of RAM conservatively, so that it may collect inside an
 * allocation (contract rule 2 and 3 are relaxed: a raw pointer anywhere in RAM
 * keeps its object). snakehead/gc/mini.hpp has what is its own (the arena, the
 * ranges it scans, the port's hooks). docs/design/microcontroller.md.
 *
 * **Macros.** The collector's debug checks are on with SNAKEHEAD_GC_DEBUG; it
 * changes nothing the headers declare, so a library built either way links
 * with code built either way. SNAKEHEAD_DEBUG implies it, in gc.cpp as in the
 * runtime's headers: Snakehead's dev builds (unless given `debug = "none"`), and its
 * `--release` builds given `debug-checks`, have the checks and the poisoning.
 *   - SNAKEHEAD_GC_DEBUG: the debug checks (a heap destroyed while current,
 *     allocating in a finalizer, ...), and the poisoning of freed cells below.
 *     Implied by SNAKEHEAD_DEBUG.
 *   - SNAKEHEAD_GC_POISON: freed cells filled with 0xdb (the contract, rule
 *     5). On with SNAKEHEAD_GC_DEBUG; =0 turns it off there, =1 on in a
 *     release build; defined as nothing, it is an error. Off, none of it is
 *     compiled.
 *   - SNAKEHEAD_GC_AHEAD=N: a mark asks memory for the N objects it traces next (8). Read by gc.cpp alone.
 *   - SNAKEHEAD_GC_GENERATIONAL: the process's default heap is collected by generations (gc.cpp, "generations";
 *     gc = "generational" in [build]), in a program without threads: a store then also notes its holder
 *     (changed()). All that link together are built with it or without it.
 *   - SNAKEHEAD_GC_MUTANTS: tests only: parts of the design that a test can
 *     leave out, to show that it fails without them (tests/gc/
 *     test_gc_promotion.cpp).
 *
 * **The contract.** The collector is exact without being told where the C++
 * stack's references are, because its users keep to these rules. Breaking one
 * is a use after free, not a leak.
 *
 * 1. The collector never scans the C++ stack, nor registers, nor any memory it
 *    was not given. It finds live objects only from roots: a Root (one holder,
 *    linked into its heap while it lives) or a root tracer (add_root_tracer():
 *    a function that marks many), and from there through the types' trace
 *    functions.
 * 2. It runs only at idle points, which the host chooses. Nothing collects
 *    behind the caller's back. Allocation never collects. Only these free
 *    objects: collect_step(), collect() and collect_until() on the current
 *    heap; shared_collect_until() on the shared heap (shared.hpp, a unit of
 *    the frame's boundary); and a heap's destruction, which runs the
 *    finalizers of what is left in it and frees it all. The three on the
 *    current heap refuse with Status::not_idle while unrooted_frames() is not
 *    0, that is, while a frame that may hold a reference in no root is under
 *    way. Snakehead's runtime counts script depth there, and an engine runs
 *    its boxes at the frame's boundary. How long a box is, and what a frame
 *    is, is the host's business.
 * 3. A reference held across an idle point must be a Root or be reachable from
 *    a root tracer. Between idle points, raw pointers (T*, Object*) are fine.
 *    Nothing moves and nothing is freed in between. A pointer kept in a C++
 *    local, a static or a container outside the heap across a collect_*()
 *    call may point at freed memory after it.
 * 4. References stored into heap objects go through the write barrier (Ref<T>'s
 *    assignment, or shade()) while a mark may be under way. That is what keeps
 *    an incremental mark from missing an object moved behind it. New objects
 *    start grey, so a freshly made object is safe.
 * 5. Debug builds poison freed cells, so that a broken rule shows at once
 *    instead of reading a dead object's stale bytes. With
 *    SNAKEHEAD_GC_POISON (on with SNAKEHEAD_GC_DEBUG), every free fills with
 *    0xdb:
 *      - the sweep, a freed cell past its free-list link;
 *      - a freed large object, as it becomes a spare;
 *      - the shared cycle's sweep, its cells and its runs;
 *      - a heap's destruction, what was left in it, and the release of an
 *        ended region's pages, the region's own objects.
 *    Allocation zeroes the bytes it hands out; the rest of the cell, past the
 *    object's size, keeps the pattern. A stale header read through a freed
 *    cell names the free list or the pattern, never the dead object's type.
 *    Under AddressSanitizer a freed large object is also poisoned while it
 *    waits as a spare, so a read of it is reported. A build without the debug
 *    checks compiles none of it.
 *
 *    A freed cell is the collector's again, whatever its user poisoned in it
 *    under AddressSanitizer while the object died (a host's test runtime may
 *    poison a finalized object's payload until the collection frees it). In
 *    any build, with or without the pattern, the collector unpoisons a freed
 *    cell before it writes the free-list link or the pattern there, and pages
 *    and runs as they go back to the range.
 *
 * These rules are what make the collector work in WebAssembly, where the stack
 * cannot be scanned. They also keep it from retaining garbage conservatively,
 * because no word of the stack is ever taken for a pointer.
 *
 * Other rules a user keeps:
 *   - A heap is used by one thread at a time, and its collector runs on that
 *     thread (Heap::Scope sets a thread's current heap). This is the model of
 *     Snakehead's jobs and of its threads (the comment above).
 *   - An object's Type is in its header before its constructor runs
 *     (set_constructing()).
 *   - A finalizer may only free what its object owns outside the heap: no
 *     allocating, no linking roots, no running script code (in_finalizer()).
 *   - A type whose objects need work by their user before they are freed (a
 *     Snakehead generator suspended where a cleanup waits) sets Type::keep
 *     (read for types that rescan): at a mark's finish an unreached object it
 *     answers true for is kept, with what it reaches, and handed over
 *     (take_kept(); a root until taken). The test only reads the object; the
 *     user's work runs after the collector returns, where the user chooses,
 *     and the object is freed by a later mark once the test answers false.
 *   - An object of one heap must not refer to an unshared object of another.
 *     Test mode checks it (Status::cross_heap).
 */
#ifndef SNAKEHEAD_GC_GC_HPP
#define SNAKEHEAD_GC_GC_HPP

/* (the generational collector is of a program's own heap that no other thread reaches) */
#if defined(SNAKEHEAD_GC_GENERATIONAL) && (defined(SNAKEHEAD_THREADS) || defined(SNAKEHEAD_GC_STORE_ENTRY) || defined(SNAKEHEAD_GC_MINI))
#undef SNAKEHEAD_GC_GENERATIONAL
#endif
/* A program with threads promotes at every store into a shared holder (SPEC.md 5.3 T7). */
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_GC_STORE_ENTRY)
#define SNAKEHEAD_GC_STORE_ENTRY 1
#endif

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <cstring>

/* The fast paths below are inlined into every caller: MSVC otherwise leaves one
 * called out of line inside another inline function (allocate() of the current
 * heap, calling allocate() of a heap). */
#if defined(_MSC_VER) && !defined(__clang__)
#define SNAKEHEAD_GC_INLINE __forceinline
#else
#define SNAKEHEAD_GC_INLINE __attribute__((always_inline)) inline
#endif

namespace snakehead {
/* snakehead/class/class.hpp (a Type's class; never read here) */
struct Class;
}  // namespace snakehead

namespace snakehead::gc {

/* What a call of the collector reports. */
enum class Status : std::uint8_t {
    ok,
    out_of_memory,  /* the heap could not grow */
    in_finalizer,   /* a finalizer did what it may not (allocate, link a root) */
    not_idle,       /* a collection asked for while unrooted frames are under way */
    bad_layout,     /* an object's header is neither at its cell's start nor at header_after_vtable */
    mark_missed,    /* test mode: the incremental mark missed an object a full mark reaches */
    cross_heap,     /* test mode: the mark reached an object of another heap */
    not_owned,      /* identity(): an object of another heap, or of the shared space */
};

/* A short English text for s ("out of memory"). */
const char *status_text(Status s) noexcept;

struct Object;
class Tracer;

/* A type's trace function: marks what the object refers to (tracer.mark()). */
using TraceFn = void (*)(Object *, Tracer &) noexcept;
/* A type's finalizer: frees what the object owns outside the heap. */
using FinalizeFn = void (*)(Object *) noexcept;
/* A root tracer: marks the objects it holds for its data. */
using RootTracerFn = void (*)(Tracer &, void *) noexcept;
/* A type's trace in pieces, for one whose trace walks an array (a list's
 * elements): marks what the object refers to from element `from` on, stopping
 * once the tracer made at least `max_marks` more marks, and returns the element
 * to go on from, or trace_done when it reached the end. It traces at least one
 * element per call while any is left (at element 0 also what precedes the
 * elements, such as the array's own block), so each call moves on. */
using TraceRangeFn = std::size_t (*)(Object *, Tracer &, std::size_t from, std::uint64_t max_marks) noexcept;
inline constexpr std::size_t trace_done = ~std::size_t{0};
/* A type's keep test (Type::keep): whether an object of it that a mark did not
 * reach is to be handed over to its user (take_kept()) instead of freed, its
 * user having work to do on it first (a generator suspended where a cleanup
 * waits, which its user closes). It runs inside the mark's uncut finish: it
 * only reads the object. */
using KeepFn = bool (*)(const Object *) noexcept;

/* What the collector knows of a type: one per type, never freed while an object
 * of it lives. Whoever defines the type (a host's own C++, or a binding for its
 * own types) defines its Type, and nothing derives from it. A language binding
 * whose code may see objects of the type fills in `extension` with its own
 * information about it (snakehead: its snakehead::Descriptor, the type's names and
 * ancestors); the collector never reads it. */
struct Type {
    std::size_t size = 0;           /* of an object of it, in bytes */
    TraceFn trace = nullptr;        /* null: it refers to no heap object */
    FinalizeFn finalize = nullptr;  /* null: it owns nothing outside the heap */
    /* Its references change without the barrier (a generator's frame): traced
     * again at each mark's end. */
    bool rescan = false;
    std::uint64_t id = 0;           /* the binding's id of the type (0: none) */
    /* The binding's information about the type; null: none, and no binding's
     * code sees objects of it. */
    const void *extension = nullptr;
    /* null: the object is traced whole (trace). Otherwise a time box may trace
     * it in pieces, over several slices; elsewhere it is traced whole, by trace
     * (or, when trace is null, by trace_range to the end). Code that
     * moves its elements without the write barrier (shifting them down over an
     * erased one, sorting, reversing) calls before_move() first. */
    TraceRangeFn trace_range = nullptr;
    /* Its objects are bound to their region (a node, a task, a generator: 
     * N3): never promoted. One referred to from a shared object stays its
     * region's (shared.hpp: the inbound set), and another region's load of it
     * is refused. A type that rescans is region-bound too. */
    bool region_bound = false;
    /* The class of its objects (snakehead::Class, snakehead/class/class.hpp: identity
     * and ancestry), when one class is the type's; null: none, or the class is
     * per object (an engine node keeps its own). The collector never reads it
     * and knows the class only by the declaration above, so this library still
     * depends on nothing but the standard library. */
    const ::snakehead::Class *cls = nullptr;
    /* null: an unreached object of it is freed. Otherwise read for its objects
     * recorded for rescans (a type with `rescan` set; for another it is never
     * called): an unreached one it answers true for is kept, with what it
     * reaches, and handed over (take_kept()). */
    KeepFn keep = nullptr;
    /* T7's lock of an object of it (shared.hpp, LockWord) is a word of its own right after its header, not
     * its cell's in the page's table: a container, whose every operation looks at it. */
    bool own_lock = false;
    /* Not null: called of an object of it once, by the thread that promotes it, before any other can reach it
     * (T7's store entry). A list's hides its length there. */
    void (*on_share)(Object *) noexcept = nullptr;
    /* Each of its references is one word, which a store into a shared object writes with one atomic operation that also
     * gives what was there, to be shaded while a cycle marks: so the shared cycle traces it with no lock, and
     * two tracers at once do no harm. (Read for a type with `trace` and neither `trace_range` nor an own lock.) */
    bool by_words = false;
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    /* Not null: called of an object's copy when it was moved, `by` bytes up, for its pointers into its own cell. */
    void (*moved)(Object *, std::ptrdiff_t by) noexcept = nullptr;
    /* Its objects are never moved: their own code runs, which has their address in no slot (a closure's). */
    bool stays = false;
#endif
};

/* The heap's layout. */
inline constexpr std::size_t alignment = 8;    /* of every object; also the step between cell sizes. (A cell whose size is a multiple of 16 is at
                                                 * one: a page's cells begin at a multiple of 16, and field_align asks no more) */
inline constexpr std::size_t least_cell = 16;  /* so that a page has no more cells, and its bitmaps no more words, than with a step of 16 */
inline constexpr std::size_t small_max = 2048;  /* larger objects are recorded apart (large objects) */
/* A large object up to this size is a cell of a page of its size class: eight
 * classes per doubling up to 4 KiB, then the sizes that split a page's cells
 * into 15 down to 4 with nothing left over. A larger one has a run of pages of
 * its own. */
inline constexpr std::size_t medium_max = 15984;
inline constexpr std::size_t medium_classes = 44;
inline constexpr std::size_t size_classes = small_max / alignment;
inline constexpr std::size_t page_size = 64 * 1024;
inline constexpr std::size_t bitmap_words = page_size / least_cell / 64;
/* The size class of an object of `bytes` bytes (1 to small_max): its cells are of (class + 1) * alignment bytes. */
constexpr std::size_t class_of(std::size_t bytes) noexcept { return ((bytes > least_cell ? bytes : least_cell) - 1) / alignment; }

/* How much the heap holds, after the last collection. */
struct Stats {
    std::uint64_t collections = 0;
    std::uint64_t live_objects = 0;
    std::uint64_t live_bytes = 0;
    std::uint64_t pages = 0;
    /* now, not after the last collection: freed large objects the heap still
     * holds (spares kept for reuse, and ones on their way back to the system) */
    std::uint64_t spare_bytes = 0;
};

namespace detail {

/* The reserved range (gc.cpp): where it starts (0 until it is reserved), and
 * the side table, an entry per 64 KiB page of it: the id of the page's heap in
 * the low bits (no_id: no heap's; shared_id: the shared space; tomb_id: the
 * tombstones of ended regions, never mapped), and mixed_bit while the page may
 * hold promoted objects (the page filter). */
#if UINTPTR_MAX > 0xffffffffu
inline constexpr std::size_t space_pages = std::size_t{1} << 22;  /* 256 GiB of address space */
#else
inline constexpr std::size_t space_pages = std::size_t{1} << 16;  /* the whole address space */
#endif
inline constexpr std::uint16_t id_mask = 0x3fff;
inline constexpr std::uint16_t cont_bit = 0x4000;  /* a page of a run after its first: no object starts in it */
inline constexpr std::uint16_t mixed_bit = 0x8000;
inline constexpr std::uint16_t no_id = 0;
inline constexpr std::uint16_t shared_id = 1;
inline constexpr std::uint16_t tomb_id = 2;
inline constexpr std::uint16_t first_heap_id = 3;
extern std::atomic<std::uintptr_t> space_base;
/* The table's storage: plain words of static storage, so that it is zero with
 * no constructor run and no page of it touched before use (8 MiB of address
 * space on a 64-bit target), read and written as atomics (side_entry();
 * gc.cpp asserts that an atomic 16-bit word is laid out as a plain one). */
struct SideTable {
    std::uint16_t words[space_pages];
};
extern SideTable side_table;


#if defined(__cpp_lib_atomic_ref)
using SideEntry = std::atomic_ref<std::uint16_t>;
SNAKEHEAD_GC_INLINE SideEntry side_entry(std::size_t page) noexcept
{
    return SideEntry(side_table.words[page]);
}
#else
/* (a standard library without std::atomic_ref: the word read as the atomic it is laid out as) */
using SideEntry = std::atomic<std::uint16_t> &;
SNAKEHEAD_GC_INLINE SideEntry side_entry(std::size_t page) noexcept
{
    return reinterpret_cast<std::atomic<std::uint16_t> *>(side_table.words)[page];
}
#endif

/* The side table's entry for the page p points into (0 outside the range, and for null). */
SNAKEHEAD_GC_INLINE std::uint16_t entry_of(const void *p) noexcept
{
    const std::uintptr_t i = (reinterpret_cast<std::uintptr_t>(p) - space_base.load(std::memory_order_relaxed)) >> 16;
    if (i >= space_pages)
        return 0;
    return side_entry(i).load(std::memory_order_relaxed);
}

/* The same, in the one order of the sequentially consistent operations: what a
 * store reads again after its write, against a promotion by another thread
 * (shared.hpp). */
SNAKEHEAD_GC_INLINE std::uint16_t entry_of_ordered(const void *p) noexcept
{
    const std::uintptr_t i = (reinterpret_cast<std::uintptr_t>(p) - space_base.load(std::memory_order_relaxed)) >> 16;
    if (i >= space_pages)
        return 0;
    return side_entry(i).load(std::memory_order_seq_cst);
}

/* A page's bits for promotion and the shared cycle (shared.hpp), made when the
 * page first needs them. */
struct Bits;

enum class PageKind : std::uint8_t {
    small,  /* cells of a small size class */
    block,  /* cells of a medium class: large objects up to medium_max bytes */
    run,    /* one large object, over run_pages pages */
};

struct PageHeader {
    std::uint32_t cell;   /* bytes per cell */
    std::uint32_t cells;  /* cells in the page */
    std::uint64_t swept;  /* the sweep that last passed it (one not swept yet keeps its marks) */
    std::atomic<Bits *> bits;  /* null: no object of it was promoted, made local or reached by the shared cycle */
    std::uint32_t run_pages;   /* pages of the run (1 for the others) */
    PageKind kind;
    std::uint8_t held;         /* a shared page a heap is allocating from */
    std::uint8_t listed;       /* a shared page among those with free cells */
    std::uint8_t handed;       /* a page an ended region handed to the shared heap */
    std::uint32_t used;        /* a page of medium cells: the cells taken (as objects or as spares) */
    std::uint32_t inverse;     /* 2^32 / cell, rounded up (0 for a run): cell_index() */
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    std::uint64_t held_cells;  /* whether the move under way is to leave some of its cells where they are (Generations::stay) */
#endif
    std::uint64_t alloc[bitmap_words];
    std::uint64_t mark[bitmap_words];
    std::uint64_t shifted[bitmap_words];
};
inline constexpr std::size_t page_header = (sizeof(PageHeader) + 15) / 16 * 16;

/* The index of the cell that the byte `offset` after a page's header is in: offset / cell, by a
 * multiplication (a mark computes it for each reference, and a division of a size read from
 * memory is the slowest instruction of it). Exact for every offset in a page: offset < 2^16 and
 * cell < 2^16, so what rounding the inverse up adds, offset / 2^32, is less than 1 / cell. A
 * run has one cell, and an inverse of 0: index 0. */
SNAKEHEAD_GC_INLINE std::size_t cell_index(const PageHeader *pg, std::size_t offset) noexcept
{
    return static_cast<std::size_t>((std::uint64_t{offset} * pg->inverse) >> 32);
}

/* Whether the compiler knows n where it is inlined: it divides by it with a multiplication then, reading no memory. */
SNAKEHEAD_GC_INLINE bool known_size([[maybe_unused]] std::size_t n) noexcept
{
#if defined(__GNUC__)
    return __builtin_constant_p(n) != 0;
#else
    return false;
#endif
}

/* The first `bytes` bytes of a small cell of `cell` bytes set to 0. Where the size is known only at run time and small,
 * four words at a time up to the cell's end, which costs less than a call of memset. */
SNAKEHEAD_GC_INLINE void clear_cell(void *p, std::size_t bytes, std::size_t cell) noexcept
{
    if (known_size(bytes) || cell > 128) {
        std::memset(p, 0, bytes);
        return;
    }
    char *at = static_cast<char *>(p);
    char *const end = at + cell;
    for (std::size_t odd = alignment; odd < 32; odd *= 2)
        if ((cell & odd) != 0) {
            std::memset(at, 0, odd);
            at += odd;
        }
    while (at != end) {
        std::memset(at, 0, 16);
        std::memset(at + 16, 0, 16);
        at += 32;
#if defined(__GNUC__)
        __asm__("" : "+r"(at));  /* (else the compiler makes it the call again) */
#endif
    }
}

/* One size class: the run of cells next to each other that allocation is in, from the cursor to the limit (equal: none),
 * and cells that are free by themselves (gc.cpp, "runs of free cells"). */
/* A run is this many bytes at most (or a few cells). Its cells are counted as allocated when it is taken: a step comes due
 * by as much too early at most, and asks for itself again (decline_step()) with the next run, not with the next object. */
inline constexpr std::size_t run_most = 4096;
struct SizeClass {
    char *cursor = nullptr;
    char *limit = nullptr;
    void *free = nullptr;
};

/* What the inline functions below read of a heap. */
struct State {
    SizeClass classes[size_classes] = {};
    /* The bytes allocated so far (allocated()) are kept as two words: a step of the
     * collector is due once they reach due_at (plan_step() sets it), and to_step is
     * how far they are past it, negative until then: the allocator's one addition
     * says by its sign that a step is due. */
    std::int64_t to_step = 0;
    std::uint64_t due_at = 0;
    std::uint64_t made = 0;   /* how many cells were asked for: to_step counts the bytes of a run as it is found */
    const Type *constructing = nullptr;
    std::uint32_t unrooted_frames = 0;
    /* The heap's id in the side table (0 until its first use). */
    std::uint16_t id = 0;
    /* The object a time box is partway through tracing (Type::trace_range; null: none). */
    const Object *partial = nullptr;
    /* The promoted object the walk is partway through (shared.hpp; null: none). */
    const Object *walk_partial = nullptr;
    bool marking = false;
    bool sweeping = false;
    bool in_finalizer = false;
    /* Nothing in the heap refers to a shared object that could be freed (a job's: set_apart(),
     * shared.hpp): the shared cycle waits for no mark of it. */
    bool apart = false;
    /* A mark is due whatever was allocated (request_mark()). */
    bool mark_asked = false;
    /* The barrier's log (the write barrier, below): where its next entry goes
     * and the end of its chunk. Equal (both null at first) when the next entry
     * needs a chunk; otherwise the entry before the cursor is the last one
     * logged. */
    Object **log_cursor = nullptr;
    Object **log_limit = nullptr;
    /* The holders of stores, one after another (changed()): the generational collector's. */
    const void **stored_cursor = nullptr;
    const void **stored_limit = nullptr;
    const void **stored_base = nullptr;
    bool generational = false;
};

inline std::uint64_t allocated(const State &s) noexcept { return s.due_at + static_cast<std::uint64_t>(s.to_step); }
inline void set_allocated(State &s, std::uint64_t n) noexcept { s.to_step = static_cast<std::int64_t>(n - s.due_at); }

inline std::atomic<bool> cut_wanted{false};  /* cut_steps() */

/* The type of an atomic in thread-local storage that must be constant-initialized. MSVC (19.43) rejects a
 * constinit thread_local that is or holds a std::atomic (C2127): there the value is a plain member, reached
 * as an atomic. */
#if defined(_MSC_VER) && !defined(__clang__)
template <class T>
struct ThreadAtomic {
    T value;
    T load(std::memory_order order = std::memory_order_seq_cst) const noexcept
    {
        return std::atomic_ref<T>(const_cast<T &>(value)).load(order);
    }
    void store(T to, std::memory_order order = std::memory_order_seq_cst) noexcept
    {
        std::atomic_ref<T>(value).store(to, order);
    }
};
#else
template <class T>
using ThreadAtomic = std::atomic<T>;
#endif

#if !defined(SNAKEHEAD_GC_MINI)
/* What a safe point tests (step_wanted()): a step of the thread's current heap may
 * be due. Raised by the allocation that makes one due and by set_step_at(), lowered by
 * settle_step() and decline_step(). A hint: raised for a heap whose step is not due it costs a
 * call, and while a step is due every run of cells that allocation takes raises it. */
#if defined(SNAKEHEAD_THREADS)
/* (A thread that asks all others to stop raises theirs, ask_to_stop(): so a safe point is one test. Who
 * lowers its own looks at the request after, and the one who asks writes that before the flags: one of
 * the two sees the other's.) */
inline constinit thread_local ThreadAtomic<bool> step_due{true};
#elif defined(SNAKEHEAD_NATIVE_MODULE)
extern constinit thread_local bool step_due;   /* the program's, that loads this module */
#else
inline constinit thread_local bool step_due = true;
#endif
/* The flag of the calling thread, raised or lowered. */
SNAKEHEAD_GC_INLINE void set_step_due(bool due) noexcept
{
#if defined(SNAKEHEAD_THREADS)
    if (due) {
        step_due.store(true, std::memory_order_relaxed);
    } else {
        step_due.store(false, std::memory_order_seq_cst);
        if (cut_wanted.load(std::memory_order_seq_cst)) [[unlikely]]
            step_due.store(true, std::memory_order_relaxed);
    }
#else
    step_due = due;
#endif
}
#endif

/* The flag raised if a step of s, the state of the heap this thread uses, is due. */
SNAKEHEAD_GC_INLINE void raise_due([[maybe_unused]] const State &s) noexcept
{
#if !defined(SNAKEHEAD_GC_MINI)
    if (s.to_step >= 0) [[unlikely]]
        set_step_due(true);
#endif
}

/* The allocation at which the next step is due (step_wanted()): written here alone. For a heap
 * another thread uses, that thread sees one due now at its next allocation. */
inline void set_step_at(State &s, std::uint64_t at) noexcept
{
    const std::uint64_t n = allocated(s);
    s.due_at = at;
    s.to_step = static_cast<std::int64_t>(n - at);
    raise_due(s);
}
/* The flag as the current heap's state s has it, once a step of it is planned. */
inline void settle_step([[maybe_unused]] const State &s) noexcept
{
#if !defined(SNAKEHEAD_GC_MINI)
    set_step_due(s.to_step >= 0);
#endif
}

/* The rest of a heap: its pages, roots, grey stack and sweep (gc.cpp). */
struct Records;

}  // namespace detail

/* The bytes of the reserved range, which every heap's objects share: no single
 * object larger than this can ever be allocated (out_of_memory). */
inline constexpr std::uint64_t space_bytes = std::uint64_t{detail::space_pages} * page_size;

/* A heap of collected objects, with its own roots and its own collector. The
 * functions below work on the calling thread's current heap (current_heap()).
 * A heap is used by one thread at a time (the comment at the top); destroying one (never the current
 * heap of any thread; checked when SNAKEHEAD_GC_DEBUG is defined) runs the finalizers
 * of the objects still in it and frees its memory. A Root still linked to it is
 * cut loose (unlinking it later is harmless), but what it holds is gone. */
struct Heap {
    constexpr Heap() noexcept = default;
    ~Heap() noexcept;
    Heap(const Heap &) = delete;
    Heap &operator=(const Heap &) = delete;

    /* Makes a heap the calling thread's current heap while it lives. */
    class Scope;

    /* (the collector's own; made at the heap's first use) */
    detail::State state;
    detail::Records *records = nullptr;
};

namespace detail {

/* The process's default heap: never destroyed, so roots unlinked at exit find it. */
union DefaultHeap {
    Heap heap;
    constexpr DefaultHeap() noexcept : heap() {}
    ~DefaultHeap() noexcept {}
};
extern DefaultHeap the_default_heap;

/* The calling thread's current heap. Constant-initialized: reaching it is a
 * thread-local load, with no guard. */
#if defined(SNAKEHEAD_GC_MINI)
/* The mini collector (src/gc/mini.cpp) has one heap, which the program's threads
 * share (they stop for its collections): a plain global. */
inline constinit Heap *current = &the_default_heap.heap;
Status mini_allocate(Heap &h, std::size_t bytes, void **out) noexcept;
#elif defined(SNAKEHEAD_NATIVE_MODULE)
extern constinit thread_local Heap *current;
#else
inline constinit thread_local Heap *current = &the_default_heap.heap;
#endif

#if !defined(SNAKEHEAD_GC_MINI)
/* How many heaps of the process have a mark under way: with none, which is nearly always, a store asks no more than this one word
 * at a fixed address, and not the heap it is in. It is counted with set_marking(), which alone writes State::marking, so a
 * heap that marks is in it, whichever thread began the mark and whichever uses the heap now (a job's, a region's whose thread is stopped,
 * a host's threads by turns): what hands a heap over hands this over too, and the others' counts take only their own away. A copy of the flag in each
 * thread would not do: another thread changes the flag. A heap that is counted and marks no more costs the stores a second test. */
inline constinit std::atomic<std::uint32_t> heaps_marking{0};
#if defined(SNAKEHEAD_DEBUG) || defined(SNAKEHEAD_GC_STRESS)
[[noreturn]] void mark_not_counted() noexcept;   /* gc.cpp: a heap marks and is not in the count (the fatal error) */
#endif
#endif

/* A mark of h begins or ends. */
SNAKEHEAD_GC_INLINE void set_marking(Heap &h, bool marking) noexcept
{
#if !defined(SNAKEHEAD_GC_MINI)
    if (marking && !h.state.marking)
        heaps_marking.fetch_add(1, std::memory_order_relaxed);
    else if (!marking && h.state.marking) {
        [[maybe_unused]] const std::uint32_t before = heaps_marking.fetch_sub(1, std::memory_order_relaxed);
#if defined(SNAKEHEAD_DEBUG) || defined(SNAKEHEAD_GC_STRESS)
        if (before == 0) [[unlikely]]   /* (its mark began with a write past this function: the stores were not told) */
            mark_not_counted();
#endif
    }
#endif
    h.state.marking = marking;
}
/* Whether the current heap may be marking: no is certain, yes is for State::marking to say. */
SNAKEHEAD_GC_INLINE bool may_mark() noexcept
{
#if !defined(SNAKEHEAD_GC_MINI)
    const bool some = heaps_marking.load(std::memory_order_relaxed) != 0;
#if defined(SNAKEHEAD_DEBUG) || defined(SNAKEHEAD_GC_STRESS)
    if (!some && current->state.marking) [[unlikely]]
        mark_not_counted();
#endif
    return some;
#else
    return current->state.marking;
#endif
}
/* Whether it marks. */
SNAKEHEAD_GC_INLINE bool current_marks() noexcept { return may_mark() && current->state.marking; }

/* Memory of `bytes` bytes was taken from h's room. */
SNAKEHEAD_GC_INLINE void count_allocated(Heap &h, std::size_t bytes) noexcept
{
    h.state.to_step += static_cast<std::int64_t>(bytes);
    raise_due(h.state);
}

Status allocate_slow(Heap &h, std::size_t bytes, void **out) noexcept;
/* a cell of more than small_max bytes, zeroed but for `size` of them after the first `from` */
Status allocate_large(Heap &h, std::size_t bytes, std::size_t from, std::size_t size, void **out) noexcept;
void taken_while_sweeping(Heap &h, PageHeader *page, std::size_t cell) noexcept;
Status note_shifted(Heap &h, void *cell, std::size_t offset) noexcept;
Status note_rescan(Heap &h, Object *o) noexcept;
Status note_finalizable(Heap &h, Object *o) noexcept;
void finish_partial(Heap &h) noexcept;
std::size_t partial_from(Heap &h) noexcept;
void restart_partial(Heap &h) noexcept;
void settle(const Object *o) noexcept;
void log_slow(Heap &h, const Object *o) noexcept;
void stored_slow(State &s, const void *holder) noexcept;
#if defined(_MSC_VER)
__declspec(noinline)
#else
[[gnu::cold]] [[gnu::noinline]]
#endif
void shade_now(const Object *o) noexcept;
/* Tests: the next n allocations of a chunk (of a log or a grey stack, of any
 * heap) fail, as with no memory left. */
void fail_chunks(std::uint32_t n) noexcept;

inline PageHeader *page_of(const void *p) noexcept
{
    return reinterpret_cast<PageHeader *>(reinterpret_cast<std::uintptr_t>(p) & ~(page_size - 1));
}

}  // namespace detail

/* The process's default heap: every thread's current heap until a Scope switches it. */
inline Heap &default_heap() noexcept { return detail::the_default_heap.heap; }

/* The calling thread's current heap. */
inline Heap &current_heap() noexcept { return *detail::current; }

class Heap::Scope {
public:
    explicit Scope(Heap &heap) noexcept : outer_(detail::current) { enter(&heap); }
    ~Scope() noexcept { enter(outer_); }
    Scope(const Scope &) = delete;
    Scope &operator=(const Scope &) = delete;

private:
    static void enter(Heap *h) noexcept
    {
#if defined(SNAKEHEAD_GC_MINI_STEPS)
        /* (one collector for them all: what a store and a safe point ask of the heap they are in goes along) */
        const detail::State &from = detail::current->state;
        h->state.marking = from.marking;
        h->state.sweeping = from.sweeping;
        h->state.partial = from.partial;
        h->state.due_at = from.due_at;
        h->state.to_step = from.to_step;
#endif
        detail::current = h;
#if !defined(SNAKEHEAD_GC_MINI)
        detail::set_step_due(true);  /* (this heap's may be: the next safe point asks it) */
#endif
    }
    Heap *outer_;
};

namespace detail {

/* The write barrier while h marks (called only then): o (or null) joins h's
 * log, unless it is the entry just made. Three compares and two stores in the
 * common case, and nothing read of o: kept this small because a store's
 * cost in a loop over cold objects is how many of its iterations the processor
 * holds at once, and every instruction here takes from that (out of line, with
 * a count kept beside the cursor, it cost such a loop 15-25 ns a store). */
SNAKEHEAD_GC_INLINE void log_store(Heap &h, const Object *o) noexcept
{
    State &s = h.state;
    Object **at = s.log_cursor;
    if (at == s.log_limit) [[unlikely]] {
        log_slow(h, o);  /* a chunk is needed (or the log is at its limit) */
        return;
    }
    if (o == nullptr || at[-1] == o)
        return;
    *at = const_cast<Object *>(o);
    s.log_cursor = at + 1;
}

}  // namespace detail

#if defined(SNAKEHEAD_GC_STORE_ENTRY)
/* The header's word in a program with threads: the type, and in its lowest bit (a Type is aligned past it)
 * whether the object may be shared. The bit is set where the object is promoted, before the store that lets another
 * thread reach it (after the page's bitmap says so, which nobody asks of an object that he cannot reach), so a thread that has a reference to a shared object
 * reads it set with no order of its own, and an object whose bit is clear is no other thread's to touch. It
 * stays set when a shared cycle gives the object back to its region: the page's bitmap says what is, the
 * bit only what cannot be. */
#if defined(__SANITIZE_THREAD__)
#define SNAKEHEAD_GC_TSAN 1
#elif defined(__has_feature)
#if __has_feature(thread_sanitizer)
#define SNAKEHEAD_GC_TSAN 1
#endif
#endif
class TypeWord {
public:
    constexpr TypeWord(const Type *t) noexcept : word_(t) {}
    /* a copy of an object is an object of its own */
    TypeWord(const TypeWord &other) noexcept : word_(other.get()) {}
    /* (one object's fields assigned to another whole, as copy.copy does it with a new object: that one's own type
     * and its own bit stay) */
    TypeWord &operator=(const TypeWord &) noexcept { return *this; }
    ~TypeWord() = default;

    /* (The type of a shared object may be replaced beside this read: a list of Anys that typed code takes. Either type is right for
     * who reads it here, as what it goes on with is asked again under the object's lock. The read is one of a whole word on every
     * machine; written as an atomic one it could not be joined with the next, so that only ThreadSanitizer is told so.) */
#if defined(SNAKEHEAD_GC_TSAN)
    SNAKEHEAD_GC_INLINE const Type *get() const noexcept { return get_beside(); }
#else
    SNAKEHEAD_GC_INLINE const Type *get() const noexcept
    {
        return reinterpret_cast<const Type *>(reinterpret_cast<std::uintptr_t>(word_) & ~std::uintptr_t{1});
    }
#endif
    /* get() of an object that another region's thread may be promoting (set_shared()) */
    const Type *get_beside() const noexcept
    {
        return reinterpret_cast<const Type *>(reinterpret_cast<const std::atomic<std::uintptr_t> *>(&word_)->load(std::memory_order_relaxed) & ~std::uintptr_t{1});
    }
    SNAKEHEAD_GC_INLINE operator const Type *() const noexcept { return get(); }
    SNAKEHEAD_GC_INLINE const Type *operator->() const noexcept { return get(); }
#if defined(SNAKEHEAD_GC_TSAN)
    bool may_be_shared() const noexcept { return (reinterpret_cast<const std::atomic<std::uintptr_t> *>(&word_)->load(std::memory_order_relaxed) & 1) != 0; }
#else
    SNAKEHEAD_GC_INLINE bool may_be_shared() const noexcept { return (reinterpret_cast<std::uintptr_t>(word_) & 1) != 0; }
#endif
    void replace(const Type *t) noexcept   /* (a shared object's beside readers: hence the atomic store) */
    {
        if (!may_be_shared())
            word_ = t;
        else
            reinterpret_cast<std::atomic<std::uintptr_t> *>(&word_)->store(reinterpret_cast<std::uintptr_t>(t) | 1, std::memory_order_release);
    }
    /* (by whoever promoted the object, one thread: its region's own at a store of Snakehead's. A load check of the
     * other store entry may have another region's thread do it, beside readers: hence the atomic store.) */
    void set_shared() noexcept
    {
        static_assert(sizeof(std::atomic<std::uintptr_t>) == sizeof word_);
        reinterpret_cast<std::atomic<std::uintptr_t> *>(&word_)->store(reinterpret_cast<std::uintptr_t>(word_) | 1, std::memory_order_relaxed);
    }

private:
    const Type *word_;
};
inline void replace_type(TypeWord &word, const Type *t) noexcept { word.replace(t); }
inline const Type *type_beside(const TypeWord &word) noexcept { return word.get_beside(); }
#else
using TypeWord = const Type *;
inline void replace_type(TypeWord &word, const Type *t) noexcept { word = t; }
inline const Type *type_beside(const TypeWord &word) noexcept { return word; }
#endif

/* The header every heap object starts with (after a vtable pointer, for a type
 * with virtual functions: at header_after_vtable). Its constructor takes the
 * type from set_constructing(), so that neither a derived type's
 * value-initialization nor its constructor clears what the allocator's caller
 * wrote in first.
 *
 * 8-aligned, the widest alignment of a field (a 64-bit integer, a double), on
 * every target: so every class between the header and an object's type has the
 * header's alignment, and a class with virtual functions over one without puts
 * that base, and the header with it, at the same place whatever the base's
 * fields. Without it a 32-bit target (wasm32, 32-bit ARM, 32-bit MSVC), where
 * a pointer is 4 bytes but a 64-bit field 8-aligned, put the header at 4 or 8
 * depending on the fields of the base. A heap type may not be more aligned than
 * this (Snakehead's make() checks it). */
struct alignas(8) Object {
    TypeWord type;

    Object() noexcept : type(detail::current->state.constructing) {}
    /* An object in static storage, outside every heap: the collector passes it by, so it
     * refers to nothing in one. */
    constexpr explicit Object(const Type *t) noexcept : type(t) {}
};

/* Where the header sits in an object with a vtable pointer: after the pointer,
 * at the header's alignment (8 on 32-bit and 64-bit targets alike). */
inline constexpr std::size_t header_after_vtable =
    (sizeof(void *) + alignof(Object) - 1) / alignof(Object) * alignof(Object);

/* Marks objects reached in one heap (the current one by default): kept, and
 * traced in turn. Pointers to memory outside the heap and null are ignored; a
 * shared object (shared.hpp) is shaded for the shared cycle instead; in test
 * mode, an unshared object of another heap is a violation (cross_heap).
 *
 * The collector hands its own tracer to the trace functions. A tracer made
 * outside the collector (the first two constructors) is the write barrier's,
 * for a binding whose barrier traces a value (Snakehead's shaded()): its mark() is
 * shade() on its heap, so it records the object while a mark is under way and
 * does nothing otherwise.
 *
 * A type's trace function is also what walks a promoted object and what the
 * shared cycle traces with (the tracer is then in another mode, and mark() does
 * that mode's work), so it must do nothing but call mark() or slot() for each
 * reference. */
class Tracer {
public:
    /* What mark() does: marks for a heap's collector; settles the references
     * of a promoted object (the walk); traces for the shared cycle; collects
     * the references (test mode's check of a stored graph); shades the shared
     * objects referred to (before_move() during a shared cycle); hands each
     * object to a function (a visiting tracer, below); or is the write barrier
     * (above); or rewrites each field given to edge() with where its object
     * moves (the mini collector's compaction, docs/design/moving_gc.md). */
    enum class Mode : std::uint8_t { mark, settle, shared, collect, shade, visit, barrier, update, move };
    /* What a visiting tracer hands each object to. */
    using VisitFn = void (*)(const Object *o, void *data) noexcept;

    Tracer() noexcept : heap_(detail::current), mode_(Mode::barrier) {}
    explicit Tracer(Heap &heap) noexcept : heap_(&heap), mode_(Mode::barrier) {}
    Tracer(Heap &heap, Mode mode, void *context) noexcept : heap_(&heap), mode_(mode), context_(context) {}
    /* A tracer that marks nothing: each object (not null) a trace function marks
     * with it goes to visit(o, data) instead, whatever heap it is in: what an
     * object refers to, for a host that checks an object's references
     * (runtime/tests/gc/test_gc_heaps.cpp uses it). */
    Tracer(VisitFn visit, void *data) noexcept : heap_(nullptr), mode_(Mode::visit), context_(data), visit_(visit) {}
    /* What this trace is for (a trace that checks what it follows checks while it marks). */
    Mode mode() const noexcept { return mode_; }
    /* Whether it asks for what an object refers to that is not shared yet: a trace of many may pass the shared ones over
     * by their headers. */
    bool promotes() const noexcept { return mode_ == Mode::collect; }
    void mark(const Object *o) noexcept;
    /* mark(*slot), for a reference field other threads may store into (it is
     * read as an atomic), and one the shared cycle may overwrite with a
     * tombstone when it refers into an ended region (shared.hpp). */
    void slot(Object **slot) noexcept;
    /* mark() of the object a reference field refers to, given the field itself:
     * what a trace function calls for each field it holds a reference in. A
     * collector that moves objects (the mini collector's compaction,
     * docs/design/moving_gc.md) rewrites the field when the object moves; the
     * others only mark. The field holds a pointer to the object or into it (a
     * T* of a type with a vtable points before the header). A trace calls
     * mark() for a reference held anywhere else (a value computed on the way),
     * and the mini collector then leaves the object in place. */
    template <class T>
    void edge(T *const &field) noexcept
    {
#if defined(SNAKEHEAD_GC_STORE_ENTRY) && defined(__cpp_lib_atomic_ref)
        /* (a program with threads: another one may be storing into the field) */
        T *const o = std::atomic_ref<T *>(const_cast<T *&>(field)).load(std::memory_order_acquire);
        mark(o);
        return;
#endif
        edge_at(const_cast<void *>(static_cast<const void *>(&field)), field);
    }
    /* not a field: mark() */
    template <class T>
    void edge(T *&&) = delete;
#if defined(SNAKEHEAD_GC_MINI)
    void edge_at(void *field, const Object *o) noexcept;
#elif defined(SNAKEHEAD_GC_GENERATIONAL)
    void edge_at(void *field, const Object *o) noexcept
    {
        if (mode_ == Mode::move) [[likely]]
            move_edge(field, o);
        else
            mark(o);
    }
#else
    void edge_at(void *, const Object *o) noexcept
    {
        if (o != nullptr)
            mark(o);
    }
#endif
    /* edge() of a 64-bit field that holds a reference with a tag in its low bits:
     * when (field & mask) == tag, the field is an object's address plus tag
     * (snakehead's int word: a big integer's Big at its address + 1,
     * docs/design/integers.md), and the object is marked, and rewritten when it
     * moves, as edge() does; otherwise the field holds no reference (a small
     * integer) and nothing happens. The address fits the field's low bits on a
     * 32-bit target too; the high bits stay as they are. */
    void tagged_edge(std::uint64_t &field, std::uint64_t mask, std::uint64_t tag) noexcept
    {
        if ((field & mask) == tag)
            tagged_edge_at(field, tag);
    }
    void tagged_edge(std::int64_t &field, std::uint64_t mask, std::uint64_t tag) noexcept
    {
        tagged_edge(reinterpret_cast<std::uint64_t &>(field), mask, tag);
    }
#if defined(SNAKEHEAD_GC_MINI)
    void tagged_edge_at(std::uint64_t &field, std::uint64_t tag) noexcept;
#else
    void tagged_edge_at(std::uint64_t &field, std::uint64_t tag) noexcept
    {
#if defined(SNAKEHEAD_GC_GENERATIONAL)
        if (mode_ == Mode::move) [[likely]] {
            move_edge(&field, reinterpret_cast<const Object *>(static_cast<std::uintptr_t>(field - tag)));
            return;
        }
#endif
        mark(reinterpret_cast<const Object *>(static_cast<std::uintptr_t>(field - tag)));
    }
#endif
    /* mark(o) where o, if it is still what the reference was made of, is an object of the type `t`:
     * nothing happens for an address that is no longer one's. release() takes a cell back at once,
     * while a slot of a compiled function's frame, or a field of a generator's, that held the object
     * may keep its address until it is written again. By then the cell may hold an object of another
     * type (one with a vtable has its header after it), or the page be laid out for cells of another
     * size, the address in the middle of one. So the address must be the start of an allocated cell
     * that holds `t` itself; what passes is an object of that type, which a mark may always keep. */
    void mark_as(const Object *o, const Type *t) noexcept;
    /* tagged_edge() of a reference to an object of the type `t`, which may be such an old one. */
    void tagged_edge_as(std::int64_t &field, std::uint64_t mask, std::uint64_t tag, const Type *t) noexcept
    {
        auto &word = reinterpret_cast<std::uint64_t &>(field);
        if ((word & mask) != tag)
            return;
#if defined(SNAKEHEAD_GC_MINI)
        (void)t;  /* (its release() does nothing) */
        tagged_edge_at(word, tag);
#else
#if defined(SNAKEHEAD_GC_GENERATIONAL)
        if (mode_ == Mode::move) {
            move_as(&field, reinterpret_cast<const Object *>(static_cast<std::uintptr_t>(word - tag)), t);
            return;
        }
#endif
        mark_as(reinterpret_cast<const Object *>(static_cast<std::uintptr_t>(word - tag)), t);
#endif
    }
    /* The calls of mark() and slot() so far: the work a time box counts. */
    std::uint64_t marks() const noexcept { return marks_; }

private:
    void other(const Object *o) noexcept;
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    void move_edge(void *field, const Object *o) noexcept;
    void move_as(void *field, const Object *o, const Type *t) noexcept;
#endif

    Heap *heap_;
    std::uint64_t marks_ = 0;
    Mode mode_ = Mode::mark;
    void *context_ = nullptr;
    VisitFn visit_ = nullptr;
};

/* Whether p points into memory of heap h: one of its pages or large objects. Read
 * by h's thread, or between frames (S1: a heap is used by one thread at a time). */
bool contains(Heap &h, const void *p) noexcept;

/* The current heap's next safe point that steps comes within `bytes` allocated. */
inline void step_within(std::uint64_t bytes) noexcept
{
    detail::State &s = detail::current->state;
    const std::uint64_t at = detail::allocated(s) + bytes;
    if (s.due_at > at)
        detail::set_step_at(s, at);
}

/* An object's identity number (Snakehead's id()): the same for the object's whole
 * life, and never that of another object alive at the same time; an object that
 * dies may leave its number to one made later, as CPython's id() may. It is not
 * the object's address, so that a collector that moves objects keeps it: the
 * number is given at the first ask and kept in a table of the object's heap,
 * keyed by address. The table is the heap's own, read and written by the
 * thread using the heap with no lock (S1); the numbers come from a counter of
 * the process in blocks, one atomic add per block of 4096 numbers; a mark's end
 * drops the entries of the objects it did not reach, and adopt_heap() takes the
 * adopted heap's. A collector that moves an object rewrites its entry's key.
 *
 * Of an object of the current heap: an odd number. Of memory outside every
 * heap (an object in its function's frame, Snakehead SPEC.md 5.1, which never
 * moves and dies with its frame): its address, which is even (an object is
 * aligned), so the two never meet. Of an object of another heap or of the
 * shared space: Status::not_owned (the region model's promotion, shared.hpp,
 * is not covered: Snakehead's code makes no such object). */
[[nodiscard]] Status identity(const Object *o, std::uint64_t *out) noexcept;

/* Gives back at once the cell of an object that nothing holds any more (eager
 * freeing, the integers note's section 7): `p` points into the object, which has
 * no finalizer, is not rescanned and is not shared. A small cell of the current
 * heap goes to its size class's free list, a large object's cell to its medium
 * class (a run's pages to the range); anything else (a cell of another heap or
 * none, a promoted page) is left to the collector, and so is everything while a
 * mark or a sweep is under way. The caller's whole promise is
 * that nothing reads the object again: freeing early is never needed for
 * correctness, only for memory. One mutator thread per heap (S1). */
void release(const void *p) noexcept;
#if defined(SNAKEHEAD_GC_GENERATIONAL)
/* C has the address p from here on: the object of the heap that it is in, if any, is not moved any more. */
void keep_still(const void *p) noexcept;
#endif

/* -- allocation ------------------------------------------------------------ */

#if defined(SNAKEHEAD_GC_STRESS)
namespace detail {
/* The allocations this thread asked for, in the stress mode alone: what a statement said to make nothing is
 * tested against (snakehead::shadow::said_quiet). */
#if defined(SNAKEHEAD_NATIVE_MODULE)
extern constinit thread_local std::uint64_t allocations;
#else
inline constinit thread_local std::uint64_t allocations = 0;
#endif
}
#endif

namespace detail {
/* Whether a new object has to be told to the mark under way (adopt()). */
SNAKEHEAD_GC_INLINE bool logs_new(const State &s) noexcept
{
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    return s.marking && !s.generational;  /* (that one finds them by the runs they were made in) */
#else
    return s.marking;
#endif
}
}  // namespace detail

#if !defined(SNAKEHEAD_GC_MINI)
namespace detail {
/* The common case of allocate(): the next cell of the run that the class of `bytes` (1 to small_max) allocates from, its
 * contents what they were; null where allocate_slow() has to find a run. The run's cells were marked taken, and their bytes
 * counted, as it was found: nothing else is written here. */
SNAKEHEAD_GC_INLINE void *take_cell(Heap &heap, std::size_t bytes) noexcept
{
    const std::size_t k = class_of(bytes);
    SizeClass &c = heap.state.classes[k];
    char *const p = c.cursor;
    if (p == c.limit) [[unlikely]]
        return nullptr;
#if defined(__clang__)
    __builtin_assume(p != nullptr);  /* (with no run both are null: the caller's test is this one) */
#endif
    c.cursor = p + (k + 1) * alignment;
    heap.state.made += 1;
    return p;
}

/* Whether a mark or a sweep is under way, in one test. */
SNAKEHEAD_GC_INLINE bool collecting(const State &s) noexcept
{
    static_assert(offsetof(State, sweeping) == offsetof(State, marking) + 1);
    std::uint16_t both;
    std::memcpy(&both, reinterpret_cast<const char *>(&s) + offsetof(State, marking), sizeof both);
    return both != 0;
}
}  // namespace detail
#endif

/* A zeroed cell of `bytes` bytes (at least 1) into *out, aligned to
 * `alignment`; out_of_memory when the heap cannot grow, in_finalizer while a
 * finalizer runs (checked when SNAKEHEAD_GC_DEBUG is defined). Inline: for a constant
 * size the class is chosen at compile time, and the common case takes a freed
 * cell or bumps a pointer. The object built in it is then given to adopt().
 * Zeroed false: only its first `head` bytes are, and the caller writes the rest, before the collector can
 * read it. */
template <bool Zeroed = true>
[[nodiscard]] SNAKEHEAD_GC_INLINE Status allocate(Heap &heap, std::size_t bytes, void **out, [[maybe_unused]] std::size_t head = 0) noexcept
{
#if defined(SNAKEHEAD_GC_STRESS)
    detail::allocations += 1;
#endif
#if defined(SNAKEHEAD_GC_MINI)
    return detail::mini_allocate(heap, bytes, out);
#else
#if defined(SNAKEHEAD_GC_DEBUG)
    if (heap.state.in_finalizer) [[unlikely]]
        return Status::in_finalizer;
#endif
    if (bytes == 0)
        bytes = 1;
    if (bytes > small_max)
        return detail::allocate_slow(heap, bytes, out);
    void *p = detail::take_cell(heap, bytes);
    if (p == nullptr) [[unlikely]]
        return detail::allocate_slow(heap, bytes, out);
    if constexpr (Zeroed)
        detail::clear_cell(p, bytes, (class_of(bytes) + 1) * alignment);
    else
        std::memset(p, 0, head);
    *out = p;
    return Status::ok;
#endif
}

/* allocate() of an object that holds text: the `size` bytes after the first `from`, which the caller
 * writes at once, all of them, may be left as they are. (To clear a long text first costs as much as to copy it.) */
[[nodiscard]] SNAKEHEAD_GC_INLINE Status allocate_text(Heap &heap, std::size_t bytes, std::size_t from, std::size_t size, void **out) noexcept
{
#if !defined(SNAKEHEAD_GC_MINI) && !defined(SNAKEHEAD_GC_DEBUG) && !defined(SNAKEHEAD_GC_STRESS)
    if (bytes > small_max)
        return detail::allocate_large(heap, bytes, from, size, out);
#endif
    (void)from, (void)size;
    return allocate(heap, bytes, out);
}

/* The type of the object being constructed: Object's constructor takes it. The
 * allocator's caller writes the type into the zeroed cell, sets this around the
 * constructor and restores the outer value after (a constructor's argument may
 * build another object first). Code that unwinds a constructor (a fatal
 * error's longjmp) sets it back to null. */
inline const Type *constructing() noexcept { return detail::current->state.constructing; }
inline void set_constructing(const Type *t) noexcept { detail::current->state.constructing = t; }
inline const Type *constructing(const Heap &heap) noexcept { return heap.state.constructing; }
inline void set_constructing(Heap &heap, const Type *t) noexcept { heap.state.constructing = t; }

/* A new object, before its constructor runs: `cell` as allocate() gave it, `o`
 * its header inside (at the start, or at header_after_vtable), with o->type
 * written. Records it for rescans and finalizers, and while a mark is under way
 * puts it in the barrier's log, so that it is marked and traced before the mark
 * ends. bad_layout when the header is elsewhere. */
[[nodiscard]] SNAKEHEAD_GC_INLINE Status adopt(Heap &heap, void *cell, Object *o) noexcept
{
    const auto offset = static_cast<std::size_t>(reinterpret_cast<char *>(o) - static_cast<char *>(cell));
    if (offset != 0) {
#if !defined(SNAKEHEAD_GC_MINI)
        if (detail::PageHeader *pg = detail::page_of(cell); pg->kind == detail::PageKind::small && offset == header_after_vtable) [[likely]] {
            const std::size_t i = detail::cell_index(pg, static_cast<std::size_t>(static_cast<char *>(cell) - reinterpret_cast<char *>(pg)) - detail::page_header);
            pg->shifted[i >> 6] |= std::uint64_t{1} << (i & 63);
        } else
#endif
        {
            const Status st = detail::note_shifted(heap, cell, offset);
            if (st != Status::ok)
                return st;
        }
    }
    const Type *t = o->type;
    if (t->rescan) {
        const Status st = detail::note_rescan(heap, o);
        if (st != Status::ok)
            return st;
    }
    if (t->finalize != nullptr) {
        const Status st = detail::note_finalizable(heap, o);
        if (st != Status::ok)
            return st;
    }
    if (detail::logs_new(heap.state)) [[unlikely]]
        detail::log_store(heap, o);
    return Status::ok;
}

/* allocate() and adopt() on the current heap (the overloads above take it, so a
 * caller making an object reaches the current heap once). */
[[nodiscard]] SNAKEHEAD_GC_INLINE Status allocate(std::size_t bytes, void **out) noexcept
{
    return allocate(*detail::current, bytes, out);
}
[[nodiscard]] SNAKEHEAD_GC_INLINE Status adopt(void *cell, Object *o) noexcept
{
    return adopt(*detail::current, cell, o);
}

/* -- the write barrier ------------------------------------------------------- */

/* Whether a mark is under way (a store into the heap must then shade what it stores). */
inline bool marking() noexcept { return detail::current_marks(); }
/* The first half of that question, one word: false when no mark is under way in any heap. Where it is true, ask on (shade(),
 * and a tracer of the barrier, do). */
inline bool may_mark() noexcept { return detail::may_mark(); }

/* The write barrier: o (or null) was just stored into a heap object or a root
 * the collector does not rescan. While a mark is under way it is recorded in
 * the heap's log, and the collector marks it from there before the mark ends,
 * so the mark cannot miss it. Ref<T> (ref.hpp) calls it on every assignment.
 *
 * The store itself reads nothing of o: not its page's header, not its mark.
 * (Marking it at once cost a store two cache misses when what it stored was
 * cold, gc_barrier.cpp's load.) The append is inline, through two words
 * of the heap's state (detail::log_store()); a binding with a barrier of its
 * own makes that barrier a call of shade(), or marks with a tracer it makes
 * itself (Tracer, above), which is a call out of line. What the log costs
 * instead:
 *
 * - The collector's steps mark the entries (collect_step(), collect_until():
 *   the log first, then the grey objects), a batch at a time with the page
 *   headers prefetched, and a mark's end marks all that are left.
 * - The log and the grey objects take turns while both wait: half of a
 *   step's budget each, alternate slices of the boxes (the turn is kept from
 *   one box to the next). Stores that fill the log between the collector's
 *   calls slow the trace to about half.
 * - The stores cannot keep a mark open for good, whatever the sizes of the
 *   boxes, slices and budgets: of any two steps or boxes in a row that mark
 *   entries of the log, one traces a grey object, or a lap is counted (to
 *   empty the log is not progress). Past 8 laps in one mark the log is
 *   closed for the rest of that mark, and a store marks what it stores at
 *   once, as before there was a log. The mark then ends as marks did then;
 *   log_stats().closed counts such marks.
 * - A value equal to the one logged just before is not logged again; other
 *   repeats are, and cost the collector's step a test of a mark already set.
 * - The log holds up to settings().log_entries entries (rounded up to whole
 *   chunks of 32 KiB). A store past that marks the newest chunk's entries at
 *   once, inside the store: a program that stores faster than its collector's
 *   steps mark pays in the stores again, as before, and the log stays bounded.
 *   log_stats() counts it. */
SNAKEHEAD_GC_INLINE void shade(const Object *o) noexcept
{
    if (detail::current_marks()) [[unlikely]]
        detail::log_store(*detail::current, o);
}
/* The same for a reference of its own type: that it is an Object's (whose place in it may be past a table of virtual functions, so that
 * null has to be told apart) is worked out only where a mark is under way. */
template <class T>
SNAKEHEAD_GC_INLINE void shade_ref(T *p) noexcept
{
#if defined(__GNUC__) || defined(__clang__)
    /* (null, known as the program is compiled, refers to nothing. Only this half of a store may go: what a store overwrites, which
     * a shared cycle asks for, is the store entry's, shared.hpp) */
    if (__builtin_constant_p(p == nullptr) && p == nullptr)
        return;
#endif
    if (detail::may_mark()) [[unlikely]]
        detail::shade_now(static_cast<const Object *>(p));
}

/* gc.freeze() (docs/design/freeze.md), in a program that calls it (SNAKEHEAD_GC_FREEZE, the mini collector alone): what is
 * frozen is neither traced nor freed, so an object that a store or a new block changes is remembered. `holder`: the object's
 * address or one inside it. */
#if defined(SNAKEHEAD_GC_FREEZE) && !defined(SNAKEHEAD_GC_MINI)
#undef SNAKEHEAD_GC_FREEZE
#endif
#if defined(SNAKEHEAD_GC_FREEZE)
namespace detail {
inline constinit bool any_frozen = false;
void changed_slow(const void *holder) noexcept;
}
SNAKEHEAD_GC_INLINE void changed(const void *holder) noexcept
{
    if (detail::any_frozen) [[unlikely]]
        detail::changed_slow(holder);
}
#elif defined(SNAKEHEAD_GC_GENERATIONAL)
/* The generational collector (gc.cpp, "generations"): the holder is noted, whatever it is; the collection
 * of what was made since the last one looks at the old ones among them. */
SNAKEHEAD_GC_INLINE void changed(const void *holder) noexcept
{
    detail::State &s = detail::current->state;
    const void **at = s.stored_cursor;
    if (at == s.stored_limit) [[unlikely]] {
        detail::stored_slow(s, holder);
        return;
    }
    if (at[-1] == holder)
        return;
    *at = holder;
    s.stored_cursor = at + 1;
}
#else
SNAKEHEAD_GC_INLINE void changed(const void *) noexcept {}
#endif

/* Before an object traced in pieces (Type::trace_range) moves its elements
 * without the barrier: if a time box is partway through tracing it, the rest
 * of its trace is done now. Otherwise an element moved from the part not traced
 * yet into the part traced already (an erase shifts them down) would be missed.
 * Moves that keep each element in place or move it up (an insert, an append, a
 * grow) and removals (pop, clear, truncation) need no call. That removals need
 * none holds under today's insertion barrier, with the roots traced again at the
 * mark's end; a deletion barrier (decision 2 (a2)) must revisit them. The
 * object must be of the current heap (S1: a heap's objects are used by the
 * thread whose current heap it is). */
inline void before_move(const Object *o) noexcept;

/* The same for p, an address inside an object of the current heap (the table that is a dict's
 * member): the rest of that object's trace, if it is partway traced. Of before_move()'s other two
 * cares, what a shared cycle under way needs is asked of shared_mark_reached() and shared_mark_again()
 * (shared.hpp), under the object's lock; and no object is promoted and not walked, as promote_graph()
 * walks what it promotes at once. (The store entry of shared.hpp, store_shared(), and its load_check()
 * promote one object and leave the walk for later; Snakehead's code uses neither, only
 * publish_at().) */
inline void before_move_inside(const void *p) noexcept
{
#if defined(SNAKEHEAD_GC_MINI) && !defined(SNAKEHEAD_GC_MINI_STEPS)
    (void)p;
#else
    const Object *o = detail::current->state.partial;
    if (o != nullptr && reinterpret_cast<std::uintptr_t>(p) - reinterpret_cast<std::uintptr_t>(o) < o->type->size) [[unlikely]]
        detail::finish_partial(*detail::current);
#endif
}
/* The same two for less than the rest of the trace, which of a million elements takes longer than any
 * change of them. mark_goes_on_from(p): the element the heap's own mark goes on from in the object p points
 * into, or trace_done when it is not partway through that: whoever moves elements down over that place
 * shades those few alone. mark_again(p): before the elements change places with none added or
 * taken out: a trace partway starts anew. (After a few times in one mark it is finished
 * instead, or a program that sorts one list over and over would have no mark end.) */
inline std::size_t mark_goes_on_from(const void *p) noexcept
{
#if !defined(SNAKEHEAD_GC_MINI) || defined(SNAKEHEAD_GC_MINI_STEPS)
    const Object *o = detail::current->state.partial;
    if (o != nullptr && reinterpret_cast<std::uintptr_t>(p) - reinterpret_cast<std::uintptr_t>(o) < o->type->size) [[unlikely]]
        return detail::partial_from(*detail::current);
#else
    (void)p;
#endif
    return trace_done;
}
inline void mark_again(const void *p) noexcept
{
    if (mark_goes_on_from(p) != trace_done) [[unlikely]]
        detail::restart_partial(*detail::current);
}
inline void before_move(const Object *o) noexcept
{
#if defined(SNAKEHEAD_GC_MINI_STEPS)
    if (detail::current->state.partial == o) [[unlikely]]
        detail::finish_partial(*detail::current);
    return;
#elif defined(SNAKEHEAD_GC_MINI)
    (void)o; /* the mini collector stops the world and traces whole objects */
    return;
#endif
    Heap &heap = *detail::current;
    if (heap.state.partial == o) [[unlikely]]
        detail::finish_partial(heap);
    /* not in a page of this heap with no promoted object: if it is promoted and
     * not walked yet, what it refers to is settled first; and if it is shared
     * while a shared cycle marks, every shared object it refers to is shaded
     * (the moves that follow overwrite references without the store entry:
     * W1's deletion half for all of them at once; shared.hpp) */
    if (detail::entry_of(o) != heap.state.id) [[unlikely]]
        detail::settle(o);
}

/* -- roots and the idle point ----------------------------------------------- */

/* One holder of references outside the heap (Snakehead's Handle<T>), linked in while
 * it lives: trace_root marks what it holds at each mark. */
struct Root {
    Root *prev = nullptr;
    Root *next = nullptr;
    void (*trace_root)(const Root *, Tracer &) noexcept = nullptr;
};

/* r joins the roots (in_finalizer while a finalizer runs: not linked). */
[[nodiscard]] Status link_root(Root *r) noexcept;
void unlink_root(Root *r) noexcept;

/* fn(tracer, data) traces many roots at once (an engine's table of nodes) at
 * each mark, until removed. */
[[nodiscard]] Status add_root_tracer(RootTracerFn fn, void *data) noexcept;
/* Removes the first tracer added with fn and data (none: nothing happens). */
void remove_root_tracer(RootTracerFn fn, void *data) noexcept;

/* Frames under way that may hold references in no root (script code running
 * under a host entry): while there are any, the collector does nothing. 0 is
 * an idle point. Kept by the binding: it counts its entries, and puts the count
 * back after unwinding. It is the heap's count, so it means "no frame of the one
 * thread using this heap". (A stop of every thread, SPEC.md 5.3 T5, is the
 * runtime's: src/threads.cpp.) */
inline std::uint32_t unrooted_frames() noexcept { return detail::current->state.unrooted_frames; }
inline void set_unrooted_frames(std::uint32_t n) noexcept
{
    detail::State &s = detail::current->state;
    s.unrooted_frames = n;
    /* a step due that a safe point under an unrooted frame passed over (decline_step()) is asked for again */
    detail::raise_due(s);
}

/* Whether a finalizer is running: it may only free what its object owns outside
 * the heap (no allocating, no linking roots, no running script code). */
inline bool in_finalizer() noexcept { return detail::current->state.in_finalizer; }

/* -- the collector ----------------------------------------------------------- */

/* A step of the collector's work, at an idle point (not_idle, and nothing
 * done, otherwise). It starts a mark once twice as much was allocated as is live (at
 * least 2 MiB) or the heap is over its limit, marks a part paced by what was allocated since the last step,
 * and when the mark is done (the roots and the rescanned objects traced again,
 * the finalizers of the unreached run) sweeps a few large objects or pages per
 * step until the heap is swept. Called between frames. */
[[nodiscard]] Status collect_step() noexcept;

/* A step of about `ns` of the clock at most, in the slices of a time box (collect_until()) but finer: for
 * a host that has so much time to give. It keeps to that whatever the program allocates, so the heap
 * grows for as long as the host gives too little (collect_paced() does not let it). What runs uncut
 * in it is the time box's: the scan of the roots, and the end of a mark. */
[[nodiscard]] Status collect_within(std::int64_t ns) noexcept;

/* The same for a program that collects at its own safe points (step_wanted()), with a bound on the heap:
 * a mark, and then its sweep, ends before the program has allocated half of what was live
 * beside it. A mark that falls behind is stepped more often; a step after a large allocation is
 * longer than `ns` in proportion to that; and once the room is used up, the step ends the mark
 * or the sweep, however long that is. */
[[nodiscard]] Status collect_paced(std::int64_t ns) noexcept;

/* cut_steps(true) ends every step of the two above early, at its next slice (a stop of all threads was
 * asked for), until cut_steps(false). */
void cut_steps(bool cut) noexcept;
#if defined(SNAKEHEAD_THREADS)
/* After cut_steps(true): the thread whose flag this is (its detail::step_due) finds step_wanted() at its
 * next safe point, however little it allocates. */
inline void ask_to_stop(detail::ThreadAtomic<bool> &due) noexcept { due.store(true, std::memory_order_seq_cst); }
#endif

/* A whole collection at once (a mark under way is finished first). */
[[nodiscard]] Status collect() noexcept;

/* Whether a step of the current heap is due: a mark is, or one or a sweep is
 * under way and enough was allocated since the last step (64 KiB; 16 KiB or less
 * after collect_paced()); always in test mode. */
inline bool step_due() noexcept { return detail::current->state.to_step >= 0; }

/* Whether one may be: what a safe point in compiled code (Snakehead SPEC.md 10,
 * 0.2) tests, one thread-local flag (detail::step_due), before it asks step_due()
 * and calls collect_paced() where its frames are rooted. */
inline bool step_wanted() noexcept
{
#if defined(SNAKEHEAD_GC_MINI)
    return step_due();
#else
#if defined(SNAKEHEAD_THREADS)
    return detail::step_due.load(std::memory_order_relaxed);
#else
    return detail::step_due;
#endif
#endif
}

/* The safe point that found step_wanted() takes no step: none is due, or a frame
 * under way is not rooted. The flag alone is lowered: a step that is due is asked for again by the next
 * allocation, and where the count of the unrooted frames is next written (set_unrooted_frames()). */
inline void decline_step() noexcept
{
#if !defined(SNAKEHEAD_GC_MINI)
    detail::set_step_due(false);
#endif
}
/* The same where no frame under way is rooted, so that no safe point can take the step before the host's
 * next call of the collector: it is not due for 16 KiB more, rather than asked for at each allocation (but
 * in test mode, where every safe point steps). */
void postpone_step() noexcept;
#if defined(SNAKEHEAD_GC_MINI)
/* Collections are held off by the program: an allocation that finds no room takes more memory, where
 * there is some, before it collects. */
namespace detail { inline bool grow_first = false; }
#endif

/* Asks for a mark at the next steps, whatever was allocated: for objects that own
 * memory outside the heap, which paces nothing here (their finalizers free it). No
 * effect while a mark is under way, but that the next step does not wait. */
inline void request_mark() noexcept
{
    detail::State &s = detail::current->state;
    s.mark_asked = !s.marking;
    detail::set_step_at(s, 0);
}

/* -- objects kept for their user (Type::keep) ----------------------------------
 *
 * At a mark's finish, after what the roots reach is marked, the objects recorded
 * for rescans that the mark did not reach and whose type's keep() answers true
 * are taken in the order they were recorded: each one no earlier one reaches
 * is handed over and marked grey, so it and what it reaches outlive the sweep
 * (one an earlier one reaches waits: if it is still unreached at a later mark,
 * after its holder's user let go of it, it is handed over then). What a handed
 * over object reaches is traced within the finish's budget (the step's left
 * over, a slice's in collect_until()) before the next candidate is considered,
 * so one finish hands over every candidate whose graph fits; what is left is
 * traced by the collector's steps, not the finish, so the pause does not grow
 * by it, and the next finish goes on with the next candidates (
 * not one a finish). Once the candidates are used up one final pass traces the
 * roots and the rescans again and ends the mark. An object handed over is a root
 * until it is taken. What its user does with it (Snakehead's runtime closes a
 * generator, running script code) is the user's to do outside the collector, at
 * an idle point it chooses; an object that stays unreached after that, and
 * whose keep() then answers false, is freed by a later mark. */

/* The last object handed over that waits (the heap no longer holds it), or
 * null when none waits: one collection's in the reverse of the order they were
 * recorded in. */
Object *take_kept() noexcept;
/* How many objects handed over wait. */
std::size_t kept_count() noexcept;
/* The first object recorded for rescans, from position `cursor` on, whose
 * type's keep() answers true, reached or not (cursor moved past it), or null.
 * Objects recorded meanwhile come after the ones before them: a caller that
 * runs code between two calls (which may record more) sees those too. */
Object *next_keeper(std::size_t &cursor) noexcept;

/* -- adopting a heap (jobs, SPEC.md 5.3 J2) ------------------------------------
 *
 * A job runs on a heap of its own and delivers its result to the main heap,
 * which adopts the job's heap: every object of `from` becomes an object of the
 * current heap where it is (nothing moves and nothing is copied), and `from` is
 * left empty, so that destroying it only gives back its id. What it costs is
 * about one write of the side table per page, plus a walk of `from`'s free cells
 * when it was not sealed.
 *
 * - seal_heap(), on the thread that used the heap, as its last act: a whole
 *   collection of the current heap (what the job left unreached is freed there,
 *   on the job's thread), its spares and the pages left with no object given
 *   back to the range (else the adopting heap would keep them), then its free
 *   cells and the rest of its pages put in order for adopt_heap() (the end of
 *   each free list found). Nothing may be
 *   allocated in it between the seal and the adoption. not_idle (nothing done)
 *   while unrooted frames are under way.
 * - adopt_heap(from), into the current heap: `from` must not be the current
 *   heap of any thread, and must be idle (no mark or sweep under way, no
 *   unrooted frame), with no Root linked and no root tracer left; otherwise
 *   not_idle, and nothing is done. Its pages, large objects, free cells,
 *   finalizers and rescans become the current heap's, and what was live in it
 *   counts as live in the current heap. While a mark of the current heap is
 *   under way the adopted objects are marked (they survive that mark);
 *   references from them to older objects of the current heap must then be
 *   shaded by the caller (a job's heap refers to none: its arguments are
 *   copied into it). While a sweep is under way the adopted pages are not that
 *   sweep's. */
[[nodiscard]] Status seal_heap() noexcept;
[[nodiscard]] Status adopt_heap(Heap &from) noexcept;

/* Test mode, of the current heap: each step marks one object and sweeps one
 * page, and each mark is checked against a stop-the-world mark of the same
 * heap before the sweep (collect_step() and collect() then report mark_missed).
 * A mark reaching an unshared object of another heap is reported as cross_heap
 * when it ends (the side table tells whose an object is). */
void set_test_mode(bool on) noexcept;

/* Whether a lazy sweep is under way. */
inline bool sweeping() noexcept { return detail::current->state.sweeping; }

/* The heap after the last collection. */
Stats stats() noexcept;

/* Bytes allocated so far (what paces the collector). */
std::uint64_t allocated_bytes() noexcept;

/* Bytes allocated since the last mark ended (what over_heap_limit() adds to
 * what was live then). */
std::uint64_t allocated_since_mark() noexcept;

/* -- time-boxed collection (S2) -----------------------------------------
 *
 * At an idle point the host chooses (a game's frame boundary) the collector may
 * work in a time box instead of by allocation: collect_until() cuts the mark's tracing and the sweep into slices,
 * reads the clock between slices and stops at the deadline. A slice of the mark
 * ends once it traced settings().slice_objects objects or made slice_marks
 * Tracer::mark() calls, whichever comes first. An object whose type traces in
 * pieces (Type::trace_range: a list) is cut inside too, where its slice ends,
 * and its trace goes on in the next slice. A slice of the sweep is
 * slice_larges large objects (each kept or freed) or else slice_pages pages.
 * What stays uncut, timed apart where it is a step of its own:
 *
 * - the start of a mark: the root scan (decision 15 (c));
 * - the finish of a mark: the roots and the rescanned objects traced again,
 *   what they reach drained, and an object whose type keeps it handed over
 *   (Type::keep) and put on the grey stack for the slices to trace; the
 *   finalizers of the unreached run;
 * - the sweep's start: now only its cursors set (the large objects are freed
 *   in the slices);
 * - the trace of one object whose type has no trace_range: a slice ends only
 *   between such objects.
 *
 * An uncut step started inside the box may end past the deadline.
 *
 * A large object the sweep frees is kept as a spare of its size: the next large
 * allocation of that size takes it (zeroed) instead of a new cell or run, so a
 * load that makes and drops buffers of the same sizes frame after frame does
 * not go to the system each time (a run is committed when taken and given back
 * when released; when large objects still came from the system allocator, its
 * lock and its decommits, shared by every heap's thread, made single frees take
 * milliseconds on Windows). The spares are
 * capped at what was live after the last collection or what the cycle that
 * just ended allocated, whichever is more (at least 1 MiB); a freed
 * object past the cap, and a spare still untaken at the next sweep's start, go
 * back slice_frees per slice (a medium cell to its size class, a run to the
 * system: each such free may wait on the system, so they have their own small
 * budget). At the sweep's end the
 * spares are trimmed to what is live then (at least 1 MiB), so a mass death (a
 * level unloaded) does not leave them at the old live size. The spares and those
 * on their way back are counted in Stats::spare_bytes and toward the heap
 * limit. While no mark starts the spares stay held (under the cap): a heap that
 * allocates nothing more keeps them until it is destroyed.
 *
 * The host chooses the deadline. It reads how close the heap is to its limit
 * (over_heap_limit(), heap_pressure()) to give a heap past it a longer box; a
 * box that ran past its deadline by over overrun_margin_ns is reported
 * (BoxReport::overrun). The collector keeps no hold of its own: a host that
 * wants no collection at a point does not call it.
 *
 * Everything here is of the current heap; collect_step() (paced by allocation)
 * keeps working beside it. */

/* A monotonic clock: nanoseconds from some fixed point, for its data. */
using ClockFn = std::int64_t (*)(void *data) noexcept;

/* The collector's settings, per heap. set_settings() keeps them in range. */
struct Settings {
    std::uint32_t slice_objects = 256;   /* objects traced in a slice (at least 1) */
    std::uint32_t slice_marks = 1024;    /* references marked in a slice (at least 1) */
    std::uint32_t slice_pages = 4;       /* pages swept in a slice (at least 1; a page holds up to 4092 cells) */
    double heap_limit = 4.0;             /* over the limit past this times what is live (at least 1) */
    std::int64_t overrun_margin_ns = 100'000; /* a box that ran longer than this past its end is an overrun (at least 0) */
    std::uint32_t slice_larges = 32;     /* large objects swept (kept or freed into the spares) in a slice (at least 1) */
    std::uint32_t slice_frees = 2;       /* freed large objects given back to the system in a slice (at least 1) */
    std::uint32_t log_entries = 1 << 20; /* the most entries the barrier's log holds (at least 1; rounded up to whole chunks) */
    std::uint64_t small_heap_wait = std::uint64_t{64} << 20; /* the most bytes that a mark of the program's own heap waits for past its pace (docs/memory.md); not one of generations */
};

Settings settings() noexcept;
void set_settings(const Settings &s) noexcept;

/* The clock the collector reads, called with data (null: std::chrono::steady_clock,
 * the default), so a test can count instead of time. */
void set_clock(ClockFn clock, void *data = nullptr) noexcept;
/* The time on the current heap's clock. */
std::int64_t now_ns() noexcept;

/* What one collect_until() did. Times in nanoseconds of its clock. */
struct BoxReport {
    std::int64_t box_ns = 0;            /* the deadline less the time at the call */
    std::int64_t used_ns = 0;           /* from the call to its last clock read */
    std::int64_t longest_slice_ns = 0;  /* the longest cut step */
    std::int64_t start_mark_ns = 0;     /* the uncut steps (0: not run in this call) */
    std::int64_t finish_mark_ns = 0;    /* all the mark's finishes in this call (see finishes) */
    std::int64_t sweep_start_ns = 0;
    bool started_mark = false;
    bool finished_mark = false;         /* the mark ended in this call (its last finish) */
    bool idle = false;                  /* at return: no mark or sweep under way, and none due */
    bool overrun = false;               /* used_ns > box_ns + overrun_margin_ns */
    std::uint32_t slices = 0;
    std::uint32_t most_in_slice = 0;    /* the most objects traced or pages swept in one slice */
    std::uint64_t most_marks_in_slice = 0; /* the most references marked in one slice */
    std::uint64_t objects_traced = 0;   /* in the slices (the uncut steps' tracing aside) */
    std::uint64_t references_marked = 0;
    std::uint64_t pages_swept = 0;
    std::uint64_t larges_swept = 0;     /* large objects the sweep's slices passed (kept or freed) */
    std::uint64_t larges_freed = 0;     /* of them, unreached ones freed (into the spares) */
    std::uint32_t most_larges_in_slice = 0; /* the most of larges_swept in one slice */
    std::uint64_t spares_released = 0;  /* freed large objects given back to the system */
    std::uint32_t most_released_in_slice = 0; /* the most of spares_released in one slice */
    std::uint32_t pieces = 0;           /* slices that ended partway through an object's trace */
    std::uint64_t objects_walked = 0;   /* promoted objects the walk finished (shared.hpp) */
    std::uint64_t log_marked = 0;       /* entries of the barrier's log marked in the slices (a slice of the log is
                                           up to slice_marks entries; it counts in most_marks_in_slice) */
    bool log_closed = false;            /* the mark under way at the box's end has its log closed (shade()) */
    std::uint32_t finishes = 0;         /* the mark's finishes run in this call: one ends the mark, and each one
                                           before it handed over kept objects and left the mark open */
    std::int64_t longest_finish_ns = 0; /* the longest of them */
    std::uint64_t objects_handed_over = 0; /* kept objects (Type::keep) the finishes handed over */
};

/* The collector's work until the clock reaches deadline_ns: the sweep under way,
 * the mark under way, then a mark if one is due (as collect_step() starts one),
 * until none is due or the time is up. not_idle (nothing done) while unrooted
 * frames are under way; otherwise what a finished mark reports. */
[[nodiscard]] Status collect_until(std::int64_t deadline_ns, BoxReport *report = nullptr) noexcept;

/* Whether the heap is over the limit: what is live after the last collection
 * plus what was allocated since plus the spares (Stats::spare_bytes), over
 * heap_limit times what is live (at least 1 MiB). A mark starts at three times
 * what is live, unless SNAKEHEAD_GC_PACE says otherwise; in the program's own heap
 * later while little is live (up to 64 MiB allocated), past the limit: a host that
 * takes steps while this is true has it marked at the limit. */
bool over_heap_limit() noexcept;

/* The same measure as a ratio: what the heap holds over heap_limit times what is
 * live (over the limit: above 1). */
double heap_pressure() noexcept;

/* The barrier's log, per heap (the write barrier, above). */
struct LogStats {
    std::uint64_t entries = 0;          /* in the log now */
    std::uint64_t marked = 0;           /* entries the collector's steps marked, so far */
    std::uint64_t marked_in_store = 0;  /* marked inside a store: a chunk of entries, the log being at its limit, or
                                           the one object stored, the log being closed or without a chunk */
    std::uint64_t overflows = 0;        /* the times the log was at its limit (a chunk each) */
    std::uint64_t closed = 0;           /* marks whose log was closed: the stores kept the mark from ending (shade()) */
};

LogStats log_stats() noexcept;

}  // namespace snakehead::gc

#endif
