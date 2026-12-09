/*
 * The shared heap (HG5): objects made in the shared space, the cycle that
 * collects it (its roots, the regions' marks it waits for, its barriers W1 to
 * W4, its sweep and the reuse of what it frees), its time boxes, and the limit
 * L_s with the pacer's debt (N5).
 *
 * One thread plays every region here (a Heap::Scope at a time), so each
 * interleaving is the one written. (A stress test that raced real threads ran
 * under the engine's region pool, and went with it; the shared heap is out of
 * use since execution model v5.)
 */
#include "check.hpp"
#include "shared_test.hpp"

#include <cstddef>
#include <cstdint>
#include <cstring>
#include <memory>
#include <vector>

using namespace sharedtest;
namespace gc = snakehead::gc;

namespace {

bool in_shared_space(const Object *o) noexcept
{
    return gc::detail::entry_of(o) == gc::detail::shared_id;
}

std::int64_t ticking(void *data) noexcept
{
    return (*static_cast<std::int64_t *>(data))++;
}

}  // namespace

TEST(shared_objects_live_in_the_shared_space)
{
    TestRegion a(1);
    const gc::SharedStats before = gc::shared_stats();
    a.in([&] {
        Thing *s = make_shared();
        Thing *own = make();
        CHECK(s != nullptr && own != nullptr);
        CHECK(in_shared_space(s));
        CHECK(gc::is_shared(s));
        CHECK(!gc::is_unscanned(s));
        CHECK(!gc::is_shared(own));
        CHECK_EQ(gc::detail::entry_of(own), a.id());
        CHECK(s->magic == MAGIC && s->f[0].raw() == nullptr);
        /* large ones too: a cell of a medium class, and a run */
        static const Type blob{0, nullptr};
        for (std::size_t n : {std::size_t{2000}, std::size_t{100000}}) {
            void *p = nullptr;
            CHECK(gc::allocate_shared(n, &p) == Status::ok);
            const Type *type = &blob;
            std::memcpy(p, &type, sizeof type);
            CHECK(gc::adopt_shared(p, static_cast<Object *>(p)) == Status::ok);
            CHECK(in_shared_space(static_cast<Object *>(p)));
            bool zero = true;
            for (std::size_t i = sizeof(void *); i < n; ++i)
                zero = zero && static_cast<unsigned char *>(p)[i] == 0;
            CHECK(zero);
        }
        return 0;
    });
    const gc::SharedStats after = gc::shared_stats();
    CHECK_EQ(after.allocated_bytes - before.allocated_bytes, sizeof(Thing) + 2000 + 100000);
    CHECK(shared_cycle({&a}));
}

TEST(shared_cycle_keeps_what_slots_and_regions_reach)
{
    Globals globals;
    TestRegion a(1), b(2);
    Thing *by_slot = nullptr, *below = nullptr, *by_region = nullptr, *by_region_object = nullptr;
    std::vector<Thing *> garbage;
    const int finalized_before = finalized_things.load();
    a.in([&] {
        by_slot = make_shared();
        below = make_shared();
        CHECK(by_slot->f[0].set_shared(below) == Access::ok);
        CHECK(globals.set(0, by_slot) == Access::ok);
        for (int i = 0; i < 5000; ++i)  /* (enough to fill pages: 5000 x 48 bytes) */
            garbage.push_back(make_shared(i % 2 ? &Thing::finalized : &Thing::data));
        return 0;
    });
    b.in([&] {
        /* b holds one in a local, and one in an object of its own */
        by_region = make_shared();
        b.locals.push_back(by_region);
        Thing *own = make();
        by_region_object = make_shared(&Thing::finalized);
        CHECK(set(own, 1, by_region_object) == Access::ok);
        b.locals.push_back(own);
        return 0;
    });
    const std::uint64_t pages = gc::shared_stats().pages;
    CHECK(shared_cycle({&a, &b}));
    CHECK(intact(by_slot) && intact(below) && intact(by_region) && intact(by_region_object));
    int freed = 0;
    for (Thing *g : garbage)
        freed += allocated(g) ? 0 : 1;
    CHECK_EQ(freed, 5000);
    CHECK_EQ(finalized_things.load() - finalized_before, 2500);
    const gc::SharedStats st = gc::shared_stats();
    CHECK(st.live_objects >= 4);
    /* what the sweep freed is allocated from again (sweep on take): no more pages for the next 5000 */
    CHECK(st.pages <= pages);
    a.in([&] {
        for (int i = 0; i < 5000; ++i)
            CHECK(make_shared() != nullptr);
        return 0;
    });
    CHECK(gc::shared_stats().pages <= pages);
    /* dropped by the region: gone at the next cycle, its finalizer run */
    b.locals.clear();
    CHECK(shared_cycle({&a, &b}));
    CHECK(!allocated(by_region) && !allocated(by_region_object));
    CHECK_EQ(finalized_things.load() - finalized_before, 2501);
    CHECK(intact(by_slot) && intact(below));
    CHECK(globals.set(0, nullptr) == Access::ok);
    CHECK(shared_cycle({&a, &b}));
    CHECK(!allocated(by_slot) && !allocated(below));
}

