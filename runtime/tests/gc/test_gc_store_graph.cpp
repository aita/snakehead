// SPDX-License-Identifier: MIT
/*
 * T7's store entry (SPEC.md 5.3): promote_graph() promotes what a value
 * reaches at the store, every object scanned, so that no shared object ever
 * refers to an unpromoted one and no load needs a check; shared_at() answers
 * for any address inside an object.
 */
#include "check.hpp"
#include "shared_test.hpp"

#include <cstdint>
#include <cstring>
#include <memory>

using namespace sharedtest;
namespace gc = snakehead::gc;

namespace {

using Region = std::unique_ptr<TestRegion>;

Region region(std::uint32_t tag) noexcept
{
    return Region(new TestRegion(tag));
}

}  // namespace

TEST(promote_graph_publishes_what_the_value_reaches)
{
    Settle settle;
    Globals globals;
    Region a = region(1), b = region(2);
    Thing *p = nullptr, *x = nullptr, *xx = nullptr, *q = nullptr;
    Array *array = nullptr;
    const gc::SharedStats before = gc::shared_stats();
    a->in([&] {
        p = make();
        x = make();
        xx = make();
        q = make();
        array = make_array();
        CHECK(set(p, 0, x) == Access::ok);
        CHECK(set(x, 0, xx) == Access::ok);
        CHECK(set(xx, 0, p) == Access::ok);  /* a cycle */
        CHECK(array->items[40].set(array, xx) == Access::ok);
        CHECK(set(p, 1, array) == Access::ok);
        CHECK(!gc::shared_at(p) && !gc::shared_at(&p->f[2]) && !gc::shared_at(&array->items[63]));
        CHECK(gc::promote_graph(p) == Access::ok);
        for (Object *o : {static_cast<Object *>(p), static_cast<Object *>(x), static_cast<Object *>(xx),
                          static_cast<Object *>(array)})
            CHECK(gc::is_shared(o) && !gc::is_unscanned(o));
        CHECK(!gc::is_shared(q));
        /* any address inside: a field's, an element's */
        CHECK(gc::shared_at(&p->f[2]) && gc::shared_at(&array->items[63]) && !gc::shared_at(&q->f[1]));
        CHECK(!gc::shared_at(nullptr) && !gc::shared_at(&before));
        CHECK(gc::promote_graph(p) == Access::ok);  /* again: nothing to do */
        CHECK(gc::promote_graph(nullptr) == Access::ok);
        CHECK_EQ(gc::shared_stats().promoted_at_store - before.promoted_at_store, 4);  /* (its own counts included) */
        a->locals = {q};
        return 0;
    });
    /* published, a raw store into a module slot needs nothing more */
    gc::detail::write_slot(&globals.slot[0], p, std::memory_order_release);
    b->in([&] {
        Thing *got = globals.get(0);
        CHECK(got == p && get(got, 0) == x && get(x, 0) == xx);
        return 0;
    });
    CHECK(a->collect() == Status::ok);
    CHECK(shared_cycle({a.get(), b.get()}));
    CHECK(intact(p) && intact(x) && intact(xx) && intact(q) && array->magic == MAGIC);
    CHECK_EQ(gc::shared_stats().violations - before.violations, 0);
    CHECK(globals.set(0, nullptr) == Access::ok);
}

/* An object that refers to nothing goes a way of its own, and a promotion sets its bits in plain steps where one thread
 * is left: published, kept by a cycle, given back and freed all the same. */
