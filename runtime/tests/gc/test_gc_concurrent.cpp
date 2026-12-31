// SPDX-License-Identifier: MIT
/*
 * The shared cycle marked beside the threads (shared.hpp: shared_mark_begin(),
 * shared_mark_some(), shared_mark_end()), against the full stop's mark.
 *
 * One thread plays every region, so each interleaving is the one written; the
 * random test tries many, a step at a time. shared_mark_end() is told to verify: it makes
 * the full stop's mark as well and reports an object that one reaches and the
 * other missed. A mutant leaves out a barrier (50: the stored value of a store,
 * 51: the overwritten one, 52: a change's note of what the object refers to,
 * 55: what moves over the place an array's trace has come to and what goes out after it, 56: a trace
 * begun anew before a rearrangement, 9: a region's marks of shared objects), and must be caught.
 */
#include "check.hpp"
#include "shared_test.hpp"

#include <cstdint>
#include <cstdio>
#include <cstring>
#include <memory>
#include <vector>

using namespace sharedtest;
namespace gc = snakehead::gc;

namespace {

/* An array traced in pieces, whose elements move: a list. */
struct Bag : Object {
    static const Type info;
    static constexpr std::size_t ROOM = 40;
    Object *items[ROOM] = {};
    std::size_t count = 0;
};
void trace_bag(Object *o, Tracer &t) noexcept
{
    auto *b = static_cast<Bag *>(o);
    for (std::size_t i = 0; i < b->count; ++i)
        t.mark(b->items[i]);
}
std::size_t trace_bag_range(Object *o, Tracer &t, std::size_t from, std::uint64_t max_marks) noexcept
{
    auto *b = static_cast<Bag *>(o);
    const std::uint64_t start = t.marks();
    std::size_t i = from;
    do {
        if (i >= b->count)
            return gc::trace_done;
        t.mark(b->items[i++]);
    } while (t.marks() - start < max_marks);
    return i >= b->count ? gc::trace_done : i;
}
const Type Bag::info{sizeof(Bag), &trace_bag, nullptr, false, 0, nullptr, &trace_bag_range};

Bag *make_bag() noexcept
{
    void *p = nullptr;
    if (gc::allocate(sizeof(Bag), &p) != Status::ok)
        return nullptr;
    const Type *type = &Bag::info;
    std::memcpy(p, &type, sizeof type);
    if (gc::adopt(p, static_cast<Object *>(p)) != Status::ok)
        return nullptr;
    const Type *outer = gc::constructing();
    gc::set_constructing(type);
    Bag *b = ::new (p) Bag();
    gc::set_constructing(outer);
    return b;
}

Object *raw(Thing *holder, int i) noexcept
{
    return gc::detail::read_slot(reinterpret_cast<Object **>(&holder->f[i]), std::memory_order_acquire);
}

/* The changes as the runtime makes them (snakehead/core.hpp, lock.hpp): the value published
 * first, then the barrier of the change. */
void put(Thing *holder, int i, Object *value) noexcept
{
    gc::publish_at(holder, value);
    Object **slot = reinterpret_cast<Object **>(&holder->f[i]);
    if (gc::shared_at(holder)) {
        if (gc::marking() && value != nullptr)
            gc::detail::log_store(*gc::detail::current, value);
        if (gc::shared_mark_under_way())
            gc::shade_overwritten(gc::detail::exchange_slot(slot, value));
        else
            gc::detail::write_slot(slot, value, std::memory_order_release);
    } else {
        CHECK(set(holder, i, value) == Access::ok);
    }
}
void put(Globals &g, int i, Object *value) noexcept
{
    CHECK(value == nullptr || gc::promote_graph(value) == Access::ok);
    gc::detail::write_slot(&g.slot[i], value, std::memory_order_release);
}
/* a shared bag's change, its lock held */
template <class Fn>
void change(Bag *b, Fn &&fn) noexcept
{
    std::atomic<gc::LockWord> *lock = gc::lock_byte(b);
    if (lock != nullptr) {
        lock->store(gc::lock_held);
        if (gc::shared_mark_under_way())
            gc::before_change(b);
    } else {
        gc::before_move(b);
    }
    fn();
    if (lock != nullptr)
        lock->store(gc::lock_free);
}
void append(Bag *b, Object *value) noexcept
{
    if (b->count == Bag::ROOM)
        return;
    gc::publish_at(b, value);
    change(b, [&] { b->items[b->count++] = value; });
    if (gc::marking() && value != nullptr)
        gc::detail::log_store(*gc::detail::current, value);   /* the region's own barrier */
}
Object *pop_first(Bag *b) noexcept
{
    if (b->count == 0)
        return nullptr;
    Object *o = b->items[0];
    change(b, [&] {
        std::memmove(&b->items[0], &b->items[1], (b->count - 1) * sizeof(Object *));
        b->items[--b->count] = nullptr;
    });
    return o;
}

/* The same three as the runtime's list makes them, which looks at no more elements than change. */
template <class Fn>
void locked(Bag *b, Fn &&fn) noexcept
{
    std::atomic<gc::LockWord> *lock = gc::lock_byte(b);
    if (lock != nullptr)
        lock->store(gc::lock_held);
    fn();
    if (lock != nullptr)
        lock->store(gc::lock_free);
}
Object *pop_at(Bag *b, std::size_t i) noexcept
{
    if (i >= b->count)
        return nullptr;
    Object *o = b->items[i];
    locked(b, [&] {
        const std::size_t own = gc::mark_goes_on_from(b);
        if (own != gc::trace_done && own > i && own < b->count)
            gc::detail::log_store(*gc::detail::current, b->items[own]);
        if (gc::shared_at(b) && gc::shared_mark_under_way()) {
            gc::shade_overwritten(o);
            const std::size_t at = gc::shared_mark_reached(b);
            if (at != gc::trace_done && at > i && at < b->count)
                gc::shade_overwritten(b->items[at]);
        }
        std::memmove(&b->items[i], &b->items[i + 1], (b->count - 1 - i) * sizeof(Object *));
        b->items[--b->count] = nullptr;
    });
    return o;
}
void turn(Bag *b) noexcept
{
    locked(b, [&] {
        gc::mark_again(b);
        if (gc::shared_at(b) && gc::shared_mark_under_way())
            gc::shared_mark_again(b);
        for (std::size_t i = 0, j = b->count; i + 1 < j; ++i) {
            Object *const other = b->items[--j];
            b->items[j] = b->items[i];
            b->items[i] = other;
        }
    });
}
/* (all of them out, into a bag of this region's that is shared as it is: what nobody holds is
 * still what another region may have loaded) */
void empty(Bag *b) noexcept
{
    Bag *gone = make_bag();
    locked(b, [&] {
        if (gc::shared_at(b) && gc::shared_mark_under_way() && gc::shared_mark_reached(b) < b->count) {
            std::memcpy(gone->items, b->items, sizeof b->items);
            gone->count = b->count;
            gc::publish_whole(gone);
        }
        std::memset(b->items, 0, sizeof b->items);
        b->count = 0;
    });
}

struct World {
    std::vector<std::unique_ptr<TestRegion>> regions;
    std::vector<gc::Region> list;
    Heap &tests;  /* the thread's own heap, which holds what other tests left */