#if defined(SNAKEHEAD_GC_DEBUG)
/* The shared cycle's sweep fills what it frees too: a small cell whole
 * (threaded when a heap takes its page), a medium cell past its free-list link. */
TEST(shared_sweep_poisons_freed_cells_in_a_debug_build)
{
    constexpr unsigned char freed_byte = 0xdb;  /* gc.cpp's */
    const auto filled = [](const void *p, std::size_t from, std::size_t to) noexcept {
        for (std::size_t k = from; k < to; ++k)
            if (static_cast<const unsigned char *>(p)[k] != freed_byte)
                return false;
        return true;
    };
    TestRegion a(1);
    Thing *small = nullptr;
    void *medium = nullptr;
    a.in([&] {
        small = make_shared();
        static const Type blob{0, nullptr};
        CHECK(gc::allocate_shared(2000, &medium) == Status::ok);
        const Type *type = &blob;
        std::memcpy(medium, &type, sizeof type);
        CHECK(gc::adopt_shared(medium, static_cast<Object *>(medium)) == Status::ok);
        std::memset(static_cast<char *>(medium) + sizeof type, 0x5a, 2000 - sizeof type);
        return 0;
    });
    CHECK(small != nullptr && medium != nullptr);
    CHECK(shared_cycle({&a}));
    CHECK(!allocated(small) && !allocated(static_cast<Object *>(medium)));
    CHECK(filled(small, 0, sizeof(Thing)));
    CHECK(filled(medium, sizeof(void *), 2000));
}

/* A dead run of the shared space is filled before it goes back to the range
 * (where it waits, committed, among the cached runs). */
TEST(shared_sweep_poisons_a_freed_run_in_a_debug_build)
{
    constexpr unsigned char freed_byte = 0xdb;  /* gc.cpp's */
    TestRegion a(1);
    void *run = nullptr;
    a.in([&] {
        static const Type blob{0, nullptr};
        CHECK(gc::allocate_shared(20000, &run) == Status::ok);
        const Type *type = &blob;
        std::memcpy(run, &type, sizeof type);
        CHECK(gc::adopt_shared(run, static_cast<Object *>(run)) == Status::ok);
        std::memset(static_cast<char *>(run) + sizeof type, 0x5a, 20000 - sizeof type);
        return 0;
    });
    CHECK(run != nullptr);
    CHECK(shared_cycle({&a}));
    bool filled = true;
    for (std::size_t k = 0; k < 20000; ++k)
        filled = filled && static_cast<unsigned char *>(run)[k] == freed_byte;
    CHECK(filled);
}

/* An ended region's own objects are freed when the shared cycle releases the
 * region (release_owner()); a page kept for a promoted object holds them as the
 * pattern. */
TEST(shared_released_region_poisons_its_own_objects_in_a_debug_build)
{
    constexpr unsigned char freed_byte = 0xdb;  /* gc.cpp's */
    Globals globals;
    Thing *kept = nullptr;
    Thing *own = nullptr;
    const std::uint64_t released = gc::shared_stats().released_regions;
    {
        auto a = std::make_unique<TestRegion>(1);
        a->in([&] {
            kept = make();
            own = make();  /* the region's alone: unreached when it ends */
            CHECK(kept != nullptr && own != nullptr);
            CHECK(globals.set(0, kept) == Access::ok);  /* promoted */
            return 0;
        });
    }
    CHECK(gc::detail::page_of(kept) == gc::detail::page_of(own));
    for (int i = 0; i < 4 && gc::shared_stats().released_regions == released; ++i)
        CHECK(shared_cycle({}));
    CHECK_EQ(gc::shared_stats().released_regions - released, 1);
    CHECK(intact(kept));
    bool filled = true;
    for (std::size_t k = 0; k < sizeof(Thing); ++k)
        filled = filled && reinterpret_cast<const unsigned char *>(own)[k] == freed_byte;
    CHECK(filled);
    CHECK(globals.set(0, nullptr) == Access::ok);
    CHECK(shared_cycle({}));
}
#endif

