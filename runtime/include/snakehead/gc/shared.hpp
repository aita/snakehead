// SPDX-License-Identifier: MIT
/*
 * The shared heap, the store entry and run-time promotion. The collector's part of "any object may be shared; local is the
 * explicit case". Where Snakehead places an allocation (the shared heap from birth,
 * or a region's heap) is its analysis's business; these are the entries
 * its code calls, and they are sound whatever it decides.
 *
 * - **Three kinds of object.** *Data* (the default): a region's until a shared
 *   object refers to it, then promoted. *Region-bound* (Type::region_bound, or
 *   a type that rescans: a node, a task, a generator): never promoted; only its
 *   region uses it. *Local* (mark_local(), Snakehead's `local(...)`): a data object
 *   promised to stay in its region.
 * - **The shared heap.** Objects every region may use, with no synchronisation
 *   of their own. allocate_shared() takes cells from pages of the shared space
 *   the calling heap holds (taking a page is the only locked step); an object
 *   made during a shared cycle is born marked.
 * - **The store entry** (store(); store_shared() where the holder is known to
 *   be shared, as a module-level slot is). Every reference store of compiled
 *   code that is not proven local goes through it. It reads the holder's kind
 *   (the side table's entry of its page: the region's own page with no promoted
 *   object in it is the fast path; else the page's bits) and the value's region
 *   id (the side table). A store into a region's own unshared object runs that
 *   heap's barrier (gc.hpp). A store into a shared holder
 *     - promotes a data value of the storing region, **in place**: its shared
 *       bit set, the page filter set, the object posted to its region's
 *       promotion queue. O(1); nothing is walked, copied or moved, and no
 *       pointer changes;
 *     - records a region-bound value in its region's **inbound set** (roots of
 *       that region's marks) and stores it;
 *     - refuses a local value (Access::local_escape), and another region's
 *       unshared object (Access::cross_region);
 *     - if the holder is promoted and not yet walked, treats the value it
 *       overwrites the same way (promoted, or into the inbound set): the
 *       walk's deletion barrier;
 *     - while a shared cycle marks, shades the old and the new value (W1, both
 *       halves).
 * - **The walk.** A promoted object's fields still refer to unpromoted objects
 *   until its region's collector has walked it: a part of each box
 *   (collect_until()) and step, and all that is left at collect(). The walk
 *   promotes the data objects it meets, puts region-bound and local ones into
 *   the inbound set, and then marks the object scanned. A scanned shared
 *   object refers to no unpromoted data object.
 * - **The load check** (load_check()). A reference loaded from a holder not
 *   proven local may be another region's object not promoted yet (a child of an
 *   unscanned one). The check is a compare of the side table's entry; in the
 *   slow path the loader promotes the object itself and posts it to its
 *   owner, so nobody waits for a walk and nobody uses an unpromoted object of
 *   another region. A region-bound or local object of another region is
 *   refused (Access::other_region), as is anything of an ended region
 *   (Access::region_ended).
 * - **The shared cycle.** Started at a frame boundary (shared_boundary_begin())
 *   once as much was allocated or promoted as is live; its tracing and its
 *   sweep run in time boxes (shared_collect_until(): a unit of the boundary,
 *   beside the regions' boxes). Its roots are the shared root tracers
 *   (module-level slots) and what the regions hold: every region's marker
 *   shades the shared objects it meets (W2), and the cycle's mark ends, at a
 *   boundary (shared_boundary_end()), only when every region has finished a
 *   mark begun after the cycle's start and nothing is grey. A region that owes
 *   that mark has one due, and counts the shared heap's pressure as its own
 *   (N5: over the limit L_s its forced minimum runs, late if need be).
 *   The sweep frees the unreached objects of the shared space; an unreached
 *   promoted object goes back to its region (its bits cleared at that region's
 *   next mark), which frees it as its own.
 * - **Acknowledgement.** A mutator that may be in the middle of a load check
 *   while other heaps collect (a region's unit; an off-frame region) says so:
 *   mutator_enter(), mutator_safepoint(), mutator_leave(). A region's sweep
 *   frees nothing until every such mutator has passed a safe point after that
 *   region's mark ended; an ended region's pages are released only when
 *   every one has passed a safe point after the cycle that tombstoned the
 *   references into it.
 * - **A region's end** (its Heap destroyed). The walk is finished first. If any
 *   of its objects was promoted or is in its inbound set, its pages stay, its
 *   id stays "ended" (a load check of one of its unshared objects is refused),
 *   and the next shared cycle writes a tombstone over every reference into it
 *   it traces through a slot (Tracer::slot()). After that cycle and the
 *   acknowledgement, the pages with promoted objects are handed to the shared
 *   space and the rest are released.
 *
 * A promoted object's type must trace its references with loads other threads
 * may race (Slot<T> below does), and a container that moves its elements
 * without the store entry calls before_move() first (gc.hpp), as for the mark:
 * it settles what an unscanned promoted container refers to, and while a shared
 * cycle marks it shades every shared object the container refers to (the moves
 * that follow overwrite references with no W1). The container's own stores of
 * new elements still go through the entry, and before_move() is not paired
 * with another region's promotion of the container as store() is: a container
 * that may be promoted under its owner's moves is the caller's (its lock).
 */