TEST(promote_graph_of_objects_that_refer_to_nothing)
{
    for (const bool one : {false, true}) {
        Settle settle;
        Globals globals;
        const OneThread alone(one);
        Region a = region(1);
        std::vector<Thing *> xs;
        const gc::SharedStats before = gc::shared_stats();
        a->in([&] {
            Array *array = make_array();
            CHECK(gc::promote_graph(array) == Access::ok);
            for (int i = 0; i < Array::COUNT; ++i) {
                Thing *x = make(&Thing::plain);
                CHECK(gc::promote_graph(x) == Access::ok && gc::promote_graph(x) == Access::ok);
                CHECK(gc::is_shared(x) && !gc::is_unscanned(x));
                gc::detail::write_slot(reinterpret_cast<Object **>(&array->items[i]), x, std::memory_order_release);
                xs.push_back(x);
            }
            gc::detail::write_slot(&globals.slot[0], array, std::memory_order_release);
            Thing *local = make(&Thing::plain);
            gc::mark_local(local);
            CHECK(gc::promote_graph(local) == Access::local_escape && !gc::is_shared(local));
            CHECK_EQ(gc::shared_stats().promoted_at_store - before.promoted_at_store, Array::COUNT + 1);
            return 0;
        });
        CHECK(a->collect() == Status::ok);
        CHECK(shared_cycle({a.get()}));
        CHECK(a->collect() == Status::ok);
        for (Thing *x : xs)
            CHECK(intact(x) && gc::is_shared(x));
        gc::detail::write_slot(&globals.slot[0], nullptr, std::memory_order_release);
        CHECK(shared_cycle({a.get()}));
        CHECK(a->collect() == Status::ok);
        for (Thing *x : xs)
            CHECK(!allocated(x));
        CHECK_EQ(gc::shared_stats().violations - before.violations, 0);
    }
}

TEST(promote_graph_leaves_region_bound_objects_and_refuses_locals)
{
    Settle settle;
    Region a = region(1);
    a->in([&] {
        Thing *p = make();
        Thing *gen = make(&Thing::node);
        Thing *behind = make();
        CHECK(set(p, 0, gen) == Access::ok);
        CHECK(set(gen, 0, behind) == Access::ok);
        CHECK(gc::promote_graph(p) == Access::ok);
        CHECK(gc::is_shared(p) && !gc::is_shared(gen) && !gc::is_shared(behind));
        Thing *r = make();
        Thing *l = make();
        gc::mark_local(l);
        CHECK(set(r, 0, l) == Access::ok);
        CHECK(gc::promote_graph(r) == Access::local_escape);
        CHECK(!gc::is_shared(l));
        a->locals = {p, r, l};
        return 0;
    });
}

/* A region-bound object (a generator) that another region took out of a shared one: kept while
 * that region refers to it, in a local, then in a shared object again, and no longer. */
