// SPDX-License-Identifier: MIT
/*
 * What the tests of the shared heap and of promotion share (test_gc_shared.cpp,
 * test_gc_promotion.cpp): an object with three
 * reference fields in the three kinds (data, region-bound, with a finalizer),
 * a region to make them in (a heap, its "locals" as roots), module-level
 * slots, and a whole shared cycle driven on one thread.
 */
#ifndef SNAKEHEAD_GC_TESTS_SHARED_TEST_HPP
#define SNAKEHEAD_GC_TESTS_SHARED_TEST_HPP

#include "snakehead/gc/gc.hpp"
#include "snakehead/gc/shared.hpp"

#include <atomic>
#include <cstdint>
#include <cstring>
#include <new>
#include <vector>

namespace sharedtest {

using snakehead::gc::Access;
using snakehead::gc::Heap;
using snakehead::gc::Object;
using snakehead::gc::Slot;
using snakehead::gc::Status;
using snakehead::gc::Tracer;
using snakehead::gc::Type;

inline constexpr std::uint64_t MAGIC = 0x5ba6ed0b1ec7ULL;
inline constexpr int FIELDS = 3;

struct Thing : Object {
    static const Type data;       /* promoted when a shared object refers to it */
    static const Type node;       /* region-bound */
    static const Type finalized;  /* data, counted when finalized */
    static const Type plain;      /* data that refers to nothing: its fields stay null */
    static const Type words;      /* data that the concurrent mark traces with no lock (Type::by_words) */
    Slot<Object> f[FIELDS];
    std::uint64_t magic = MAGIC;
    std::uint64_t serial = 0;
};

inline std::atomic<int> finalized_things{0};

inline void trace_thing(Object *o, Tracer &t) noexcept
{
    auto *thing = static_cast<Thing *>(o);
    for (Slot<Object> &s : thing->f)
        s.trace(t);
}

inline void finalize_thing(Object *o) noexcept
{
    static_cast<Thing *>(o)->magic = 0;
    finalized_things.fetch_add(1);
}

inline const Type Thing::data{sizeof(Thing), &trace_thing};
inline const Type Thing::node{sizeof(Thing), &trace_thing, nullptr, false, 0, nullptr, nullptr, true};
inline const Type Thing::finalized{sizeof(Thing), &trace_thing, &finalize_thing};
inline const Type Thing::plain{sizeof(Thing), nullptr};
inline const Type Thing::words = [] {
    Type t{sizeof(Thing), &trace_thing};
    t.by_words = true;
    return t;
}();

inline Thing *construct(void *p, const Type *type) noexcept
{
    const Type *outer = snakehead::gc::constructing();
    snakehead::gc::set_constructing(type);
    Thing *t = ::new (p) Thing();
    snakehead::gc::set_constructing(outer);
    return t;
}

/* A Thing of the current heap (null: the allocation failed). */
inline Thing *make(const Type *type = &Thing::data) noexcept
{
    void *p = nullptr;
    if (snakehead::gc::allocate(sizeof(Thing), &p) != Status::ok)
        return nullptr;
    std::memcpy(p, &type, sizeof type);
    if (snakehead::gc::adopt(p, static_cast<Object *>(p)) != Status::ok)
        return nullptr;
    return construct(p, type);
}

/* A Thing of the shared heap. */
inline Thing *make_shared(const Type *type = &Thing::data) noexcept
{
    void *p = nullptr;
    if (snakehead::gc::allocate_shared(sizeof(Thing), &p) != Status::ok)
        return nullptr;
    std::memcpy(p, &type, sizeof type);
    if (snakehead::gc::adopt_shared(p, static_cast<Object *>(p)) != Status::ok)
        return nullptr;
    return construct(p, type);
}

/* holder.f[i] = value through the store entry. */
inline Access set(Thing *holder, int i, Object *value) noexcept
{
    return holder->f[i].set(holder, static_cast<Thing *>(value));
}

/* holder.f[i] through the load check (null when refused, or null). */
inline Thing *get(Thing *holder, int i, Access *access = nullptr) noexcept
{
    Access a;
    Object *o = holder->f[i].load(&a);
    if (access != nullptr)
        *access = a;
    return static_cast<Thing *>(o);
}

/* An object with 64 reference fields (a large object: a cell of a medium class). */
struct Array : Object {
    static const Type info;
    static constexpr int COUNT = 64;
    Slot<Object> items[COUNT];
    std::uint64_t magic = MAGIC;
};

inline void trace_array(Object *o, Tracer &t) noexcept
{
    for (Slot<Object> &s : static_cast<Array *>(o)->items)
        s.trace(t);
}

inline const Type Array::info{sizeof(Array), &trace_array};

/* An Array of the current heap. */
inline Array *make_array() noexcept
{
    void *p = nullptr;
    if (snakehead::gc::allocate(sizeof(Array), &p) != Status::ok)
        return nullptr;
    const Type *type = &Array::info;
    std::memcpy(p, &type, sizeof type);
    if (snakehead::gc::adopt(p, static_cast<Object *>(p)) != Status::ok)
        return nullptr;
    const Type *outer = snakehead::gc::constructing();
    snakehead::gc::set_constructing(type);
    Array *a = ::new (p) Array();
    snakehead::gc::set_constructing(outer);
    return a;
}

/* Whether o's cell is allocated (o in a page of a heap or of the shared space). */
inline bool allocated(const Object *o) noexcept
{
    const std::uint16_t e = snakehead::gc::detail::entry_of(o);
    if ((e & snakehead::gc::detail::id_mask) == 0 || (e & snakehead::gc::detail::cont_bit) != 0)
        return false;
    const auto a = reinterpret_cast<std::uintptr_t>(o);
    const snakehead::gc::detail::PageHeader *pg = snakehead::gc::detail::page_of(o);
    const std::size_t i = (a - reinterpret_cast<std::uintptr_t>(pg) - snakehead::gc::detail::page_header) / pg->cell;
    return (pg->alloc[i >> 6] & (std::uint64_t{1} << (i & 63))) != 0;
}

/* Allocated and never finalized or overwritten. */
inline bool intact(const Thing *t) noexcept
{
    return allocated(t) && t->magic == MAGIC;
}

/* A region as the tests need one: a heap, and its locals (roots of its marks). */
struct TestRegion {
    Heap heap;
    std::vector<Object *> locals;