TEST(shared_cycle_waits_for_every_region_with_content)
{
    Globals globals;
    TestRegion a(1), b(2);
    Heap bare;  /* used, and never holding anything */
    {
        Heap::Scope scope(bare);
        gc::set_heap_tag(3);
    }
    Thing *held = nullptr;
    a.in([&] { return make(); });
    b.in([&] {
        held = make_shared();
        b.locals.push_back(held);
        return 0;
    });
    finish_shared_sweep();
    gc::shared_boundary_begin(true);
    CHECK(gc::shared_marking());
    /* each region owes a mark begun after the cycle's start, and has one due */
    CHECK(a.in([] { return gc::owes_shared_mark(); }));
    CHECK(b.in([] { return gc::owes_shared_mark(); }));
    {
        Heap::Scope scope(bare);
        CHECK(!gc::owes_shared_mark());  /* (it never held anything: nothing for a mark to find) */
    }
    (void)gc::collect();
    CHECK(a.collect() == Status::ok);
    CHECK(!a.in([] { return gc::owes_shared_mark(); }));
    gc::shared_collect_until(INT64_MAX);
    gc::shared_boundary_end();
    CHECK(gc::shared_marking());  /* b has not marked: the cycle cannot end */
    CHECK(intact(held));
    /* b's box, though b allocated nothing: the mark it owes is due */
    b.in([&] {
        gc::BoxReport rep;
        CHECK(gc::collect_until(INT64_MAX, &rep) == Status::ok);
        CHECK(rep.started_mark && rep.finished_mark);
        return 0;
    });
    gc::shared_collect_until(INT64_MAX);
    gc::shared_boundary_end();
    CHECK(!gc::shared_marking());
    finish_shared_sweep();
    CHECK(intact(held));
}

/* W1's deletion half: a value loaded from a shared slot and then overwritten
 * there survives the cycle (the HG5 done line; the model's mutant 18). */
TEST(shared_w1_keeps_a_value_loaded_then_overwritten)
{
    for (int mutant : {0, 18}) {
        Mutant m(mutant);
        Globals globals;
        TestRegion a(1), b(2);
        Thing *top = nullptr, *value = nullptr;
        a.in([&] {
            top = make_shared();
            value = make_shared();
            CHECK(top->f[0].set_shared(value) == Access::ok);
            CHECK(globals.set(0, top) == Access::ok);
            return 0;
        });
        finish_shared_sweep();
        gc::shared_boundary_begin(true);
        /* both regions mark before the cycle traces anything */
        (void)gc::collect();
        CHECK(a.collect() == Status::ok && b.collect() == Status::ok);
        /* b takes the value into a local, and overwrites the only shared reference to it */
        b.in([&] {
            Thing *t = globals.get(0);
            Thing *v = get(t, 0);
            CHECK(v == value);
            b.locals.push_back(v);
            CHECK(set(t, 0, nullptr) == Access::ok);
            return 0;
        });
        CHECK(finish_shared_cycle({&a, &b}));
        if (mutant == 0)
            CHECK(intact(value));
        else
            CHECK(!allocated(value));  /* freed while b's local holds it */
        b.locals.clear();
    }
}

namespace {

/* (for the hook: the other region's store and the third's load) */
struct Race {
    TestRegion *second, *third;
    Thing *holder, *second_value;
};
Race *race = nullptr;

void other_store_and_load() noexcept
{
    race->second->in([] {
        CHECK(set(race->holder, 0, race->second_value) == Access::ok);
        return 0;
    });
    race->third->in([] {
        Thing *seen = get(race->holder, 0);
        CHECK(seen == race->second_value);
        race->third->locals.push_back(seen);
        return 0;
    });
}

}  // namespace

/* W1's insertion half: two regions store into one slot, the second's write
 * landing between the first's read of the old value and its write; a third
 * loads the second's value before it is overwritten. Nobody's deletion half
 * saw that value (the HG5 done line; the model's mutant 19). */