    explicit World(int n) noexcept : tests(gc::current_heap())
    {
        for (int i = 0; i < n; ++i)
            regions.emplace_back(new TestRegion(static_cast<std::uint32_t>(i + 1)));
        list.resize(regions.size() + 1);
    }
    gc::Region *all() noexcept
    {
        list.back() = gc::Region{&tests, nullptr, nullptr, nullptr, nullptr};
        gc::Region *next = &list.back();
        for (std::size_t i = 0; i < regions.size(); ++i) {
            list[i] = gc::Region{&regions[i]->heap, nullptr, nullptr, nullptr, next};
            next = &list[i];
        }
        return next;
    }
    TestRegion &operator[](std::size_t i) noexcept { return *regions[i]; }
    void begin() noexcept
    {
        finish_shared_sweep();
        gc::shared_mark_begin(all());
        CHECK(gc::shared_mark_under_way());
    }
    /* the end's stop: whether every object the full stop's mark reaches was marked */
    bool end() noexcept
    {
        bool ended = false;
        std::uint32_t in_stop = 0;
        const Status st = gc::shared_mark_end(all(), ~std::uint64_t{0}, true, &ended, &in_stop);
        if (st == Status::ok) {
            CHECK(ended && !gc::shared_mark_under_way());
        } else {   /* (a mutant's: the marks are whole now, and the cycle can end) */
            CHECK(gc::detail::mutant != 0);
            gc::shared_boundary_end();
        }
        finish_shared_sweep();
        return st == Status::ok;
    }
    void mark(std::size_t i) noexcept { CHECK(regions[i]->collect() == Status::ok); }
    void trace_all() noexcept
    {
        while (!gc::shared_mark_some(~std::uint32_t{0}, ~std::uint64_t{0})) {
        }
    }
};

}  // namespace

