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
        a->locals = {q};
        return 0;
    });
    CHECK_EQ(gc::shared_stats().promoted_at_store - before.promoted_at_store, 4);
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