TEST(region_bound_object_held_by_another_region)
{
#if defined(SNAKEHEAD_GC_MUTANTS)
    for (int mutant : {0, 54}) {
#else
    for (int mutant : {0}) {
#endif
        Settle settle;
        Globals globals;
        Region a = region(1), b = region(2);
        Thing *gen = nullptr;
        a->in([&] {
            Thing *box = make();
            gen = make(&Thing::node);
            CHECK(set(box, 0, gen) == Access::ok);
            CHECK(gc::promote_graph(box) == Access::ok);
            CHECK(globals.set(0, box) == Access::ok);
            return 0;
        });
        Mutant m(mutant);
        b->in([&] {   /* taken out: box.f[0], now held here alone */
            auto *box = static_cast<Thing *>(globals.raw(0));
            b->locals = {static_cast<Object *>(box->f[0].raw())};
            CHECK(b->locals[0] == gen);
            CHECK(box->f[0].set_shared(nullptr) == Access::ok);
            return 0;
        });
        for (int i = 0; i < 3; ++i) {
            CHECK(shared_cycle({a.get(), b.get()}));
            CHECK(a->collect() == Status::ok);
        }
        CHECK_EQ(intact(gen), mutant == 0);
        if (mutant != 0) {
            b->locals.clear();
            CHECK(globals.set(0, nullptr) == Access::ok);
            continue;
        }
        b->in([&] {   /* stored in a shared object by the region that holds it */
            Thing *other = make();
            CHECK(other->f[0].set_shared(nullptr) == Access::ok);
            CHECK(gc::promote_graph(gen) == Access::ok);
            CHECK(gc::promote_graph(other) == Access::ok);
            gc::detail::write_slot(&globals.slot[1], gen, std::memory_order_release);
            b->locals.clear();
            return 0;
        });
        CHECK(!gc::is_shared(gen));
        CHECK(shared_cycle({a.get(), b.get()}));
        CHECK(a->collect() == Status::ok);
        CHECK(intact(gen));
        CHECK(globals.set(1, nullptr) == Access::ok);
        for (int i = 0; i < 2; ++i) {
            CHECK(shared_cycle({a.get(), b.get()}));
            CHECK(a->collect() == Status::ok);
        }
        CHECK(!intact(gen));
        CHECK(globals.set(0, nullptr) == Access::ok);
    }
}

namespace {
std::atomic<int> traces{0};
void count_trace(Object *o, Tracer &t) noexcept
{
    traces.fetch_add(1);
    trace_thing(o, t);
}
const Type counted{sizeof(Thing), &count_trace};
}  // namespace

/* An object promoted once its region's mark had greyed it is not that mark's to read: other
 * threads change it from then on. */
TEST(promoted_while_grey_is_not_traced_by_its_region)
{
#if defined(SNAKEHEAD_GC_MUTANTS)
    for (int mutant : {0, 53}) {
#else
    for (int mutant : {0}) {
#endif
        Settle settle;
        Region a = region(1);
        a->in([&] {
            Thing *o = make(&counted);
            Thing *x = make();
            CHECK(set(o, 0, x) == Access::ok);
            /* (more than a step's, traced first: as many chains as a drain takes ahead of tracing them) */
            a->locals = {o};
            for (int k = 0; k < 16; ++k) {
                Thing *chain = nullptr;
                for (int i = 0; i < 100000 / 16; ++i) {
                    Thing *next = make();
                    CHECK(set(next, 0, chain) == Access::ok);
                    chain = next;
                }
                a->locals.push_back(chain);
            }
            for (int i = 0; i < 1000; ++i)   /* (what was allocated is behind, and a step short) */
                CHECK(gc::collect_step() == Status::ok);
            traces.store(0);
            gc::request_mark();
            for (int i = 0; i < 1000 && !gc::marking(); ++i)
                CHECK(gc::collect_step() == Status::ok);
            CHECK(gc::marking());
            CHECK_EQ(traces.load(), 0);
            CHECK(gc::promote_graph(o) == Access::ok);
            const int promoting = traces.exchange(0);
            CHECK(promoting > 0);
            Mutant m(mutant);
            for (int i = 0; i < 1000 && gc::marking(); ++i)
                CHECK(gc::collect_step() == Status::ok);
            CHECK(!gc::marking());
            CHECK_EQ(traces.exchange(0), mutant == 0 ? 0 : 1);
            CHECK(intact(o) && intact(x));
            return 0;
        });
    }
}

TEST(shared_at_inside_a_run)
{
    Settle settle;
    Region a = region(1);
    a->in([&] {
        static const Type blob{0, nullptr};
        void *p = nullptr;
        constexpr std::size_t n = 200000;  /* a run of pages */
        CHECK(gc::allocate(n, &p) == Status::ok);
        const Type *type = &blob;
        std::memcpy(p, &type, sizeof type);
        CHECK(gc::adopt(p, static_cast<Object *>(p)) == Status::ok);
        auto *bytes = static_cast<unsigned char *>(p);
        CHECK(!gc::shared_at(bytes + n - 8) && !gc::shared_at(bytes + 70000));
        CHECK(gc::promote_graph(static_cast<Object *>(p)) == Access::ok);
        CHECK(gc::shared_at(bytes) && gc::shared_at(bytes + 70000) && gc::shared_at(bytes + n - 8));
        a->locals = {static_cast<Object *>(p)};
        return 0;
    });
}