/* -- each barrier ------------------------------------------------------------------ */

TEST(concurrent_mark_the_value_a_store_publishes)
{
    /* x is region 0's alone. It goes into a shared object already traced, and out of the
     * region's roots before that region marks. */
    for (int mutant : {0, 50}) {
        Settle settle;
        Globals globals;
        World w(2);
        Thing *h = nullptr, *x = nullptr;
        w[0].in([&] {
            h = make();
            x = make();
            put(globals, 0, h);
            put(globals, 1, x);   /* shared already: its promotion shades nothing below */
            put(globals, 1, nullptr);
            w[0].locals = {x};
        });
        Mutant m(mutant);
        w.begin();
        w.trace_all();
        w[0].in([&] { put(h, 0, x); });
        w[0].locals.clear();
        w.mark(0);
        w.mark(1);
        CHECK(w.end() == (mutant == 0));
        CHECK(mutant != 0 || intact(x));
    }
}

TEST(concurrent_mark_the_value_a_store_overwrites)
{
    /* Region 1, its mark over, loads x out of h, not traced yet, and overwrites it there. */
    for (int round = 0; round < 4; ++round) {
        const int mutant = round % 2 == 0 ? 0 : 51;
        Settle settle;
        Globals globals;
        World w(2);
        Thing *h = nullptr, *x = nullptr;
        w[0].in([&] {
            h = make(round < 2 ? &Thing::data : &Thing::words);
            x = make();
            put(h, 0, x);
            put(globals, 0, h);
        });
        Mutant m(mutant);
        w.begin();
        w.mark(0);
        w.mark(1);
        w[1].in([&] {
            w[1].locals = {raw(h, 0)};
            put(h, 0, nullptr);
        });
        w.trace_all();
        /* (region 1 is not marked again: only the full mark finds x in its roots) */
        CHECK(w.end() == (mutant == 0));
        CHECK(mutant != 0 || intact(x));
    }
}

TEST(concurrent_mark_what_a_region_holds)
{
    for (int mutant : {0, 9}) {
        Settle settle;
        Globals globals;
        World w(2);
        Thing *x = nullptr;
        w[0].in([&] {
            x = make();
            put(globals, 0, x);
        });
        w[1].in([&] {
            w[1].locals = {globals.get(0)};
            put(globals, 0, nullptr);
        });
        Mutant m(mutant);
        w.begin();
        w.trace_all();
        w.mark(0);
        w.mark(1);
        /* (the full mark is a region's too, and misses the same: what is freed tells) */
        CHECK(w.end());
        w.mark(0);
        CHECK_EQ(allocated(x), mutant == 0);
    }
}

TEST(concurrent_mark_a_change_of_an_array_partway_traced)
{
    /* The array's trace is at its third element; the first goes, and the others move down
     * over it, one of them under the trace. */
    for (int mutant : {0, 52}) {
        Settle settle;
        Globals globals;
        World w(2);
        Bag *b = nullptr;
        std::vector<Thing *> xs;
        w[0].in([&] {
            b = make_bag();
            for (int i = 0; i < 12; ++i) {
                xs.push_back(make());
                append(b, xs.back());
            }
            put(globals, 0, b);
        });
        Mutant m(mutant);
        w.begin();
        CHECK(!gc::shared_mark_some(1, 4));   /* four elements in */
        w[1].in([&] {
            for (int i = 0; i < 3; ++i)
                (void)pop_first(b);
        });
        w.mark(0);
        w.mark(1);
        CHECK(w.end() == (mutant == 0));
        for (int i = 3; mutant == 0 && i < 12; ++i)
            CHECK(intact(xs[static_cast<std::size_t>(i)]));
    }
}

TEST(concurrent_mark_waits_for_no_lock)
{
    /* an object in the middle of an operation: put off, and traced once its lock is free */
    Settle settle;
    Globals globals;
    World w(1);
    Thing *h = nullptr, *x = nullptr;
    w[0].in([&] {
        h = make();
        x = make();
        put(h, 0, x);
        put(globals, 0, h);
    });
    w.begin();
    std::atomic<gc::LockWord> *lock = gc::lock_byte(h);
    CHECK(lock != nullptr);
    lock->store(gc::lock_held);
    for (int i = 0; i < 5; ++i)
        CHECK(!gc::shared_mark_some(100, 100));
    lock->store(gc::lock_free);
    w.trace_all();
    CHECK((lock->load() & gc::lock_state) == gc::lock_free);
    CHECK(w.end());
    CHECK(intact(x));
}