    explicit TestRegion(std::uint32_t tag = 0) noexcept
    {
        Heap::Scope scope(heap);
        (void)snakehead::gc::add_root_tracer(&TestRegion::trace, this);
        snakehead::gc::set_heap_tag(tag);
    }
    TestRegion(const TestRegion &) = delete;
    TestRegion &operator=(const TestRegion &) = delete;

    static void trace(Tracer &t, void *data) noexcept
    {
        for (Object *o : static_cast<TestRegion *>(data)->locals)
            t.mark(o);
    }
    /* fn() run as the region's code. */
    template <class Fn>
    auto in(Fn &&fn) noexcept
    {
        Heap::Scope scope(heap);
        return fn();
    }
    Status collect() noexcept
    {
        Heap::Scope scope(heap);
        return snakehead::gc::collect();
    }
    std::uint16_t id() noexcept { return heap.state.id; }
};

/* Module-level slots: roots of the shared cycle. */
struct Globals {
    Object *slot[4] = {};

    Globals() noexcept { (void)snakehead::gc::add_shared_root_tracer(&Globals::trace, this); }
    ~Globals() noexcept { snakehead::gc::remove_shared_root_tracer(&Globals::trace, this); }
    Globals(const Globals &) = delete;
    Globals &operator=(const Globals &) = delete;