#ifndef SNAKEHEAD_GC_SHARED_HPP
#define SNAKEHEAD_GC_SHARED_HPP

#include "gc.hpp"

namespace snakehead::gc {

/* What the store entry and the load check report: ok, or an error of the
 * program, for the binding to raise (last_fault() says about what). */
enum class Access : std::uint8_t {
    ok,
    local_escape,  /* store: a local object into a shared holder (N2 (i); test mode: one below the value, A5) */
    cross_region,  /* store: an unshared object of another region */
    other_region,  /* load: a region-bound or local object of another region (N3, A5) */
    region_ended,  /* load: an object of a region that has ended (N3) */
};

/* A short English text for a ("a local object cannot be stored in a shared object"). */
const char *access_text(Access a) noexcept;

/* What the calling thread's last refused store or load was about. */
struct Fault {
    Access access = Access::ok;
    std::uint16_t heap = 0;       /* the id of the heap the object belongs (or belonged) to */
    std::uint32_t tag = 0;        /* that heap's tag (set_heap_tag(): the region's id) */
    const Object *object = nullptr;
    /* local_escape in test mode: the chain from the stored value (chain[0]) to
     * the local object, as far as it fits. */
    const Object *chain[8] = {};
    std::uint32_t chain_length = 0;
};
const Fault &last_fault() noexcept;

/* The current heap's tag: what a Fault names it by (a region's id). */
void set_heap_tag(std::uint32_t tag) noexcept;
/* The current heap's id in the side table (0 before its first use). */
inline std::uint16_t heap_id() noexcept { return detail::current->state.id; }

/* -- the kinds --------------------------------------------------------------- */

/* o (an object of the current heap, just made) is local: never promoted, never
 * loadable by another region. */
void mark_local(Object *o) noexcept;
bool is_local(const Object *o) noexcept;
/* Whether o is shared: in the shared space, or promoted. */
bool is_shared(const Object *o) noexcept;
/* Whether o is promoted and its region's walk has not handled it yet. */
bool is_unscanned(const Object *o) noexcept;

/* -- T7's store entry (SPEC.md 5.3) ------------------------------------------- */

namespace detail {
bool shared_at_slow(const void *p, std::uint16_t entry) noexcept;
/* Whether the entry is of a region's page in which nothing was promoted, and an object may start:
 * one comparison, that asks neither for the calling thread's heap nor whose the page is (another
 * region's object that is not promoted is not shared either). */
SNAKEHEAD_GC_INLINE bool nothing_shared(std::uint16_t entry) noexcept
{
    return static_cast<std::uint16_t>(entry - first_heap_id) <= id_mask - first_heap_id;
}
}  // namespace detail

/* Whether the object at p is shared: p is its address or any address inside it
 * (a field's, a container's storage member), so that a holder that does not
 * know where its object starts (a Ref<T>, a container's vector) can ask. The
 * fast path is the store entry's: a page of the current heap with no promoted
 * object in it. Memory outside every heap (null, a stack, a static) is not
 * shared. */
SNAKEHEAD_GC_INLINE bool shared_at([[maybe_unused]] const void *p) noexcept
{
#if defined(SNAKEHEAD_THREADS_ALONE)
    return false;  /* (a program of one thread, which shares nothing: detail::start() is a fatal error) */
#endif
    const std::uint16_t e = detail::entry_of(p);
    if (detail::nothing_shared(e)) [[likely]]
        return false;
    return detail::shared_at_slow(p, e);
}
#if defined(SNAKEHEAD_GC_STORE_ENTRY)
/* The same of an object by its address (not null): its header's bit answers. True also of one that was shared
 * and is its region's again: the lock that lock_byte() then gives is one that nobody else takes, and to publish what
 * is stored there does no harm. */
template <class T>
    requires std::is_base_of_v<Object, T>
SNAKEHEAD_GC_INLINE bool shared_at([[maybe_unused]] const T *o) noexcept
{
#if defined(SNAKEHEAD_THREADS_ALONE)
    return false;
#endif
    return static_cast<const Object *>(o)->type.may_be_shared();
}
#endif

/* T7's promotion at a store (SPEC.md 5.3): value, a data object of the current
 * region stored into a shared holder, is promoted together with every
 * unpromoted data object of the region it reaches, each one marked scanned, so
 * that a shared object never refers to an unpromoted one and no load needs a
 * check. A region-bound object it reaches (a generator) is put into the
 * region's inbound set and not entered; another region's that came out of a
 * shared object is in its region's set already, and stays there. A local
 * object, and another region's unshared one, are refused (what was promoted
 * before stays promoted). Null,
 * memory outside every heap and shared objects are ok at once. */
[[nodiscard]] Access promote_graph(const Object *value) noexcept;

/* What a refused publication does: fn(access, value) (it does not return: a
 * fatal error), set by the program's runtime; std::abort() while none is set. */
using PublishFaultFn = void (*)(Access access, const Object *value);
void set_publish_fault(PublishFaultFn fn) noexcept;

/* What a shared cycle does that finds a shared object (holder; null: a root)
 * referring to an unshared one, which a store that passed the store entry by
 * left there: fn(holder, value), before the value can be freed under the
 * holder. Counted alone while none is set (SharedStats::violations). */
using ViolationFn = void (*)(const Object *holder, const Object *value);
void set_violation_fault(ViolationFn fn) noexcept;

namespace detail {
[[noreturn]] void publish_refused(Access access, const Object *value) noexcept;
/* A Tracer::VisitFn: promote_graph(o), a refusal to the fault handler. */
void publish_visit(const Object *o, void *data) noexcept;
}  // namespace detail

/* The store entry of a holder that knows an address inside itself (a field's,
 * a container's member): value promote_graph()'d when the holder is shared. */
SNAKEHEAD_GC_INLINE void publish_at(const void *holder, const Object *value) noexcept
{
    if (shared_at(holder)) [[unlikely]] {
        const Access a = promote_graph(value);
        if (a != Access::ok) [[unlikely]]
            detail::publish_refused(a, value);
    }
}

/* -- allocation in the shared heap --------------------------------------------- */

/* As allocate() and adopt(), for an object shared from birth. Its type may not
 * be region-bound, and its references are stored with store_shared(). */
[[nodiscard]] Status allocate_shared(std::size_t bytes, void **out) noexcept;
[[nodiscard]] Status adopt_shared(void *cell, Object *o) noexcept;

/* -- the store entry and the load check --------------------------------------- */

/* W3: o is a reference a message carries, when its sender encodes it and again
 * when its receiver adopts it: a shared object is shaded while a cycle marks
 * (the sender may drop it, and the receiver's mark may be over, in between). */
void shade_carried(const Object *o) noexcept;

namespace detail {

#if defined(SNAKEHEAD_GC_MUTANTS)
/* The tests' switches (tests/test_gc_promotion.cpp): a part of the
 * design left out, by its number in the promotion model (0: none; two at once
 * at most), and a function called once inside the next store into a shared
 * holder, between its read of the old value and its write. */
extern int mutant;
extern int mutant2;
extern void (*store_hook)() noexcept;
/* And one called once inside the next store taken as a local one, between its
 * read of the holder's kind and its write: another region's promotion of the
 * holder, where the race puts it. */
extern void (*local_store_hook)() noexcept;
void run_local_store_hook() noexcept;
#endif

Access store_slow(Object *holder, Object **slot, Object *value, std::uint16_t holder_entry) noexcept;
Access store_raced(Object *holder, Object *old, Object *value) noexcept;
Access load_slow(const Object *value, std::uint16_t entry) noexcept;

extern std::atomic<bool> shared_marking;
extern std::atomic<bool> several_threads;

/* A reference field read and written as an atomic: other threads may store
 * into a shared object's fields. */
#if defined(__cpp_lib_atomic_ref)
SNAKEHEAD_GC_INLINE void write_slot(Object **slot, Object *value, std::memory_order order) noexcept
{
    std::atomic_ref<Object *>(*slot).store(value, order);
}

SNAKEHEAD_GC_INLINE Object *read_slot(Object *const *slot, std::memory_order order) noexcept
{
    return std::atomic_ref<Object *>(*const_cast<Object **>(slot)).load(order);
}

/* *slot = value, returning what was there, in the one order of the
 * sequentially consistent operations (on x86: the write and a full fence). */
SNAKEHEAD_GC_INLINE Object *exchange_slot(Object **slot, Object *value) noexcept
{
    return std::atomic_ref<Object *>(*slot).exchange(value, std::memory_order_seq_cst);
}

SNAKEHEAD_GC_INLINE bool replace_slot(Object **slot, Object *expected, Object *value) noexcept
{
    return std::atomic_ref<Object *>(*slot).compare_exchange_strong(expected, value, std::memory_order_seq_cst);
}
#else
/* (a standard library without std::atomic_ref: the word as the atomic it is laid out as) */
SNAKEHEAD_GC_INLINE void write_slot(Object **slot, Object *value, std::memory_order order) noexcept
{
    reinterpret_cast<std::atomic<Object *> *>(slot)->store(value, order);
}

SNAKEHEAD_GC_INLINE Object *read_slot(Object *const *slot, std::memory_order order) noexcept
{
    return reinterpret_cast<const std::atomic<Object *> *>(slot)->load(order);
}

SNAKEHEAD_GC_INLINE Object *exchange_slot(Object **slot, Object *value) noexcept
{
    return reinterpret_cast<std::atomic<Object *> *>(slot)->exchange(value, std::memory_order_seq_cst);
}

SNAKEHEAD_GC_INLINE bool replace_slot(Object **slot, Object *expected, Object *value) noexcept
{
    return reinterpret_cast<std::atomic<Object *> *>(slot)->compare_exchange_strong(expected, value,
                                                                                     std::memory_order_seq_cst);
}
#endif

}  // namespace detail

/* holder.*slot = value, for a holder not proven local (slot is a reference
 * field of holder). On anything but ok nothing was stored.
 *
 * The holder's kind is read before the write, and another region's load check
 * may promote the holder in between. So a store taken as a local one is paired
 * with the promotion (as in Dekker's algorithm): the store writes and then
 * reads the page's entry again, the promoter sets its bits and then reads the
 * fields, all in the one order of the sequentially consistent operations.
 * Either the store sees the promotion, and applies a shared store's barriers
 * to the value it overwrote and the one it stored, after the fact
 * (store_raced()); or the promoter sees the store's value, and nobody has seen
 * the overwritten one through this field. */
[[nodiscard]] SNAKEHEAD_GC_INLINE Access store(Object *holder, Object **slot, Object *value) noexcept
{
    Heap &h = *detail::current;
    const std::uint16_t mine = h.state.id;
    const std::uint16_t he = detail::entry_of(holder);
    if (he == mine) [[likely]] {
        /* the region's own page, with no promoted object in it */
        const std::uint16_t ve = detail::entry_of(value) & detail::id_mask;
        if (ve == mine || ve <= detail::shared_id) [[likely]] {
#if defined(SNAKEHEAD_GC_MUTANTS)
            if (detail::local_store_hook != nullptr) [[unlikely]]
                detail::run_local_store_hook();
#endif
            Object *old = detail::exchange_slot(slot, value);
            if (detail::entry_of_ordered(holder) != mine) [[unlikely]] {
#if defined(SNAKEHEAD_GC_MUTANTS)
                if (detail::mutant != 32 && detail::mutant2 != 32)
#endif
                    return detail::store_raced(holder, old, value);
            }
            if (h.state.marking) [[unlikely]]
                detail::log_store(h, value);
            return Access::ok;
        }
    }
    return detail::store_slow(holder, slot, value, he);
}

/* *slot = value, for a slot known to be a shared holder's: a module-level
 * slot, or a field of an object made by allocate_shared() (its constructor's
 * stores included). */
[[nodiscard]] Access store_shared(Object **slot, Object *value) noexcept;

/* value was just loaded from a holder not proven local: ok when the caller may
 * use it. Null and `x is None` need no check. */
[[nodiscard]] SNAKEHEAD_GC_INLINE Access load_check(const Object *value) noexcept
{
    const std::uint16_t e = detail::entry_of(value);
    const std::uint16_t id = e & detail::id_mask;
    if (id == detail::current->state.id || id <= detail::shared_id) [[likely]]
        return Access::ok;
    return detail::load_slow(value, e);
}

/* A reference field of an object that may be shared: stored through the store
 * entry, loaded through the load check, traced with a load another thread's
 * store may race (and through Tracer::slot(), so that a reference into an ended
 * region can be tombstoned). */
template <class T>
class Slot {
public:
    Slot() noexcept = default;
    Slot(const Slot &) = delete;
    Slot &operator=(const Slot &) = delete;