TEST(concurrent_mark_frees_what_a_full_stop_frees_a_cycle_later)
{
    Settle settle;
    Globals globals;
    World w(2);
    Thing *x = nullptr, *y = nullptr;
    w[0].in([&] {
        x = make(&Thing::finalized);
        y = make(&Thing::finalized);
        put(globals, 0, x);
        put(globals, 1, y);
        put(globals, 1, nullptr);   /* dead before the cycle */
    });
    const int before = finalized_things.load();
    w.begin();
    w[1].in([&] { put(globals, 0, nullptr); });   /* dead during it: kept, shaded in the first stop */
    CHECK(w.end());
    w.mark(0);
    CHECK_EQ(finalized_things.load(), before + 1);
    w.begin();
    CHECK(w.end());
    w.mark(0);
    CHECK_EQ(finalized_things.load(), before + 2);
}

/* -- any interleaving ---------------------------------------------------------------- */

namespace {

struct Random {
    std::uint64_t s;
    std::uint64_t next() noexcept
    {
        s ^= s << 13;
        s ^= s >> 7;
        s ^= s << 17;
        return s;
    }
    std::size_t below(std::size_t n) noexcept { return static_cast<std::size_t>((next() >> 16) % n); }
};

/* The object at the end of a random path from a module slot or from what the region holds, with
 * the holder and field it was found in (null: a root). */
struct Place {
    Object *holder = nullptr;
    int field = 0;
    Object *o = nullptr;
};
Place wander(Random &r, Globals &globals, TestRegion &me) noexcept
{
    Place at;
    at.o = r.below(3) == 0 ? me.locals[r.below(me.locals.size())] : globals.raw(static_cast<int>(r.below(FIELDS)));
    for (std::size_t steps = r.below(5); steps != 0 && at.o != nullptr; --steps) {
        Place next;
        next.holder = at.o;
        if (at.o->type == &Bag::info) {
            auto *b = static_cast<Bag *>(at.o);
            if (b->count == 0)
                break;
            next.field = static_cast<int>(r.below(b->count));
            next.o = b->items[next.field];
        } else {
            next.field = static_cast<int>(r.below(FIELDS));
            next.o = raw(static_cast<Thing *>(at.o), next.field);
        }
        /* (an object bound to another region is not this one's to use) */
        if (next.o == nullptr || gc::load_check(next.o) != Access::ok)
            break;
        at = next;
    }
    return at;
}

void give(Random &r, Object *holder, Object *value) noexcept
{
    if (holder->type == &Bag::info)
        append(static_cast<Bag *>(holder), value);
    else if (holder->type != &Thing::plain)
        put(static_cast<Thing *>(holder), static_cast<int>(r.below(FIELDS)), value);
}

/* One cycle over a random graph that three regions share, each region marked once, at a random
 * moment of random changes and pieces of the trace. False: the mark missed an object. */
bool episode(std::uint64_t seed) noexcept
{
    Settle settle;
    Globals globals;
    constexpr std::size_t n = 3, held = 3;
    World w(n);
    Random r{seed * 0x9e3779b97f4a7c15ULL + 1};
    const OneThread alone(seed % 2 != 0);
    const auto one = [&r] { return make(r.below(4) == 0 ? &Thing::plain : r.below(2) == 0 ? &Thing::words : &Thing::data); };
    for (std::size_t i = 0; i < n; ++i)
        w[i].in([&] {
            w[i].locals.assign(held, nullptr);
            std::vector<Object *> made;
            for (int k = 0; k < 14; ++k) {
                Object *o = r.below(3) == 0 ? static_cast<Object *>(make_bag()) : one();
                for (int e = 0; k != 0 && e < 3; ++e)
                    give(r, o, made[r.below(made.size())]);
                made.push_back(o);
            }
            put(globals, static_cast<int>(i), made.back());
            w[i].locals[0] = made[r.below(made.size())];   /* (shared, or its own) */
            w[i].locals[1] = r.below(2) == 0 ? make(&Thing::node) : make();
            /* (shared, and this region's alone since) */
            w[i].locals[2] = make();
            put(globals, static_cast<int>(i), w[i].locals[2]);
            put(globals, static_cast<int>(i), made.back());
        });
    w.begin();
    bool marked[n] = {};
    for (std::size_t k = 60 + r.below(60); k != 0; --k) {
        const std::size_t i = r.below(n);
        TestRegion &me = w[i];
        Heap::Scope scope(me.heap);
        Object *&hand = me.locals[r.below(held)];
        switch (r.below(12)) {
        case 0:
        case 1:
        case 2:
            (void)gc::shared_mark_some(1, 1 + r.below(3));
            break;
        case 3:
            if (!marked[i])
                CHECK(gc::collect() == Status::ok);
            marked[i] = true;
            break;
        case 4:   /* loaded */
            hand = wander(r, globals, me).o;
            break;
        case 5:
        case 6: {   /* taken out of where it was, and held */
            const Place at = wander(r, globals, me);
            if (at.holder == nullptr)
                break;
            hand = at.o;
            if (at.holder->type == &Bag::info)
                (void)pop_at(static_cast<Bag *>(at.holder), static_cast<std::size_t>(at.field));
            else
                put(static_cast<Thing *>(at.holder), at.field, nullptr);
            break;
        }
        case 7: {   /* given to another holder, and let go of */
            const Place at = wander(r, globals, me);
            if (at.o != nullptr && hand != nullptr)
                give(r, at.o, hand);
            hand = nullptr;
            break;
        }
        case 8:
            hand = r.below(4) == 0 ? static_cast<Object *>(make_bag()) : one();
            break;
        case 9:
            if (hand == nullptr || hand->type != &Thing::node)
                put(globals, static_cast<int>(r.below(FIELDS)), hand);
            break;
        case 10:
        case 11: {
            Object *const o = wander(r, globals, me).o;
            if (o == nullptr || o->type != &Bag::info)
                break;
            Bag *const b = static_cast<Bag *>(o);
            if (r.below(3) != 0) {
                turn(b);
            } else {
                Object *const kept = b->count != 0 ? b->items[r.below(b->count)] : nullptr;
                if (kept != nullptr && gc::load_check(kept) == Access::ok)
                    hand = kept;
                empty(b);
            }
            break;
        }
        }
    }
    return w.end();
}

}  // namespace

