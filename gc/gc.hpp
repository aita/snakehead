/*
 * The engine's garbage collector:
 * one heap of collected objects, shared by the engine's C++ and by the game code
 * Snakehead compiles. Moved here from snakehead's runtime, which now uses it.
 *
 * - **The heap.** Small objects (up to small_max bytes) come from 64 KiB pages
 *   of one cell size each, in steps of `alignment` bytes; larger ones from
 *   calloc, recorded apart. A page is aligned to its size and starts with
 *   bitmaps: which cells hold an object, which the last mark reached, and which
 *   hold an object whose header follows a vtable pointer. Cells are handed out
 *   zeroed.
 * - **The collector.** Incremental, non-moving, tri-colour mark-and-sweep. It
 *   runs only at an idle point: when no frame that may hold a reference in no
 *   root is under way (unrooted_frames() == 0), so the C++ stack is never
 *   scanned. A mark advances a part per collect_step(), paced by allocation;
 *   meanwhile a reference stored into the heap goes through the write barrier
 *   (shade(), or a Ref<T>'s assignment: Dijkstra's insertion barrier) and new
 *   objects start grey. The sweep is lazy, a few pages per step.
 * - **Objects.** Every object starts with a header (Object) naming its Type:
 *   its size, its trace function (what it refers to), its finalizer (what it
 *   owns outside the heap), an id and an extension pointer. The type is in
 *   the header before the object's constructor runs (snakehead SPEC.md 5.2 A1):
 *   see set_constructing(). A language binding keeps its own information
 *   about the type (snakehead's Descriptor: the type's names and ancestors)
 *   behind the extension pointer, which the collector never reads.
 * - **Roots.** What holds objects from outside the heap: a Root (one holder,
 *   linked in while it lives) or a root tracer (a function that traces many).
 * - **Heaps (S1).** All of the above belongs to a Heap. Each thread works
 *   on its current heap, the process's default heap until a Heap::Scope
 *   switches it, so a program with one heap never names one. Several heaps
 *   (one per region, each used by one thread at a time) share nothing: an
 *   object of one heap must not refer to an object of another, which test mode
 *   checks (Status::cross_heap).
 *
 * Plain C++20 and the standard library only, so that Snakehead's standalone
 * build can take this directory alone. As the engine core: no exceptions, no
 * RTTI, every function noexcept, and a failure is a returned Status (the caller
 * turns it into its own error: snakehead's runtime faults). A heap is used by one
 * thread at a time, and its collector runs on that thread.
 */
#ifndef ENGINE_GC_GC_HPP
#define ENGINE_GC_GC_HPP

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