    static void trace(Tracer &t, void *data) noexcept
    {
        for (Object *&o : static_cast<Globals *>(data)->slot)
            t.slot(&o);
    }
    Access set(int i, Object *value) noexcept { return snakehead::gc::store_shared(&slot[i], value); }
    /* The slot through the load check. */
    Thing *get(int i, Access *access = nullptr) noexcept
    {
        Object *o = snakehead::gc::detail::read_slot(&slot[i], std::memory_order_acquire);
        const Access a = snakehead::gc::load_check(o);
        if (access != nullptr)
            *access = a;
        return a == Access::ok ? static_cast<Thing *>(o) : nullptr;
    }
    Object *raw(int i) noexcept { return snakehead::gc::detail::read_slot(&slot[i], std::memory_order_acquire); }
};

/* The shared cycle's sweep, to its end. */
inline void finish_shared_sweep() noexcept
{
    snakehead::gc::SharedBoxReport rep;
    do {
        snakehead::gc::shared_collect_until(INT64_MAX, &rep);
    } while (rep.sweeping);
}

/* The rest of a shared cycle whose mark has begun: every region that still
 * owes the cycle a mark (and the calling thread's own heap) marks, the cycle
 * traces, until its mark ends; then its sweep. False if the mark did not end. */
inline bool finish_shared_cycle(std::initializer_list<TestRegion *> regions) noexcept
{
    for (int round = 0; round < 8 && snakehead::gc::shared_marking(); ++round) {
        if (snakehead::gc::owes_shared_mark())
            (void)snakehead::gc::collect();
        for (TestRegion *r : regions)
            if (r->in([] { return snakehead::gc::owes_shared_mark(); }))
                (void)r->collect();
        snakehead::gc::shared_collect_until(INT64_MAX);
        snakehead::gc::shared_boundary_end();
    }
    if (snakehead::gc::shared_marking())
        return false;
    finish_shared_sweep();
    return true;
}

/* A whole shared cycle, begun now. */
inline bool shared_cycle(std::initializer_list<TestRegion *> regions) noexcept
{
    finish_shared_sweep();
    snakehead::gc::shared_boundary_begin(true);
    if (!snakehead::gc::shared_marking())
        return false;
    return finish_shared_cycle(regions);
}

/* Sets the model's mutant (two at once at most) while it lives, then puts back what was set. */
struct Mutant {
    explicit Mutant(int a, int b = 0) noexcept : outer_a(snakehead::gc::detail::mutant), outer_b(snakehead::gc::detail::mutant2)
    {
        snakehead::gc::detail::mutant = a;
        snakehead::gc::detail::mutant2 = b;
    }
    ~Mutant() noexcept
    {
        snakehead::gc::detail::mutant = outer_a;
        snakehead::gc::detail::mutant2 = outer_b;
    }
    Mutant(const Mutant &) = delete;
    Mutant &operator=(const Mutant &) = delete;

    int outer_a, outer_b;
};

/* Says that one thread is left while it lives (snakehead::gc::one_thread_left()), as it is in a test that starts none. */
struct OneThread {
    explicit OneThread(bool one) noexcept { snakehead::gc::several_threads_are(!one); }
    ~OneThread() noexcept { snakehead::gc::several_threads_are(true); }
    OneThread(const OneThread &) = delete;
    OneThread &operator=(const OneThread &) = delete;
};

/* Declared first in a test: when the test's regions have ended, runs shared
 * cycles until none of them waits for its pages' release, so the next test
 * starts with no region ended. */
struct Settle {
    Settle() noexcept = default;
    ~Settle() noexcept
    {
        for (int k = 0; k < 6 && snakehead::gc::shared_stats().ended_regions != 0; ++k)
            (void)shared_cycle({});
        finish_shared_sweep();
    }
    Settle(const Settle &) = delete;
    Settle &operator=(const Settle &) = delete;
};

}  // namespace sharedtest

#endif