TEST(concurrent_mark_a_few_shaded_where_an_array_moves)
{
    /* The same, with no more than what moves over the place shaded; the order turned; and all taken out. */
    for (int what : {0, 1, 2})
        for (int mutant : {0, 55, 56}) {
            if (mutant != 0 && (mutant == 56) != (what == 1))
                continue;
            Settle settle;
            Globals globals;
            World w(2);
            Bag *b = nullptr;
            std::vector<Thing *> xs;
            w[0].in([&] {
                b = make_bag();
                for (int i = 0; i < 12; ++i) {
                    xs.push_back(make());
                    append(b, xs.back());
                }
                put(globals, 0, b);
            });
            Mutant m(mutant);
            w.begin();
            CHECK(!gc::shared_mark_some(1, 4));   /* four elements in */
            CHECK_EQ(gc::shared_mark_reached(b), mutant == 55 ? gc::trace_done : std::size_t{4});
            if (what == 2)
                w.mark(1);   /* (before it loads one of them: only the change can shade that one) */
            w[1].in([&] {
                if (what == 0) {
                    for (int i = 0; i < 3; ++i)
                        (void)pop_at(b, 1);
                } else if (what == 1) {
                    turn(b);
                    CHECK_EQ(gc::shared_mark_reached(b), std::size_t{mutant == 56 ? 4u : 0u});
                } else {
                    w[1].locals.push_back(b->items[9]);
                    empty(b);
                }
            });
            w.mark(0);
            if (what != 2)
                w.mark(1);
            CHECK(w.end() == (mutant == 0));
            for (int i = what == 2 ? 9 : 4; mutant == 0 && i < (what == 2 ? 10 : 12); ++i)
                CHECK(intact(xs[static_cast<std::size_t>(i)]));
        }
}

TEST(concurrent_mark_any_interleaving)
{
    const std::uint64_t before = gc::shared_stats().violations;
    int missed = 0;
    for (std::uint64_t seed = 1; seed <= 4000; ++seed)
        missed += episode(seed) ? 0 : 1;
    CHECK_EQ(missed, 0);
    CHECK_EQ(gc::shared_stats().violations, before);
    /* and what it is worth: each barrier left out is found */
    for (int mutant : {50, 51, 55, 56}) {
        Mutant m(mutant);
        std::uint64_t seed = 1;
        while (seed <= 4000 && episode(seed))
            ++seed;
        CHECK(seed <= 4000);
        std::printf("  report: mutant %d missed an object in episode %d\n", mutant, static_cast<int>(seed));
    }
}