TEST(shared_w1_keeps_a_value_two_racing_stores_lose)
{
    for (int mutant : {0, 19}) {
        Mutant m(mutant);
        Globals globals;
        TestRegion a(1), b(2), c(3);
        Thing *holder = nullptr, *first_value = nullptr, *second_value = nullptr;
        a.in([&] {
            holder = make_shared();
            first_value = make_shared();
            CHECK(globals.set(0, holder) == Access::ok);
            a.locals.push_back(first_value);
            return 0;
        });
        b.in([&] {
            second_value = make_shared();
            b.locals.push_back(second_value);
            return 0;
        });
        finish_shared_sweep();
        gc::shared_boundary_begin(true);
        /* b's value is made before the cycle and reached by nobody's mark: b
         * drops its local before it marks */
        (void)gc::collect();
        CHECK(a.collect() == Status::ok && c.collect() == Status::ok);
        Race r{&b, &c, holder, second_value};
        race = &r;
        gc::detail::store_hook = &other_store_and_load;
        a.in([&] {
            CHECK(set(holder, 0, first_value) == Access::ok);
            return 0;
        });
        b.locals.clear();
        CHECK(b.collect() == Status::ok);
        CHECK(holder->f[0].raw() == first_value);
        CHECK(finish_shared_cycle({&a, &b, &c}));
        if (mutant == 0)
            CHECK(intact(second_value));
        else
            CHECK(!allocated(second_value));  /* freed while c's local holds it */
        c.locals.clear();
        race = nullptr;
    }
}

/* W3: a reference a message carries is shaded when it is sent and when it is
 * adopted: sent and adopted inside one cycle while the sender drops it. */
TEST(shared_w3_keeps_a_reference_sent_and_adopted_in_one_cycle)
{
    TestRegion a(1), b(2);
    Thing *value = nullptr;
    a.in([&] {
        value = make_shared();
        a.locals.push_back(value);
        return 0;
    });
    finish_shared_sweep();
    gc::shared_boundary_begin(true);
    (void)gc::collect();
    /* b marks first (it holds nothing yet); a sends, then drops its local, then marks */
    CHECK(b.collect() == Status::ok);
    Object *carried = nullptr;
    a.in([&] {
        carried = value;
        gc::shade_carried(carried);
        a.locals.clear();
        return 0;
    });
    CHECK(a.collect() == Status::ok);
    b.in([&] {
        gc::shade_carried(carried);
        b.locals.push_back(carried);
        return 0;
    });
    CHECK(finish_shared_cycle({&a, &b}));
    CHECK(intact(value));
}

/* W4: an object made during the cycle is born marked (the model's mutant 20). */
TEST(shared_w4_objects_are_born_marked_during_a_cycle)
{
    for (int mutant : {0, 20}) {
        Mutant m(mutant);
        TestRegion a(1);
        Thing *born = nullptr;
        a.in([] { return make(); });
        finish_shared_sweep();
        gc::shared_boundary_begin(true);
        (void)gc::collect();
        CHECK(a.collect() == Status::ok);  /* a's mark for the cycle is over */
        a.in([&] {
            born = make_shared();
            a.locals.push_back(born);
            return 0;
        });
        CHECK(finish_shared_cycle({&a}));
        /* (the page it was made in is one the sweep passes: a's page went back
         * to the shared space when the mark ended) */
        if (mutant == 0)
            CHECK(intact(born));
        else
            CHECK(!allocated(born));
        a.locals.clear();
    }
}

TEST(shared_cycle_traces_and_sweeps_in_time_boxes)
{
    Globals globals;
    TestRegion a(1);
    gc::SharedSettings cfg = gc::shared_settings();
    const gc::SharedSettings saved = cfg;
    cfg.slice_objects = 16;
    cfg.slice_pages = 1;
    gc::set_shared_settings(cfg);
    constexpr int COUNT = 4000;
    std::vector<Thing *> chain;
    a.in([&] {
        Thing *prev = nullptr;
        for (int i = 0; i < COUNT; ++i) {
            Thing *t = make_shared();
            CHECK(t->f[0].set_shared(prev) == Access::ok);
            chain.push_back(t);
            prev = t;
            (void)make_shared();  /* garbage beside each */
        }
        CHECK(globals.set(0, prev) == Access::ok);
        return 0;
    });
    finish_shared_sweep();
    gc::shared_boundary_begin(true);
    (void)gc::collect();
    CHECK(a.collect() == Status::ok);
    /* a clock that advances one tick per read: a box of 3 ticks is 3 slices */
    std::int64_t now = 0;
    std::uint64_t traced = 0, swept = 0;
    int boxes = 0;
    bool bounded = true;
    for (;; ++boxes) {
        gc::SharedBoxReport rep;
        gc::shared_collect_until(now + 3, &rep, &ticking, &now);
        bounded = bounded && rep.slices <= 3 && rep.objects_traced <= 3 * 16 && rep.pages_swept <= 3;
        traced += rep.objects_traced;
        swept += rep.pages_swept;
        gc::shared_boundary_end();
        if (!rep.marking && !rep.sweeping && !gc::shared_marking())
            break;
        if (boxes > 100000)
            break;
    }
    CHECK(bounded);
    CHECK(traced >= COUNT);
    CHECK(boxes > 50);
    CHECK(swept >= 4);
    for (Thing *t : chain)
        CHECK(intact(t));
    CHECK(globals.set(0, nullptr) == Access::ok);
    gc::set_shared_settings(saved);
    CHECK(shared_cycle({&a}));
    CHECK(!allocated(chain[0]));
}