    /* holder is the object this field is in. */
    [[nodiscard]] Access set(Object *holder, T *p) noexcept { return store(holder, &p_, p); }
    /* For a field of an object made by allocate_shared(). */
    [[nodiscard]] Access set_shared(T *p) noexcept { return store_shared(&p_, p); }
    /* The reference, checked: null (and *access not ok) when the caller may not use it. */
    T *load(Access *access) const noexcept
    {
        Object *p = detail::read_slot(&p_, std::memory_order_acquire);
        *access = load_check(p);
        return *access == Access::ok ? static_cast<T *>(p) : nullptr;
    }
    /* The reference unchecked (for `is None`, and for a holder proven local). */
    T *raw() const noexcept { return static_cast<T *>(detail::read_slot(&p_, std::memory_order_acquire)); }
    void trace(Tracer &t) noexcept { t.slot(&p_); }

private:
    Object *p_ = nullptr;
};

/* -- shared roots ------------------------------------------------------------- */

/* fn(tracer, data) traces the module-level slots (with Tracer::slot()) at each
 * shared cycle's start, until removed. What is stored into them goes through
 * store_shared(). */
[[nodiscard]] Status add_shared_root_tracer(RootTracerFn fn, void *data) noexcept;
void remove_shared_root_tracer(RootTracerFn fn, void *data) noexcept;

/* -- the shared cycle ----------------------------------------------------------- */

struct SharedSettings {
    /* L_s (N5): the shared heap is over its limit past this times what was live
     * in it after the last cycle (at least 1). */
    double limit = 3.0;
    /* The least "live" the limit and the cycle's trigger are set against. */
    std::uint64_t floor_bytes = std::uint64_t{1} << 21;
    /* Hold (N5 (c)): no cycle starts while held, until the shared heap passes
     * hold_cap times what was live (at least `limit`). */
    bool hold = false;
    double hold_cap = 4.0;
    std::uint32_t slice_objects = 256;  /* objects traced in a slice of a box (at least 1) */
    std::uint32_t slice_pages = 4;      /* pages swept in a slice (at least 1) */
};
SharedSettings shared_settings() noexcept;
void set_shared_settings(const SharedSettings &s) noexcept;

struct SharedStats {
    std::uint64_t cycles = 0;            /* finished */
    std::uint64_t live_objects = 0;      /* after the last cycle: in the shared space, and promoted */
    std::uint64_t live_bytes = 0;
    std::uint64_t pages = 0;             /* of the shared space, now (a run counts its pages) */
    std::uint64_t allocated_bytes = 0;   /* in the shared space, so far */
    std::uint64_t promoted_objects = 0;  /* promotions so far: at a store, by a walk, by a load check */
    std::uint64_t promoted_bytes = 0;
    std::uint64_t promoted_at_store = 0;
    std::uint64_t promoted_by_walk = 0;
    std::uint64_t promoted_by_load = 0;
    std::uint64_t promoted_overwritten = 0;  /* by the walk's deletion barrier */
    std::uint64_t demoted_objects = 0;   /* promoted objects a cycle found unreached, given back to their regions */
    std::uint64_t inbound_added = 0;
    std::uint64_t tombstones = 0;        /* references into ended regions overwritten */
    std::uint64_t ended_regions = 0;     /* waiting for their pages' release */
    std::uint64_t handed_pages = 0;      /* pages ended regions handed to the shared space, so far */
    std::uint64_t released_regions = 0;
    std::uint64_t mixed_pages = 0;       /* region pages that hold or held promoted objects, now */
    std::uint64_t violations = 0;        /* a scanned shared object found referring to unpromoted data (never, if every store went through the entry) */
    std::uint64_t raced_stores = 0;      /* stores taken as local ones that found their holder promoted meanwhile */
};
/* (what other heaps' stores promoted lags by up to 4 KiB each) */
SharedStats shared_stats() noexcept;

/* Whether a shared cycle is marking (its barriers on). */
inline bool shared_marking() noexcept { return detail::shared_marking.load(std::memory_order_relaxed); }

/* What the shared heap holds over its limit L_s (over the limit: above 1). */
double shared_pressure() noexcept;
/* Whether the current heap owes the cycle under way a mark. */
bool owes_shared_mark() noexcept;
/* Whether the shared unit has work: a cycle under way or due, or an ended region waiting. */
bool shared_work() noexcept;

/* What one shared_collect_until() did. */
struct SharedBoxReport {
    std::int64_t used_ns = 0;
    std::uint32_t slices = 0;
    std::uint64_t objects_traced = 0;
    std::uint64_t pages_swept = 0;
    bool marking = false;   /* at return */
    bool sweeping = false;
};

/* The three calls of a frame boundary, in this order. The first and the last
 * are made where no mutator runs and no region's box is under way (the pool:
 * on its calling thread, before and after the boxes); the second may run
 * beside the regions' boxes.
 *
 * begin: releases the ended regions that are ready, and starts a cycle if one
 * is due (or `force`): the shared roots traced, the barriers on.
 * collect_until: traces, or sweeps, in slices until the clock (null: the steady
 * clock) reaches deadline_ns.
 * end: takes what the regions' markers shaded; ends the cycle's mark when every
 * region has finished a mark begun after its start and nothing is grey: the
 * finalizers of the unreached shared objects run, the inbound sets become what
 * the cycle reached and what was added since its start, and the sweep starts. */
void shared_boundary_begin(bool force = false) noexcept;
void shared_collect_until(std::int64_t deadline_ns, SharedBoxReport *report = nullptr, ClockFn clock = nullptr,
                          void *clock_data = nullptr) noexcept;
void shared_boundary_end() noexcept;

/* -- acknowledgement ------------------------------------------------------------ */

/* The current heap's mutator is running where other heaps may collect (a
 * region's unit; an off-frame region's loop): from enter to leave it may be in
 * the middle of a load check. safepoint: it is in the middle of none. */
void mutator_enter() noexcept;
void mutator_safepoint() noexcept;
void mutator_leave() noexcept;

/* -- threads (SPEC.md 5.3 T1, T5, T7; src/gc/world.inc) -------------------------------
 *
 * A thread of a program is a region: a Heap of its own. These are what the
 * runtime's threads (snakehead/threads.hpp) need beside the entries above. They
 * assume T7's transitive promotion (promote_graph() at every store into a shared
 * holder), under which no shared object refers to an unpromoted data object. */

/* One region of a stopped world, in a list the caller makes. enter(data), where
 * given, is called with the region's heap current before its roots are traced
 * and leave(data) after: the caller's root tracers may read which thread's
 * roots they are asked for. */
struct Region {
    Heap *heap = nullptr;
    void (*enter)(void *data) noexcept = nullptr;
    void (*leave)(void *data) noexcept = nullptr;
    void *data = nullptr;
    Region *next = nullptr;
};

/* A whole shared cycle, its marking, on the calling thread, with every mutator
 * stopped (the full stop: SPEC.md 5.3 T5): the shared roots, a mark of each
 * region from its roots, the shared trace, the mark's end. No sweep: each
 * region's is lazy, by the thread that uses it (collect_step()), and the shared
 * space's is shared_sweep()'s. shared_sweep_pending() must be false (the sweep of
 * the cycle before is done, outside the stop). */
[[nodiscard]] Status collect_stopped(Region *regions) noexcept;

/* -- the same cycle, marked while the threads run (T5; docs/design/threads-gc.md) --
 *
 * Two short stops, and between them the marking, a piece at a time, by whichever
 * thread is at a safe point:
 *
 *   shared_mark_begin()   stopped: the shared roots traced, the barriers on; from
 *                         here on every region owes a mark begun after it.
 *   shared_mark_some()    a piece of the shared trace, by any number of threads at once.
 *   collect_step()        each region's own mark (region_owes_mark() until it is
 *                         done), by its thread, or by another while that one is
 *                         blocked with its heap made current.
 *   shared_mark_end()     stopped: what is left, and the mark's end.
 *
 * Why it is enough. A shared object alive at the end was reached from a shared
 * root, or from what a region holds. The first are traced in the first stop, and
 * a value stored in one later is shaded as it is stored (W1). A region's mark,
 * begun after the first stop, shades every shared object the region holds (W2);
 * what the thread loads afterwards comes out of a shared object that is marked,
 * and is shaded by that object's trace, or, when the reference is overwritten or
 * removed first, by the change: a change that replaces or removes a value shades it
 * (shade_overwritten()), and one of many values first shades all the object
 * refers to, once a cycle (before_change()).
 *
 * The trace of a shared object holds its lock byte (below), as an operation on it
 * does, so it sees no change half made. A byte that is held is not waited for: the
 * object is tried again. A long array (Type::trace_range) is traced in
 * pieces, the byte let go between them: a change in between that moves elements, or takes
 * some out, asks how far the trace is (shared_mark_reached()). */
void shared_mark_begin(Region *regions) noexcept;
/* Up to `objects` objects traced, `marks` references marked. True when nothing is
 * left to trace for now. */
bool shared_mark_some(std::uint32_t objects, std::uint64_t marks) noexcept;
/* Within the budget (marks): false when it did not reach, with the cycle still
 * under way. `verify`: a full stop's mark is made as well, and every object it
 * reaches must have been marked (Status::mark_missed). `in_stop`: how many
 * regions still owed their mark, which was made here. */
[[nodiscard]] Status shared_mark_end(Region *regions, std::uint64_t marks, bool verify, bool *ended,
                                     std::uint32_t *in_stop) noexcept;
bool region_owes_mark(const Heap &heap) noexcept;
/* A heap, not used yet, that will refer to no shared object but ones that live as long as the program,
 * and that nobody stops for a cycle or marks in its thread's stead (a job's, which reaches nothing of the
 * program's but its constants): no cycle waits for it. */
inline void set_apart(Heap &heap) noexcept { heap.state.apart = true; }

inline bool shared_mark_under_way() noexcept
{
#if defined(SNAKEHEAD_THREADS_ALONE)
    return false;
#else
    return detail::shared_marking.load(std::memory_order_relaxed);
#endif
}

/* The barriers of changes to a shared object while shared_mark_under_way() (a flag that
 * changes only while every thread is stopped). before_change(p): the object p
 * points into, whose lock byte the caller holds, is about to change otherwise than
 * by a store of one word. shade_overwritten(o): o was overwritten in a field. */
void before_change(const void *p) noexcept;
/* A change that only adds, or that replaces or removes values it shades itself (shade_overwritten()), needs
 * nothing of this unless it moves an array's elements, and then less than all of it (as for the heap's own
 * mark: mark_goes_on_from(), mark_again()). shared_mark_reached(p): how far the cycle's trace of the object is, whose lock is held: the
 * elements before that place were shaded (0: none yet, trace_done: all). Elements that move down over it, and
 * the ones after it that go out, are the caller's to shade. shared_mark_again(p): before the
 * elements change places, with none added or taken out. */
std::size_t shared_mark_reached(const void *p) noexcept;
void shared_mark_again(const void *p) noexcept;
/* o, an object of the current heap that no other thread has and that refers to nothing but shared objects,
 * is shared from here on, with no look at what it refers to: many values taken out of a shared
 * object go into one that is made for them, which the cycle under way then traces in pieces. */
void publish_whole(const Object *o) noexcept;
void shade_overwritten(const Object *o, void *data = nullptr) noexcept;  /* (a Tracer::VisitFn) */

/* Whether a shared cycle is due: as much was promoted since the last one as was
 * live after it (at least the settings' floor_bytes). Read by any thread. */
bool shared_cycle_due() noexcept;

/* The bytes allocated in the shared space or promoted, so far. */
std::uint64_t shared_allocated() noexcept;
/* The part of them since the last cycle's mark ended. */
std::uint64_t shared_since_cycle() noexcept;
/* What a region's thread promoted of it so far (bytes; read by that thread, or in a stop). */
std::uint64_t promoted_from(const Heap &heap) noexcept;
/* What was live in the shared heap after the last cycle (bytes). */
std::uint64_t shared_live() noexcept;

/* The shared space's sweep: up to `pages` pages. True when none is left. Any
 * thread may call it, one at a time (another caller does nothing: false). */
bool shared_sweep(std::uint32_t pages) noexcept;
bool shared_sweep_pending() noexcept;

/* The end of a thread's region (T1): the calling thread's `heap`, not its
 * current one, with no root left and no frame under way. Its finalizers run
 * for what is unpromoted; what a shared object refers to of what is bound to
 * the region (a generator the thread made) is bound to nothing from here on and is
 * promoted with what it reaches; the pages with promoted objects become the
 * shared space's at once, the others go back, and the heap's id is free. */
void hand_over(Heap &heap) noexcept;

/* -- a root any thread may let go of (T6) --
 *
 * A root apart from its holder (a host's Handle<T>), as it outlives it: a thread that is
 * not the one of the heap it is linked in only puts it on a queue, with no lock and
 * no wait. A region's queue is emptied by its thread as that region's mark starts; the
 * shared space's, and what reached another region's too late, at the first stop of a
 * shared cycle. hand_over() makes a region's cells the shared space's, with what
 * they hold promoted. */
struct RootCell {
    Root root;                        /* first: trace_root() is given its address */
    RootCell *released = nullptr;     /* on a queue: the next */
    std::atomic<std::uint16_t> home{0};  /* the id of the region it is linked in; shared_id; 0: none */
};
/* cell, from std::malloc(), joins the current heap's roots (link_root()'s status). */
[[nodiscard]] Status link_root_cell(RootCell *cell) noexcept;
/* It is let go of, and freed at once or when its queue is emptied. `own`: the calling thread is
 * the one that uses its current heap (one the program did not start is not). */
void release_root_cell(RootCell *cell, bool own) noexcept;

/* Whether one thread alone is left that may come to a shared object, as the runtime last said (several_threads_are();
 * until then it is taken that there are several). What that thread does to the bits and words of shared objects needs no atomic
 * read-modify-write then. It is said to be false while the one thread is in the call that makes the second, and true when the
 * last but one has done all it does here. (An acquire load: what that thread wrote is seen.) */
SNAKEHEAD_GC_INLINE bool one_thread_left() noexcept { return !detail::several_threads.load(std::memory_order_acquire); }
void several_threads_are(bool several) noexcept;

/* -- the lock of a shared object (T7) --
 *
 * One byte for each cell of a page that has promotion bits, for the runtime to
 * lock a promoted object with (the collector gives it a place and no meaning):
 * null for an object that is not promoted, which no other thread can reach, and
 * for memory outside every heap. p is any address inside the object. */
/* The byte's values, and the runtime's two functions for a thread that has to wait for
 * one: wait() returns with the byte taken; wake() lets one waiter go, when the byte let
 * go was lock_waited. The collector calls them (none set: it tries again until it has it). */
using LockWord = std::uint32_t;
inline constexpr LockWord lock_free = 0, lock_held = 1, lock_waited = 2;
/* The word's lowest two bits are the state; the rest counts how often the lock was let go, so that a
 * read that took no lock knows whether a change came between. */
inline constexpr LockWord lock_state = 3, lock_count = 4;
/* An object's own lock (Type::own_lock) has a second word after it, the note, and a fourth state: lent, to one
 * thread, which then uses the object without taking the lock (lock.hpp; docs/design/threads-gc.md section 14). The rest
 * of a lent word is that thread's number, and the count is in the note: the note's lowest bits say how often the object was
 * taken back. A tracer takes a lent one by itself, as nobody uses what was lent to it while a cycle marks. */
inline constexpr LockWord lock_lent = 3;
/* Lent to no one thread, but open to all: a list whose elements alone are read and stored, with no lock (section 17). It
 * is closed after every thread has come to a safe point, so a tracer, whose thread is at one, may look at it as it is. (No
 * thread has the number: threads.cpp, owners.) */
inline constexpr LockWord lock_open = LockWord{0x3ff} << 2 | lock_lent;
/* (here, as a macro of lock.hpp's would not reach the module's implementation. Elsewhere no lock is lent: a call that orders the memory of
 * all threads is Linux's and Windows'.) */
#if defined(SNAKEHEAD_THREADS) && (defined(__linux__) || defined(_WIN32)) && (defined(__x86_64__) || defined(_M_X64) || defined(__aarch64__) || defined(_M_ARM64)) && \
    !defined(SNAKEHEAD_THREADS_RACY) && !defined(SNAKEHEAD_THREADS_ALONE)
#define SNAKEHEAD_LENDS_LOCKS 1
#endif
/* Two words that the processor reads and writes whole (core.hpp, load_pair) */
#if defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_THREADS_RACY) && defined(__x86_64__) && defined(__GNUC__)
#if defined(__SANITIZE_THREAD__)
#define SNAKEHEAD_NO_WHOLE_PAIRS 1   /* (it does not look into an asm: the other way is tested then) */
#elif defined(__has_feature)
#if __has_feature(thread_sanitizer)
#define SNAKEHEAD_NO_WHOLE_PAIRS 1
#endif
#endif
#if !defined(SNAKEHEAD_NO_WHOLE_PAIRS)
#define SNAKEHEAD_WHOLE_PAIRS 1
#endif
#endif
inline constexpr LockWord note_returns = 15;
SNAKEHEAD_GC_INLINE std::atomic<LockWord> &lock_note(std::atomic<LockWord> &own) noexcept
{
    return *reinterpret_cast<std::atomic<LockWord> *>(reinterpret_cast<std::uintptr_t>(&own) + sizeof(LockWord));
}
/* The count kept in the note of a lent word, and one in its place that no read has seen: the note has room for 28 of the 30 bits. */
inline constexpr LockWord count_kept(LockWord free) noexcept { return (free >> 4) << 4; }
inline constexpr LockWord count_after(LockWord note) noexcept { return (note & ~note_returns) + 16; }
using LockWaitFn = void (*)(std::atomic<LockWord> &byte) noexcept;
using LockWakeFn = void (*)(std::atomic<LockWord> &byte) noexcept;
void set_lock_waits(LockWaitFn wait, LockWakeFn wake) noexcept;

namespace detail {
/* The lock of an object whose type has it in the object itself. */
SNAKEHEAD_GC_INLINE std::atomic<LockWord> *own_lock(const Object *o) noexcept
{
    static_assert(sizeof(Object) % alignof(std::atomic<LockWord>) == 0);
    return reinterpret_cast<std::atomic<LockWord> *>(reinterpret_cast<std::uintptr_t>(o) + sizeof(Object));
}
std::atomic<LockWord> *lock_byte_slow(const void *p, std::uint16_t entry) noexcept;
}  // namespace detail

SNAKEHEAD_GC_INLINE std::atomic<LockWord> *lock_byte(const void *p) noexcept
{
    const std::uint16_t e = detail::entry_of(p);
    if (detail::nothing_shared(e)) [[likely]]
        return nullptr;
    return detail::lock_byte_slow(p, e);
}
#if defined(SNAKEHEAD_GC_STORE_ENTRY)
template <class T>
    requires std::is_base_of_v<Object, T>
SNAKEHEAD_GC_INLINE std::atomic<LockWord> *lock_byte(const T *o) noexcept
{
    if (!shared_at(o)) [[likely]]
        return nullptr;
    if constexpr (requires { o->lock_word; })
        return &o->lock_word;  /* (Type::own_lock) */
    /* (the lock of its cell, from its page's Bits, whose first member the locks are: shared.inc) */
    const std::uintptr_t a = reinterpret_cast<std::uintptr_t>(static_cast<const Object *>(o));
    const auto *pg = reinterpret_cast<const detail::PageHeader *>(a & ~std::uintptr_t{page_size - 1});
    detail::Bits *b = pg->bits.load(std::memory_order_acquire);
    if (b == nullptr) [[unlikely]]
        return detail::lock_byte_slow(o, detail::entry_of(o));
    return reinterpret_cast<std::atomic<LockWord> *>(b) + detail::cell_index(pg, (a & (page_size - 1)) - detail::page_header);
}
#endif

}  // namespace snakehead::gc

#endif