namespace snakehead::gc {

/* What a call of the collector reports. */
enum class Status : std::uint8_t {
    ok,
    out_of_memory,  /* the heap could not grow */
    in_finalizer,   /* a finalizer did what it may not (allocate, link a root) */
    not_idle,       /* a collection asked for while unrooted frames are under way */
    bad_layout,     /* an object's header is neither at its cell's start nor after a vtable pointer */
    mark_missed,    /* test mode: the incremental mark missed an object a full mark reaches */
    cross_heap,     /* test mode: the mark reached an object of another heap */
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

/* What the collector knows of a type: one per type, never freed while an object
 * of it lives. Whoever defines the type (the engine core, or a binding for its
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
};

/* The heap's layout. */
inline constexpr std::size_t alignment = 16;   /* of every object; also the step between cell sizes */
inline constexpr std::size_t small_max = 256;  /* larger objects come from calloc */
inline constexpr std::size_t size_classes = small_max / alignment;
inline constexpr std::size_t page_size = 64 * 1024;
inline constexpr std::size_t bitmap_words = page_size / alignment / 64;

/* How much the heap holds, after the last collection. */
struct Stats {
    std::uint64_t collections = 0;
    std::uint64_t live_objects = 0;
    std::uint64_t live_bytes = 0;
    std::uint64_t pages = 0;
};

namespace detail {

struct PageHeader {
    std::uint32_t cell;   /* bytes per cell */
    std::uint32_t cells;  /* cells in the page */
    std::uint64_t swept;  /* the sweep that last passed it (one not swept yet keeps its marks) */
    std::uint64_t alloc[bitmap_words];
    std::uint64_t mark[bitmap_words];
    std::uint64_t shifted[bitmap_words];
};
inline constexpr std::size_t page_header = (sizeof(PageHeader) + alignment - 1) / alignment * alignment;

/* One size class: the unused cells at the end of its current page, and the
 * cells the last sweep freed. */
struct SizeClass {
    char *cursor = nullptr;
    char *limit = nullptr;
    void *free = nullptr;
};

/* What the inline functions below read of a heap. */
struct State {
    SizeClass classes[size_classes] = {};
    std::uint64_t allocated_bytes = 0;
    const Type *constructing = nullptr;
    std::uint32_t unrooted_frames = 0;
    bool marking = false;
    bool sweeping = false;
    bool in_finalizer = false;
};

/* The rest of a heap: its pages, roots, grey stack, pacer and sweep (gc.cpp). */
struct Records;

}  // namespace detail

/* A heap of collected objects, with its own roots and its own collector. The
 * functions below work on the calling thread's current heap (current_heap()).
 * A heap is used by one thread at a time; destroying one (never the current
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
inline constinit thread_local Heap *current = &the_default_heap.heap;

Status allocate_slow(Heap &h, std::size_t bytes, void **out) noexcept;
void taken_while_sweeping(Heap &h, PageHeader *page, std::size_t cell) noexcept;
Status note_shifted(Heap &h, void *cell, std::size_t offset) noexcept;
Status note_rescan(Heap &h, Object *o) noexcept;
Status note_finalizable(Heap &h, Object *o) noexcept;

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
    explicit Scope(Heap &heap) noexcept : outer_(detail::current) { detail::current = &heap; }
    ~Scope() noexcept { detail::current = outer_; }
    Scope(const Scope &) = delete;
    Scope &operator=(const Scope &) = delete;

private:
    Heap *outer_;
};

/* The header every heap object starts with (after a vtable pointer, for a type
 * with virtual functions). Its constructor takes the type from
 * set_constructing(), so that neither a derived type's value-initialization nor
 * its constructor clears what the allocator's caller wrote in first. */
struct Object {
    const Type *type;