/* N5: a cycle is due once as much was allocated as is live; over the limit L_s
 * a region that owes the cycle its mark is over its own limit too (its forced
 * minimum runs); a hold defers the cycle up to its cap. */
TEST(shared_limit_and_the_pacer_debt)
{
    Globals globals;
    TestRegion a(1), b(2);
    CHECK(shared_cycle({&a, &b}));
    CHECK_EQ(gc::shared_stats().ended_regions, 0);
    gc::SharedSettings cfg = gc::shared_settings();
    const gc::SharedSettings saved = cfg;
    cfg.floor_bytes = 64 * 1024;
    cfg.limit = 2.0;
    cfg.hold_cap = 3.0;
    gc::set_shared_settings(cfg);
    CHECK(shared_cycle({&a, &b}));  /* what is live now is the base */
    const std::uint64_t live = gc::shared_stats().live_bytes;
    const std::uint64_t base = live > cfg.floor_bytes ? live : cfg.floor_bytes;
    a.in([] { return make(); });
    b.in([] { return make(); });
    CHECK(!gc::shared_work());
    const double p0 = gc::shared_pressure();
    CHECK(p0 < 1.0);
    /* under the trigger: no cycle */
    Thing *kept = nullptr;
    a.in([&] {
        kept = make_shared();
        CHECK(globals.set(0, kept) == Access::ok);
        return 0;
    });
    gc::shared_boundary_begin();
    CHECK(!gc::shared_marking());
    /* held: no cycle past the trigger either, until the cap */
    cfg.hold = true;
    gc::set_shared_settings(cfg);
    a.in([&] {
        for (std::uint64_t n = 0; n < base + base / 2; n += sizeof(Thing))
            (void)make_shared();
        return 0;
    });
    CHECK(!gc::shared_work());
    gc::shared_boundary_begin();
    CHECK(!gc::shared_marking());
    cfg.hold = false;
    gc::set_shared_settings(cfg);
    CHECK(gc::shared_work());
    /* over the limit: the regions that owe the cycle its mark are in debt */
    a.in([&] {
        for (std::uint64_t n = 0; n < base; n += sizeof(Thing))
            (void)make_shared();
        return 0;
    });
    CHECK(gc::shared_pressure() > 1.0);
    CHECK(!a.in([] { return gc::over_heap_limit(); }));  /* (no cycle yet: nothing is owed) */
    gc::shared_boundary_begin();
    CHECK(gc::shared_marking());
    CHECK(a.in([] { return gc::over_heap_limit(); }));
    CHECK(a.in([] { return gc::heap_pressure(); }) > 1.0);
    /* b over its limit too: a host's pacer (the engine's engine::region::Pacer) gives its box
     * the forced minimum, late if need be, and the mark starts */
    CHECK(b.in([] { return gc::over_heap_limit(); }));
    CHECK(b.collect() == Status::ok);
    CHECK(!b.in([] { return gc::over_heap_limit(); }));  /* b has answered */
    CHECK(a.in([] { return gc::over_heap_limit(); }));
    CHECK(finish_shared_cycle({&a, &b}));
    CHECK(intact(kept));
    CHECK(gc::shared_pressure() < 1.0);
    CHECK(!a.in([] { return gc::over_heap_limit(); }));
    CHECK(globals.set(0, nullptr) == Access::ok);
    gc::set_shared_settings(saved);
    CHECK(shared_cycle({&a, &b}));
}