    Object() noexcept : type(detail::current->state.constructing) {}
};

/* Marks objects reached in one heap (the current one by default): kept, and
 * traced in turn. Pointers to memory outside the heap and null are ignored; in
 * test mode, one into another heap in test mode is a violation (cross_heap). */
class Tracer {
public:
    Tracer() noexcept : heap_(detail::current) {}
    explicit Tracer(Heap &heap) noexcept : heap_(&heap) {}
    void mark(const Object *o) noexcept;

private:
    Heap *heap_;
};

/* -- allocation ------------------------------------------------------------ */

/* A zeroed cell of `bytes` bytes (at least 1) into *out, aligned to
 * `alignment`; out_of_memory when the heap cannot grow, in_finalizer while a
 * finalizer runs (checked when SNAKEHEAD_GC_DEBUG is defined). Inline: for a constant
 * size the class is chosen at compile time, and the common case takes a freed
 * cell or bumps a pointer. The object built in it is then given to adopt(). */
[[nodiscard]] SNAKEHEAD_GC_INLINE Status allocate(Heap &heap, std::size_t bytes, void **out) noexcept
{
    detail::State &s = heap.state;
#if defined(SNAKEHEAD_GC_DEBUG)
    if (s.in_finalizer) [[unlikely]]
        return Status::in_finalizer;
#endif
    if (bytes == 0)
        bytes = 1;
    if (bytes > small_max)
        return detail::allocate_slow(heap, bytes, out);
    const std::size_t k = (bytes - 1) / alignment;
    const std::size_t cell = (k + 1) * alignment;
    detail::SizeClass &h = s.classes[k];
    void *p;
    if (h.free != nullptr) {
        p = h.free;
        h.free = *static_cast<void **>(p);
    } else if (static_cast<std::size_t>(h.limit - h.cursor) >= cell) {
        p = h.cursor;
        h.cursor += cell;
    } else {
        return detail::allocate_slow(heap, bytes, out);
    }
    detail::PageHeader *pg = detail::page_of(p);
    const std::size_t i = static_cast<std::size_t>(static_cast<char *>(p) - reinterpret_cast<char *>(pg) - detail::page_header) / cell;
    pg->alloc[i >> 6] |= std::uint64_t{1} << (i & 63);
    if (s.sweeping) [[unlikely]]
        detail::taken_while_sweeping(heap, pg, i);
    std::memset(p, 0, bytes);
    s.allocated_bytes += bytes;
    *out = p;
    return Status::ok;
}

/* The type of the object being constructed: Object's constructor takes it. The
 * allocator's caller writes the type into the zeroed cell, sets this around the
 * constructor and restores the outer value after (a constructor's argument may
 * build another object first). Code that unwinds a constructor (a fault's
 * longjmp) sets it back to null. */
inline const Type *constructing() noexcept { return detail::current->state.constructing; }
inline void set_constructing(const Type *t) noexcept { detail::current->state.constructing = t; }
inline const Type *constructing(const Heap &heap) noexcept { return heap.state.constructing; }
inline void set_constructing(Heap &heap, const Type *t) noexcept { heap.state.constructing = t; }

/* A new object, before its constructor runs: `cell` as allocate() gave it, `o`
 * its header inside (at the start, or after a vtable pointer), with o->type
 * written. Records it for rescans and finalizers, and makes it grey while a mark
 * is under way, so that it is traced before the mark ends. bad_layout when the
 * header is elsewhere. */
[[nodiscard]] SNAKEHEAD_GC_INLINE Status adopt(Heap &heap, void *cell, Object *o) noexcept
{
    const auto offset = static_cast<std::size_t>(reinterpret_cast<char *>(o) - static_cast<char *>(cell));
    if (offset != 0) {
        const Status st = detail::note_shifted(heap, cell, offset);
        if (st != Status::ok)
            return st;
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
    if (heap.state.marking) [[unlikely]]
        Tracer(heap).mark(o);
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
inline bool marking() noexcept { return detail::current->state.marking; }

/* The write barrier: o (or null) was just stored into a heap object or a root
 * the collector does not rescan. While a mark is under way it is marked, so the
 * mark cannot miss it. Ref<T> (ref.hpp) calls it on every assignment. */
inline void shade(const Object *o) noexcept
{
    Heap &heap = *detail::current;
    if (heap.state.marking) [[unlikely]]
        Tracer(heap).mark(o);
}

/* -- roots and the idle point ----------------------------------------------- */

/* One holder of references outside the heap (snakehead's Handle<T>), linked in while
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
 * back after unwinding. */
inline std::uint32_t unrooted_frames() noexcept { return detail::current->state.unrooted_frames; }
inline void set_unrooted_frames(std::uint32_t n) noexcept { detail::current->state.unrooted_frames = n; }

/* Whether a finalizer is running: it may only free what its object owns outside
 * the heap (no allocating, no linking roots, no running script code). */
inline bool in_finalizer() noexcept { return detail::current->state.in_finalizer; }

/* -- the collector ----------------------------------------------------------- */

/* A step of the collector's work, at an idle point (not_idle, and nothing
 * done, otherwise). It starts a mark once as much was allocated as is live (at
 * least 1 MiB), marks a part paced by what was allocated since the last step,
 * and when the mark is done (the roots and the rescanned objects traced again,
 * the finalizers of the unreached run) sweeps a few pages per step until the
 * heap is swept. Called between frames. */
[[nodiscard]] Status collect_step() noexcept;

/* A whole collection at once (a mark under way is finished first). */
[[nodiscard]] Status collect() noexcept;

/* Test mode, of the current heap: each step marks one object and sweeps one
 * page, and each mark is checked against a stop-the-world mark of the same
 * heap before the sweep (collect_step() and collect() then report mark_missed).
 * A mark reaching an object of another heap in test mode is reported as
 * cross_heap when it ends (the heaps in test mode record their memory in a
 * table shared by the process, so that the mark can tell). */
void set_test_mode(bool on) noexcept;

/* Whether a lazy sweep is under way. */
inline bool sweeping() noexcept { return detail::current->state.sweeping; }

/* The heap after the last collection. */
Stats stats() noexcept;

/* Bytes allocated so far (what paces the collector). */
inline std::uint64_t allocated_bytes() noexcept { return detail::current->state.allocated_bytes; }

}  // namespace snakehead::gc

#endif
