/*
 * The store entry, promotion in place, the load check, inbound sets, local
 * objects and a region's end (HG6, HG11, XD-R1' under N1 (b), N2, N3,
 * A5 (a')), and the promotion model's scripted cases A to H and its mutants
 * (models/promotion) as tests of the engine's collector.
 *
 * One thread plays every region (a Heap::Scope at a time), so each case's
 * interleaving is the one written. An "off-frame" region here is one that said
 * its mutator is running (mutator_enter()) and holds a reference it loaded and
 * has not checked yet: the first half of a load check.
 *
 * A mutant is a part of the design left out (SNAKEHEAD_GC_MUTANTS; the number is the
 * model's). Each mutant's test first shows the full design sound on the same
 * script. Where the engine differs from the model, the test says so:
 *
 * - the model's region marks are snapshot-at-the-beginning; the engine's use an
 *   insertion barrier and trace the roots again at the mark's end. So case A
 *   (the owner moves a child of its own unscanned object to a root and clears
 *   the field) is sound here even without the walk's deletion barrier, and the
 *   barrier is needed for other regions' half-done loads (case B, and a
 *   region's end);
 * - mutants 2 and 13 (no load check; the copier without it) are obligations of
 *   the caller of these entries, 7 (the page filter alone) only over-promotes
 *   here, and 22 to 26 are about arenas, which the engine does not have yet.
 */
#include "check.hpp"
#include "shared_test.hpp"

#include <cstdint>
#include <memory>
#include <vector>

using namespace sharedtest;
namespace gc = snakehead::gc;

namespace {

using Region = std::unique_ptr<TestRegion>;

Region region(std::uint32_t tag) noexcept
{
    return Region(new TestRegion(tag));
}

/* Ends a region. `corrupt`: a mutant left it with freed objects still referred
 * to by promoted ones not walked, so it ends without its walk. */
void end(Region &r, bool corrupt = false) noexcept
{
    if (corrupt) {
        Mutant m(14);
        r.reset();
    } else {
        r.reset();
    }
}

/* Shared cycles until no ended region waits (true), four at most. */
bool release_ended(std::initializer_list<TestRegion *> regions) noexcept
{
    for (int k = 0; k < 4 && gc::shared_stats().ended_regions != 0; ++k)
        if (!shared_cycle(regions))
            return false;
    return gc::shared_stats().ended_regions == 0;
}

/* The collector's steps until the heap's mark and sweep are over (false: they are not after many). */
bool step_until_idle() noexcept
{
    for (int k = 0; k < 100000; ++k) {
        if (gc::collect_step() != Status::ok)
            return false;
        if (!gc::marking() && !gc::sweeping())
            return true;
    }
    return false;
}

bool has_filter(const Object *o) noexcept
{
    return (gc::detail::entry_of(o) & gc::detail::mixed_bit) != 0;
}

}  // namespace

/* -- the entries ----------------------------------------------------------------- */

TEST(promotion_at_the_store_is_in_place_and_the_walk_follows)
{
    Settle settle;
    Globals globals;
    Region a = region(1), b = region(2);
    Thing *p = nullptr, *x = nullptr, *xx = nullptr, *q = nullptr, *y = nullptr;
    const gc::SharedStats before = gc::shared_stats();
    a->in([&] {
        p = make();
        x = make();
        xx = make();
        q = make();  /* a private object in the same page */
        y = make();
        CHECK(set(p, 0, x) == Access::ok);
        CHECK(set(x, 0, xx) == Access::ok);
        CHECK(!gc::is_shared(x) && !has_filter(p));
        CHECK(globals.set(0, p) == Access::ok);
        /* promoted where it is: the same object, its page's filter set, nothing walked */
        CHECK(globals.raw(0) == p);
        CHECK(gc::is_shared(p) && gc::is_unscanned(p) && has_filter(p));
        CHECK(!gc::is_shared(x) && !gc::is_shared(xx));
        CHECK_EQ(gc::detail::entry_of(p) & gc::detail::id_mask, a->id());
        /* a store into the private object in the now mixed page is a local store */
        CHECK(set(q, 0, y) == Access::ok);
        CHECK(!gc::is_shared(y));
        a->locals = {q};
        return 0;
    });
    gc::SharedStats st = gc::shared_stats();
    CHECK_EQ(st.promoted_at_store - before.promoted_at_store, 1);
    CHECK_EQ(st.mixed_pages - before.mixed_pages, 1);
    /* the walk, in the region's collector: what p reaches is promoted, level by level */
    CHECK(a->collect() == Status::ok);
    CHECK(gc::is_shared(x) && gc::is_shared(xx));
    CHECK(!gc::is_unscanned(p) && !gc::is_unscanned(x) && !gc::is_unscanned(xx));
    CHECK(intact(p) && intact(x) && intact(xx) && intact(q) && intact(y));
    CHECK(!gc::is_shared(q) && !gc::is_shared(y));
    st = gc::shared_stats();
    CHECK_EQ(st.promoted_by_walk - before.promoted_by_walk, 2);
    /* another region uses the whole graph */
    b->in([&] {
        Access access = Access::ok;
        Thing *got = globals.get(0, &access);
        CHECK(got == p && access == Access::ok);
        CHECK(get(got, 0) == x && get(x, 0) == xx);
        /* and stores into it: its own object is promoted at that store */
        Thing *mine = make();
        CHECK(set(xx, 1, mine) == Access::ok);
        CHECK(gc::is_shared(mine) && gc::is_unscanned(mine));
        return 0;
    });
    CHECK(shared_cycle({a.get(), b.get()}));
    CHECK(intact(p) && intact(x) && intact(xx));
    CHECK_EQ(gc::shared_stats().violations - before.violations, 0);
    CHECK(globals.set(0, nullptr) == Access::ok);
}

TEST(load_check_promotes_what_the_walk_has_not_reached)
{
    Settle settle;
    Globals globals;
    Region a = region(1), b = region(2);
    Thing *p = nullptr, *x = nullptr;
    const gc::SharedStats before = gc::shared_stats();
    a->in([&] {
        p = make();
        x = make();
        CHECK(set(p, 0, x) == Access::ok);
        CHECK(globals.set(0, p) == Access::ok);
        return 0;
    });
    /* b is first: the loader promotes the object itself and posts it to its owner */
    b->in([&] {
        Thing *got = globals.get(0);
        Access access = Access::other_region;
        Thing *child = get(got, 0, &access);
        CHECK(child == x && access == Access::ok);
        CHECK(gc::is_shared(x) && gc::is_unscanned(x));
        /* a null and an object outside the heaps need no promotion */
        static Thing outside;
        CHECK(gc::load_check(nullptr) == Access::ok && gc::load_check(&outside) == Access::ok);
        return 0;
    });
    CHECK_EQ(gc::shared_stats().promoted_by_load - before.promoted_by_load, 1);
    CHECK(a->collect() == Status::ok);
    CHECK(!gc::is_unscanned(p) && !gc::is_unscanned(x));
    CHECK(intact(p) && intact(x));
    CHECK(globals.set(0, nullptr) == Access::ok);
}

/* N3: `squad.leader = node`. */
TEST(region_bound_object_in_a_shared_object_stays_its_regions)
{
    Settle settle;
    Globals globals;
    Region a = region(7), b = region(8);
    Thing *squad = nullptr, *leader = nullptr;
    a->in([&] {
        squad = make_shared();
        leader = make(&Thing::node);
        CHECK(globals.set(0, squad) == Access::ok);
        CHECK(squad->f[0].set_shared(leader) == Access::ok);
        CHECK(!gc::is_shared(leader));
        /* its own region uses it as ever */
        Access access = Access::other_region;
        CHECK(get(squad, 0, &access) == leader && access == Access::ok);
        return 0;
    });
    b->in([&] {
        Access access = Access::ok;
        CHECK(get(squad, 0, &access) == nullptr);
        CHECK(access == Access::other_region);
        CHECK_EQ(gc::last_fault().heap, a->id());
        CHECK_EQ(gc::last_fault().tag, 7);
        CHECK(gc::last_fault().object == leader);
        /* `is None` reads the word and does not raise */
        CHECK(squad->f[0].raw() != nullptr);
        return 0;
    });
    /* the reference alone keeps the node: the inbound set is a root of a's marks */
    CHECK(a->collect() == Status::ok);
    CHECK(intact(leader));
    CHECK(shared_cycle({a.get(), b.get()}));
    CHECK(a->collect() == Status::ok);
    CHECK(intact(leader));
    /* overwritten: the next cycle's refresh drops it, and a's next collection frees it */
    a->in([&] { return squad->f[0].set_shared(nullptr); });
    CHECK(a->collect() == Status::ok);
    CHECK(intact(leader));  /* (still in the inbound set until a cycle finds it unreached) */
    CHECK(shared_cycle({a.get(), b.get()}));
    CHECK(a->collect() == Status::ok);
    CHECK(!allocated(leader));
    CHECK(globals.set(0, nullptr) == Access::ok);
}

/* N2 (i) and A5 (a'). */
TEST(local_object_is_refused_at_a_shared_store)
{
    Settle settle;
    Globals globals;
    Region a = region(1), b = region(2);
    Thing *local = nullptr, *p = nullptr, *mid = nullptr, *top = nullptr;
    a->in([&] {
        local = make();
        gc::mark_local(local);
        CHECK(gc::is_local(local));
        /* the value itself: refused at the store, in every mode */
        CHECK(globals.set(0, local) == Access::local_escape);
        CHECK(globals.raw(0) == nullptr);
        CHECK(gc::last_fault().object == local && gc::last_fault().chain_length == 1);
        CHECK(!gc::is_shared(local));
        /* into objects of its region: anything goes */
        p = make();
        CHECK(set(p, 0, local) == Access::ok);
        /* below the value, release: no walk at the store; the store is accepted */
        CHECK(globals.set(0, p) == Access::ok);
        a->locals = {local};
        return 0;
    });
    CHECK(a->collect() == Status::ok);
    /* the walk met it: it stays the region's own, and another region's load is refused */
    CHECK(!gc::is_shared(local) && !gc::is_unscanned(p));
    b->in([&] {
        Access access = Access::ok;
        CHECK(get(globals.get(0), 0, &access) == nullptr);
        CHECK(access == Access::other_region);
        CHECK_EQ(gc::last_fault().heap, a->id());
        return 0;
    });
    a->in([&] {
        CHECK(get(p, 0) == local);  /* its own region reads it */
        /* test mode: the store walks the graph below the value and names the chain */
        gc::set_test_mode(true);
        top = make();
        mid = make();
        CHECK(set(top, 2, mid) == Access::ok);
        CHECK(set(mid, 1, local) == Access::ok);
        CHECK(globals.set(1, top) == Access::local_escape);
        const gc::Fault &fault = gc::last_fault();
        CHECK(fault.object == local);
        CHECK_EQ(fault.chain_length, 3);
        CHECK(fault.chain[0] == top && fault.chain[1] == mid && fault.chain[2] == local);
        CHECK(globals.raw(1) == nullptr && !gc::is_shared(top) && !gc::is_shared(mid));
        /* (and a graph with no local object in it is stored as ever) */
        CHECK(set(mid, 1, nullptr) == Access::ok);
        CHECK(globals.set(1, top) == Access::ok);
        gc::set_test_mode(false);
        return 0;
    });
    /* a freed local object's cell is not local for its next object */
    a->locals.clear();
    a->in([&] { return set(p, 0, nullptr); });
    CHECK(shared_cycle({a.get(), b.get()}));
    CHECK(a->collect() == Status::ok);
    CHECK(!allocated(local));
    a->in([&] {
        for (int i = 0; i < 4000; ++i)
            if (gc::is_local(make()))
                CHECK(false);
        return 0;
    });
    CHECK(globals.set(0, nullptr) == Access::ok && globals.set(1, nullptr) == Access::ok);
}

/* XD-R1 (a): an unshared object of another region is refused at every store. */
TEST(another_regions_unshared_object_is_refused_at_a_store)
{
    Settle settle;
    Globals globals;
    Region a = region(1), b = region(2);
    Thing *x = a->in([] { return make(); });
    a->locals = {x};
    b->in([&] {
        Thing *mine = make();
        CHECK(set(mine, 0, x) == Access::cross_region);
        CHECK(mine->f[0].raw() == nullptr);
        CHECK_EQ(gc::last_fault().heap, a->id());
        CHECK(globals.set(0, x) == Access::cross_region);
        CHECK(globals.raw(0) == nullptr);
        /* and a store into it */
        CHECK(set(x, 0, mine) == Access::cross_region);
        CHECK(x->f[0].raw() == nullptr);
        return 0;
    });
    /* once shared, both are stores as any other */
    a->in([&] { return globals.set(0, x); });
    b->in([&] {
        Thing *mine = make();
        b->locals = {mine};
        CHECK(set(mine, 0, x) == Access::ok);
        Thing *other = make();
        CHECK(set(x, 0, other) == Access::ok);
        CHECK(gc::is_shared(other));
        return 0;
    });
    CHECK(globals.set(0, nullptr) == Access::ok);
}

TEST(promoted_large_objects_and_demotion)
{
    Settle settle;
    Globals globals;
    Region a = region(1), b = region(2);
    Array *array = nullptr;
    Thing *child = nullptr, *counted = nullptr;
    const int finalized_before = finalized_things.load();
    const gc::SharedStats before = gc::shared_stats();
    a->in([&] {
        array = make_array();  /* a cell of a medium class */
        child = make();
        counted = make(&Thing::finalized);
        CHECK(array->items[5].set(array, child) == Access::ok);
        CHECK(array->items[6].set(array, counted) == Access::ok);
        CHECK(globals.set(0, array) == Access::ok);
        CHECK(gc::is_shared(array) && gc::is_unscanned(array));
        return 0;
    });
    CHECK(a->collect() == Status::ok);
    CHECK(gc::is_shared(child) && gc::is_shared(counted) && !gc::is_unscanned(array));
    /* the region holds none of them: only the slot does */
    CHECK(shared_cycle({a.get(), b.get()}));
    CHECK(a->collect() == Status::ok);
    CHECK(array->magic == MAGIC && allocated(array) && intact(child) && intact(counted));
    CHECK_EQ(finalized_things.load(), finalized_before);
    /* unreached: the cycle gives them back to their region, whose next collection
     * runs the finalizer and frees them as its own */
    CHECK(globals.set(0, nullptr) == Access::ok);
    CHECK(shared_cycle({a.get(), b.get()}));
    CHECK(allocated(array) && gc::is_shared(array));  /* (until its region's next mark) */
    CHECK(a->collect() == Status::ok);
    CHECK(!allocated(array) && !allocated(child) && !allocated(counted));
    CHECK_EQ(finalized_things.load() - finalized_before, 1);
    CHECK_EQ(gc::shared_stats().demoted_objects - before.demoted_objects, 3);
    /* a promoted object its own region still holds stays shared: the region's mark shades it */
    Thing *kept = nullptr;
    a->in([&] {
        kept = make();
        CHECK(globals.set(0, kept) == Access::ok);
        CHECK(globals.set(0, nullptr) == Access::ok);
        a->locals = {kept};
        return 0;
    });
    CHECK(shared_cycle({a.get(), b.get()}));
    CHECK(a->collect() == Status::ok);
    CHECK(intact(kept) && gc::is_shared(kept));
}

TEST(walk_runs_in_slices_of_the_regions_box)
{
    Settle settle;
    Globals globals;
    Region a = region(1);
    constexpr int ARRAYS = 40;
    std::vector<Array *> arrays;
    Thing *hub = nullptr;
    a->in([&] {
        hub = make_shared();
        CHECK(globals.set(0, hub) == Access::ok);
        gc::Settings cfg = gc::settings();
        cfg.slice_objects = 4;
        cfg.slice_marks = 128;
        gc::set_settings(cfg);
        Array *prev = nullptr;
        for (int i = 0; i < ARRAYS; ++i) {
            Array *array = make_array();
            for (int k = 1; k < Array::COUNT; ++k)
                CHECK(array->items[k].set(array, make()) == Access::ok);
            CHECK(array->items[0].set(array, prev) == Access::ok);
            arrays.push_back(array);
            prev = array;
        }
        CHECK(hub->f[0].set_shared(prev) == Access::ok);  /* one promotion; the rest is the walk's */
        return 0;
    });
    CHECK(gc::is_unscanned(arrays[ARRAYS - 1]) && !gc::is_shared(arrays[0]));
    /* boxes of two slices each, on a clock that ticks once per read */
    static std::int64_t now;
    now = 0;
    std::uint64_t walked = 0;
    int boxes = 0;
    bool bounded = true;
    a->in([&] {
        gc::set_clock([](void *) noexcept { return now++; });
        for (; boxes < 100000; ++boxes) {
            gc::BoxReport rep;
            CHECK(gc::collect_until(gc::now_ns() + 2, &rep) == Status::ok);
            bounded = bounded && rep.objects_walked <= 2 * 4;
            walked += rep.objects_walked;
            if (rep.idle)
                break;
        }
        gc::set_clock(nullptr);
        return 0;
    });
    CHECK(bounded);
    CHECK_EQ(walked, ARRAYS * Array::COUNT);  /* every array, and its 63 things */
    CHECK(boxes >= ARRAYS * Array::COUNT / 8);
    for (Array *array : arrays)
        CHECK(gc::is_shared(array) && !gc::is_unscanned(array) && array->magic == MAGIC);
    CHECK(globals.set(0, nullptr) == Access::ok);
}

/* A container moves its references without the store entry: before_move()
 * settles what an unscanned promoted one refers to first. */
TEST(before_move_settles_an_unscanned_promoted_object)
{
    Settle settle;
    Globals globals;
    Region a = region(1), b = region(2);
    Array *array = nullptr;
    a->in([&] {
        array = make_array();
        for (int k = 0; k < Array::COUNT; ++k)
            CHECK(array->items[k].set(array, make()) == Access::ok);
        CHECK(globals.set(0, array) == Access::ok);
        return 0;
    });
    /* another region is about to shift the array's elements */
    b->in([&] {
        Object *got = globals.raw(0);
        CHECK(gc::load_check(got) == Access::ok);
        gc::before_move(got);
        return 0;
    });
    for (int k = 0; k < Array::COUNT; ++k)
        CHECK(gc::is_shared(array->items[k].raw()));
    CHECK(gc::is_unscanned(array));  /* (marked scanned by its owner's walk) */
    CHECK(a->collect() == Status::ok);
    CHECK(!gc::is_unscanned(array));
    CHECK(globals.set(0, nullptr) == Access::ok);
}

/* -- the model's scripted cases ------------------------------------------------------ */

namespace {

/* a's promoted object p, not walked, with the unshared child x; globals[0] = p. */
struct Scene {
    Globals globals;
    Region a = region(1), b = region(2);
    Thing *p = nullptr, *x = nullptr;

    Scene() noexcept
    {
        a->in([&] {
            p = make();
            x = make();
            CHECK(set(p, 0, x) == Access::ok);
            CHECK(globals.set(0, p) == Access::ok);
            return 0;
        });
    }
    ~Scene() noexcept { (void)globals.set(0, nullptr); }
};

}  // namespace

/* Case A: the owner, marking, moves a child of its unscanned promoted object to
 * a root, then clears the field. Sound with the walk's deletion barrier (the
 * child is promoted at the clear) and, in this engine, without it too (the
 * mark's end traces the roots again): see the note at the top. */
TEST(case_a_owner_moves_a_child_of_its_unscanned_object_to_a_root)
{
    for (int mutant : {0, 30}) {
        Settle settle;
        Mutant m(mutant);
        Globals globals;
        Region a = region(1);
        Thing *p = nullptr, *x = nullptr;
        a->in([&] {
            p = make();
            x = make();
            CHECK(set(p, 0, x) == Access::ok);
            a->locals = {p};
            for (int i = 0; i < 20; ++i)
                a->locals.push_back(make());
            /* the mark starts and traces one object: p is grey, x not reached yet */
            gc::set_test_mode(true);
            CHECK(gc::collect_step() == Status::ok);
            CHECK(gc::marking());
            CHECK(globals.set(0, p) == Access::ok);
            a->locals[0] = x;
            CHECK(set(p, 0, nullptr) == Access::ok);
            CHECK(gc::is_shared(x) == (mutant == 0));
            CHECK(step_until_idle());
            gc::set_test_mode(false);
            return 0;
        });
        CHECK(intact(x) && intact(p));
        CHECK(globals.set(0, nullptr) == Access::ok);
    }
}

/* Case B: an off-frame region's load check spans the owner's mark; the owner
 * cleared the field. The deletion barrier promotes the child at the clear; the
 * acknowledgement gate holds the owner's sweep until the check is done. Either
 * alone is enough here; with neither the child is swept under the check. */
TEST(case_b_half_done_load_check_spans_the_owners_mark)
{
    struct Run {
        int mutant, mutant2;
        bool sound;
    };
    for (Run run : {Run{0, 0, true}, Run{30, 0, true}, Run{31, 0, true}, Run{30, 31, false}}) {
        Settle settle;
        Mutant m(run.mutant, run.mutant2);
        Scene s;
        /* b, off-frame: loads x from p, and has not checked it yet */
        Object *loaded = nullptr;
        s.b->in([&] {
            gc::mutator_enter();
            Thing *got = s.globals.get(0);
            loaded = got->f[0].raw();
            return 0;
        });
        CHECK(loaded == s.x && !gc::is_shared(s.x));
        s.a->in([&] { return set(s.p, 0, nullptr); });
        CHECK(s.a->collect() == Status::ok);
        CHECK(allocated(s.x) == run.sound);
        if (run.sound) {
            s.b->in([&] {
                CHECK(gc::load_check(loaded) == Access::ok);
                gc::mutator_safepoint();
                s.b->locals = {loaded};
                return 0;
            });
            CHECK(s.a->collect() == Status::ok);
            CHECK(s.a->collect() == Status::ok);
            CHECK(intact(s.x) && gc::is_shared(s.x));
        }
        s.b->in([] {
            gc::mutator_leave();
            return 0;
        });
        s.b->locals.clear();
    }
}

/* Case B at a region's end (the model's 41 of 300 seeds with the weaker
 * barrier): the owner ends while the check is half done. Only the deletion
 * barrier saves the child, a data object, from "its region has ended". */
TEST(case_b_half_done_load_check_spans_the_owners_end)
{
    for (int mutant : {0, 30}) {
        Settle settle;
        Mutant m(mutant);
        Scene s;
        Object *loaded = nullptr;
        s.b->in([&] {
            gc::mutator_enter();
            loaded = s.p->f[0].raw();
            return 0;
        });
        s.a->in([&] { return set(s.p, 0, nullptr); });
        end(s.a);
        s.b->in([&] {
            const Access access = gc::load_check(loaded);
            if (mutant == 0) {
                CHECK(access == Access::ok);
                CHECK(intact(s.x));
            } else {
                CHECK(access == Access::region_ended);
            }
            gc::mutator_leave();
            return 0;
        });
        CHECK(s.globals.set(0, nullptr) == Access::ok);
        CHECK(release_ended({s.b.get()}));
    }
}

/* Case C: a child promoted (by the walk) after the shared cycle's marker passed
 * its parent is shaded at its promotion (mutant 8). */
TEST(case_c_child_promoted_after_the_marker_passed_its_parent)
{
    for (int mutant : {0, 8}) {
        Settle settle;
        Mutant m(mutant);
        Scene s;
        finish_shared_sweep();
        gc::shared_boundary_begin(true);
        (void)gc::collect();
        gc::shared_collect_until(INT64_MAX);  /* the marker traces p: x is the walk's */
        CHECK(!gc::is_shared(s.x));
        CHECK(finish_shared_cycle({s.a.get(), s.b.get()}));  /* a's box walks p, then marks */
        CHECK(gc::is_shared(s.x));
        CHECK(s.a->collect() == Status::ok);
        if (mutant == 0) {
            CHECK(intact(s.x) && gc::is_shared(s.x));
        } else {
            CHECK(!allocated(s.x));  /* found unreached, given back, freed: p refers to nothing */
            s.a->in([&] { return set(s.p, 0, nullptr); });
        }
    }
}

/* Case D: a node reached through a promoted object, loaded by another region
 * (mutants 11 and 16). */
TEST(case_d_node_inside_a_promoted_object)
{
    for (int mutant : {0, 11, 16}) {
        Settle settle;
        Mutant m(mutant);
        Globals globals;
        Region a = region(1), b = region(2);
        Thing *p = nullptr, *node = nullptr;
        a->in([&] {
            p = make();
            node = make(&Thing::node);
            CHECK(set(p, 0, node) == Access::ok);
            CHECK(globals.set(0, p) == Access::ok);
            return 0;
        });
        CHECK(a->collect() == Status::ok);  /* the walk: the node into the inbound set */
        if (mutant == 16) {
            CHECK(!allocated(node));  /* no root of a's marks: freed while p refers to it */
            a->in([&] { return set(p, 0, nullptr); });
            CHECK(globals.set(0, nullptr) == Access::ok);
            continue;
        }
        b->in([&] {
            Access access = Access::ok;
            Thing *got = get(globals.get(0), 0, &access);
            if (mutant == 11) {
                CHECK(got == node && access == Access::ok);  /* another region holds a node */
            } else {
                CHECK(got == nullptr && access == Access::other_region);
            }
            return 0;
        });
        CHECK(gc::is_shared(node) == (mutant == 11));
        CHECK(a->collect() == Status::ok);
        CHECK(intact(node));
        CHECK(globals.set(0, nullptr) == Access::ok);
    }
}

/* Case E: another region stores into a promoted object; and the owner stores
 * into its own, which the page filter makes a shared store (mutant 6). */
TEST(case_e_stores_into_a_promoted_object)
{
    for (int mutant : {0, 6}) {
        Settle settle;
        Mutant m(mutant);
        Scene s;
        CHECK(s.a->collect() == Status::ok);  /* p walked */
        Thing *theirs = nullptr, *own = nullptr;
        s.b->in([&] {
            theirs = make();
            CHECK(set(s.globals.get(0), 1, theirs) == Access::ok);
            return 0;
        });
        CHECK(gc::is_shared(theirs));
        s.a->in([&] {
            own = make();
            CHECK(set(s.p, 2, own) == Access::ok);
            return 0;
        });
        CHECK(gc::is_shared(own) == (mutant == 0));
        CHECK(s.a->collect() == Status::ok && s.b->collect() == Status::ok);
        CHECK(intact(theirs));
        if (mutant == 0) {
            CHECK(intact(own));
        } else {
            CHECK(!allocated(own));  /* a scanned shared object referred to it, and nothing else */
            s.a->in([&] { return set(s.p, 2, nullptr); });
        }
    }
}

/* Case F: an off-frame load check of an ended region's node, in a page that
 * also holds a promoted object. The pages are released only when the check is
 * over (mutant 27). */
TEST(case_f_half_done_load_check_of_an_ended_regions_node)
{
    for (int mutant : {0, 27}) {
        Settle settle;
        Mutant m(mutant);
        Globals globals;
        Region a = region(1), b = region(2);
        Thing *node = nullptr, *d = nullptr;
        a->in([&] {
            node = make(&Thing::node);
            d = make();  /* in the node's page */
            CHECK(globals.set(0, node) == Access::ok);
            CHECK(globals.set(1, d) == Access::ok);
            return 0;
        });
        const std::uint16_t a_id = a->id();
        Object *loaded = nullptr;
        b->in([&] {
            gc::mutator_enter();
            loaded = globals.raw(0);
            return 0;
        });
        end(a);
        CHECK(shared_cycle({b.get()}));  /* tombstones the slot */
        CHECK_EQ(gc::detail::entry_of(globals.raw(0)), gc::detail::tomb_id);
        finish_shared_sweep();
        gc::shared_boundary_begin();     /* would release a's pages */
        const std::uint16_t entry = gc::detail::entry_of(loaded) & gc::detail::id_mask;
        if (mutant == 0) {
            CHECK_EQ(entry, a_id);       /* held: b has not acknowledged */
            CHECK_EQ(gc::shared_stats().ended_regions, 1);
            b->in([&] {
                CHECK(gc::load_check(loaded) == Access::region_ended);
                CHECK_EQ(gc::last_fault().heap, a_id);
                gc::mutator_safepoint();
                return 0;
            });
            gc::shared_boundary_begin();
            CHECK_EQ(gc::shared_stats().ended_regions, 0);
        } else {
            /* released under the check: the node's cell is the shared space's to reuse */
            CHECK_EQ(entry, gc::detail::shared_id);
            CHECK(!allocated(loaded));
        }
        if (gc::shared_marking())
            CHECK(finish_shared_cycle({b.get()}));
        /* the promoted object went with its page to the shared space */
        CHECK_EQ(gc::detail::entry_of(d), gc::detail::shared_id);
        CHECK(intact(d) && globals.get(1) == d);
        b->in([] {
            gc::mutator_leave();
            return 0;
        });
        CHECK(globals.set(0, nullptr) == Access::ok && globals.set(1, nullptr) == Access::ok);
    }
}

/* Case G: an off-frame load check of a node held by a global; the global is
 * overwritten, the cycle's refresh drops the node from its owner's inbound
 * set, and the owner marks and sweeps. The acknowledgement gate holds the
 * sweep (mutant 31: no gate). */
TEST(case_g_half_done_load_check_of_a_node_the_refresh_dropped)
{
    for (int mutant : {0, 31}) {
        Settle settle;
        Mutant m(mutant);
        Globals globals;
        Region a = region(1), b = region(2);
        Thing *node = nullptr;
        a->in([&] {
            node = make(&Thing::node);
            CHECK(globals.set(0, node) == Access::ok);
            return 0;
        });
        Object *loaded = nullptr;
        b->in([&] {
            gc::mutator_enter();
            loaded = globals.raw(0);
            return 0;
        });
        a->in([&] { return globals.set(0, nullptr); });
        CHECK(shared_cycle({a.get(), b.get()}));  /* a's mark, then the refresh: the node is dropped */
        CHECK(a->collect() == Status::ok);
        CHECK(a->collect() == Status::ok);
        if (mutant == 0) {
            /* b has not acknowledged: a's sweeps wait, and the node is still there */
            CHECK(intact(node));
            b->in([&] {
                CHECK(gc::load_check(loaded) == Access::other_region);
                gc::mutator_leave();
                return 0;
            });
            CHECK(a->collect() == Status::ok);
            CHECK(a->collect() == Status::ok);
            CHECK(!allocated(node));
        } else {
            CHECK(!allocated(node));  /* swept under the check */
            b->in([] {
                gc::mutator_leave();
                return 0;
            });
        }
    }
}

/* Case H: a private object in a mixed page; the owner, marking, moves its child
 * to a root and clears the field. The page filter alone does not make the
 * holder shared: the object's own bit is read, the store is the region's, and
 * the child is neither promoted nor lost. */
TEST(case_h_private_object_in_a_mixed_page)
{
    Settle settle;
    Scene s;
    Thing *q = nullptr, *z = nullptr;
    const gc::SharedStats before = gc::shared_stats();
    s.a->in([&] {
        q = make();
        z = make();
        CHECK(has_filter(q) && !gc::is_shared(q));
        CHECK(set(q, 0, z) == Access::ok);
        s.a->locals = {q};
        for (int i = 0; i < 20; ++i)
            s.a->locals.push_back(make());
        gc::set_test_mode(true);
        CHECK(gc::collect_step() == Status::ok);
        s.a->locals[0] = z;
        CHECK(set(q, 0, nullptr) == Access::ok);
        CHECK(step_until_idle());
        gc::set_test_mode(false);
        return 0;
    });
    CHECK(intact(z) && !gc::is_shared(z));
    CHECK_EQ(gc::shared_stats().promoted_overwritten - before.promoted_overwritten, 0);
}

/* -- the model's other mutants -------------------------------------------------------- */

/* Mutants 1, 3 and 5: no promotion at the store; a walk that marks scanned
 * without promoting; a region's sweep that frees promoted objects. */
TEST(mutants_of_promotion_and_the_sweep)
{
    for (int mutant : {0, 1, 3, 5}) {
        Settle settle;
        Mutant m(mutant);
        Scene s;
        CHECK(s.a->collect() == Status::ok);
        const bool p_lost = mutant == 1 || mutant == 5;
        const bool x_lost = mutant == 1 || mutant == 3 || mutant == 5;
        CHECK(allocated(s.p) == !p_lost);
        CHECK(allocated(s.x) == !x_lost);
        if (p_lost) {
            s.globals.slot[0] = nullptr;  /* (the slot refers to a freed cell) */
        } else if (x_lost) {
            s.a->in([&] { return set(s.p, 0, nullptr); });
        }
    }
}

/* Mutants 4, 10 and 21: the promoted objects not walked yet are roots of their
 * region's marks, at the start and again at the end, and the marker traces
 * through them. Arrays, so that the walk's slice (1024 references) leaves most
 * of them unscanned when the mark ends. */
TEST(mutants_of_the_unscanned_objects_as_roots)
{
    Settle settle;
    constexpr int ARRAYS = 100;
    struct Run {
        int mutant;
        bool during_mark;  /* promoted during the mark, from a holder not traced yet */
        bool sound;
    };
    for (Run run : {Run{0, false, true}, Run{0, true, true}, Run{4, false, false}, Run{10, false, false},
                    Run{21, false, true}, Run{21, true, false}, Run{4, true, false}}) {
        Mutant m(run.mutant);
        Globals globals;
        Region a = region(1);
        std::vector<Array *> arrays;
        std::vector<Thing *> children;
        Thing *hub = nullptr;
        Array *holder = nullptr;
        a->in([&] {
            hub = make_shared();
            CHECK(globals.set(0, hub) == Access::ok);
            holder = make_array();
            for (int i = 0; i < ARRAYS; ++i) {
                Array *array = make_array();
                for (int k = 0; k < 8; ++k) {
                    children.push_back(make());
                    CHECK(array->items[k].set(array, children.back()) == Access::ok);
                }
                arrays.push_back(array);
            }
            for (int i = 0; i < Array::COUNT; ++i)
                CHECK(holder->items[i].set(holder, arrays[static_cast<std::size_t>(i)]) == Access::ok);
            a->locals = {holder};
            for (int i = 0; i < 300; ++i)
                a->locals.push_back(make());
            /* (a step that does nothing: the next ones are paced from here, 256 objects each) */
            CHECK(gc::collect_step() == Status::ok);
            CHECK(!gc::marking());
            return 0;
        });
        finish_shared_sweep();
        gc::shared_boundary_begin(true);  /* a mark of a's is due */
        a->in([&] {
            auto promote_all = [&] {
                /* the first 64 arrays: each stored into the hub (promoted, queued),
                 * and its only reference in the region cleared */
                for (int i = 0; i < Array::COUNT; ++i) {
                    CHECK(hub->f[0].set_shared(arrays[static_cast<std::size_t>(i)]) == Access::ok);
                    CHECK(holder->items[i].set(holder, nullptr) == Access::ok);
                }
            };
            if (run.during_mark) {
                /* the mark starts and traces 256 objects: the holder, first of the roots, is still grey */
                CHECK(gc::collect_step() == Status::ok);
                CHECK(gc::marking());
                promote_all();
            } else {
                promote_all();
            }
            /* a step: 1024 references walked (16 arrays' worth of slots), and the mark ends */
            for (int k = 0; k < 8 && (gc::marking() || k == 0); ++k)
                CHECK(gc::collect_step() == Status::ok);
            CHECK(!gc::marking());
            /* the sweep, with the walk held where a mutant left freed objects behind unscanned ones */
            Mutant hold(run.mutant, run.sound ? 0 : 40);
            CHECK(step_until_idle());
            return 0;
        });
        int lost = 0;
        for (std::size_t i = 0; i < static_cast<std::size_t>(Array::COUNT) * 8; ++i)
            lost += allocated(children[i]) ? 0 : 1;
        if (run.sound)
            CHECK_EQ(lost, 0);
        else
            CHECK(lost > 0);
        CHECK(hub->f[0].set_shared(nullptr) == Access::ok);
        CHECK(globals.set(0, nullptr) == Access::ok);
        CHECK(finish_shared_cycle({a.get()}));
        end(a, !run.sound);
        CHECK(release_ended({}));
    }
}

/* Mutant 9: a region's marker shades the promoted objects it meets (W2). */
TEST(mutant_of_w2_for_promoted_objects)
{
    for (int mutant : {0, 9}) {
        Settle settle;
        Mutant m(mutant);
        Globals globals;
        Region a = region(1);
        Thing *p = nullptr, *below = nullptr;
        a->in([&] {
            p = make();
            below = make_shared();
            CHECK(globals.set(0, p) == Access::ok);
            CHECK(set(p, 0, below) == Access::ok);
            /* only a's local holds p from here on */
            CHECK(globals.set(0, nullptr) == Access::ok);
            a->locals = {p};
            return 0;
        });
        CHECK(a->collect() == Status::ok);
        CHECK(shared_cycle({a.get()}));
        CHECK(intact(p));
        if (mutant == 0) {
            CHECK(intact(below));
        } else {
            CHECK(!allocated(below));  /* freed while p, in a's local, refers to it */
            a->in([&] { return set(p, 0, nullptr); });
        }
    }
}

/* Mutant 12: a local object met by the walk or by a load check is promoted like data. */
TEST(mutant_of_local_objects_below_a_promoted_one)
{
    for (int mutant : {0, 12}) {
        Settle settle;
        Mutant m(mutant);
        Scene s;
        Thing *local = nullptr;
        s.a->in([&] {
            local = make();
            gc::mark_local(local);
            CHECK(set(s.x, 0, local) == Access::ok);
            s.a->locals = {local};
            return 0;
        });
        CHECK(s.a->collect() == Status::ok);
        CHECK(gc::is_shared(local) == (mutant == 12));
        s.b->in([&] {
            Access access = Access::ok;
            Thing *got = get(get(s.globals.get(0), 0), 0, &access);
            CHECK((got == nullptr && access == Access::other_region) == (mutant == 0));
            return 0;
        });
    }
}

/* Mutant 28: the inbound set's refresh keeps what was added during the cycle. */
TEST(mutant_of_the_inbound_refresh)
{
    for (int mutant : {0, 28}) {
        Settle settle;
        Mutant m(mutant);
        Globals globals;
        Region a = region(1);
        Thing *holder = nullptr, *node = nullptr;
        a->in([&] {
            holder = make_shared();
            CHECK(globals.set(0, holder) == Access::ok);
            return 0;
        });
        finish_shared_sweep();
        gc::shared_boundary_begin(true);
        (void)gc::collect();
        gc::shared_collect_until(INT64_MAX);  /* the marker has passed the holder */
        a->in([&] {
            node = make(&Thing::node);
            CHECK(holder->f[0].set_shared(node) == Access::ok);
            return 0;
        });
        CHECK(finish_shared_cycle({a.get()}));
        CHECK(a->collect() == Status::ok);
        if (mutant == 0) {
            CHECK(intact(node));
        } else {
            CHECK(!allocated(node));  /* dropped by the refresh while the holder refers to it */
            a->in([&] { return holder->f[0].set_shared(nullptr); });
        }
        CHECK(globals.set(0, nullptr) == Access::ok);
    }
}

/* -- a region's end --------------------------------------------------------------------- */

TEST(region_end_releases_at_once_when_nothing_is_shared)
{
    Settle settle;
    Region a = region(1);
    Thing *x = a->in([] { return make(); });
    a->locals = {x};
    const std::uint64_t ended = gc::shared_stats().ended_regions;
    end(a);
    CHECK_EQ(gc::detail::entry_of(x), 0);
    CHECK_EQ(gc::shared_stats().ended_regions, ended);
}

/* The HG6 done line: `squad.leader = node` works in one region, raises in
 * another, and gives "region X has ended" after the end; and what was promoted
 * lives on in the shared space (mutants 14, 15, 17 and 29). */
TEST(region_end_hands_over_tombstones_and_releases)
{
    for (int mutant : {0, 14, 15, 17, 29}) {
        Settle settle;
        Mutant m(mutant);
        Globals globals;
        Region a = region(41), b = region(42);
        Thing *squad = nullptr, *leader = nullptr, *p = nullptr, *x = nullptr, *counted = nullptr;
        const int finalized_before = finalized_things.load();
        const gc::SharedStats before = gc::shared_stats();
        a->in([&] {
            squad = make_shared();
            leader = make(&Thing::node);
            CHECK(globals.set(0, squad) == Access::ok);
            CHECK(squad->f[0].set_shared(leader) == Access::ok);
            /* a promoted object, not walked when the region ends, with a child */
            p = make();
            x = make();
            /* (mutant 15 frees it with the region: no finalizer left behind then) */
            counted = make(mutant == 15 ? &Thing::data : &Thing::finalized);
            CHECK(set(p, 0, x) == Access::ok);
            CHECK(set(x, 0, counted) == Access::ok);
            CHECK(globals.set(1, p) == Access::ok);
            for (int i = 0; i < 3000; ++i)  /* pages of its own garbage */
                (void)make();
            return 0;
        });
        const std::uint16_t a_id = a->id();
        end(a);
        if (mutant == 15) {
            /* the promoted objects' pages went with the region */
            CHECK_EQ(gc::detail::entry_of(p), 0);
            globals.slot[1] = nullptr;
            b->in([&] {
                CHECK(squad->f[0].set_shared(nullptr) == Access::ok);
                return 0;
            });
            CHECK(globals.set(0, nullptr) == Access::ok);
            continue;
        }
        /* the region's finalizers ran for its own objects, not for what lives on */
        if (mutant != 14)
            CHECK_EQ(finalized_things.load(), finalized_before);
        b->in([&] {
            Access access = Access::ok;
            Thing *got = get(squad, 0, &access);
            if (mutant == 17) {
                /* its pages were handed over at once: the dead node passes the check */
                CHECK(access == Access::ok && got == leader);
            } else {
                CHECK(got == nullptr && access == Access::region_ended);
                CHECK_EQ(gc::last_fault().heap, a_id);
                CHECK_EQ(gc::last_fault().tag, 41);
            }
            /* the promoted graph is whole: the end finished the walk */
            Thing *got_p = globals.get(1, &access);
            CHECK(got_p == p && access == Access::ok);
            Thing *got_x = get(got_p, 0, &access);
            if (mutant == 14) {
                CHECK(got_x == nullptr && access == Access::region_ended);  /* a data object lost */
            } else {
                CHECK(got_x == x && access == Access::ok);
                CHECK(get(got_x, 0) == counted && intact(counted));
            }
            return 0;
        });
        if (mutant == 14) {
            b->in([&] { return set(p, 0, nullptr); });
        }
        if (mutant == 17) {
            b->in([&] { return squad->f[0].set_shared(nullptr); });
        }
        /* a cycle begun after the end overwrites the reference into the region */
        CHECK(shared_cycle({b.get()}));
        if (mutant == 0 || mutant == 14) {
            CHECK_EQ(gc::detail::entry_of(squad->f[0].raw()), gc::detail::tomb_id);
            CHECK(gc::shared_stats().tombstones - before.tombstones >= 1);
        }
        finish_shared_sweep();
        gc::shared_boundary_begin();
        if (gc::shared_marking())
            CHECK(finish_shared_cycle({b.get()}));
        CHECK_EQ(gc::shared_stats().ended_regions, 0);
        CHECK_EQ(gc::shared_stats().released_regions - before.released_regions, 1);
        b->in([&] {
            Access access = Access::ok;
            Thing *got = get(squad, 0, &access);
            if (mutant == 29) {
                CHECK(access == Access::ok && got == leader);  /* a reference into a released page */
                CHECK(squad->f[0].set_shared(nullptr) == Access::ok);
            } else if (mutant != 17) {
                /* the tombstone still names the region */
                CHECK(got == nullptr && access == Access::region_ended);
                CHECK_EQ(gc::last_fault().heap, a_id);
            }
            return 0;
        });
        /* handed over: in the shared space now, and the region's own cells free */
        CHECK_EQ(gc::detail::entry_of(p), gc::detail::shared_id);
        CHECK(intact(p) && !allocated(leader));
        CHECK(gc::shared_stats().handed_pages - before.handed_pages >= 1);
        if (mutant != 14)
            CHECK(intact(x) && intact(counted));
        CHECK(shared_cycle({b.get()}));
        CHECK(intact(p));
        /* and collected there like any shared object, its finalizer run by the cycle */
        CHECK(globals.set(1, nullptr) == Access::ok);
        CHECK(shared_cycle({b.get()}));
        CHECK(!allocated(p));
        if (mutant != 14) {
            CHECK(!allocated(x) && !allocated(counted));
            CHECK_EQ(finalized_things.load() - finalized_before, 1);
        }
        CHECK(globals.set(0, nullptr) == Access::ok);
    }
}

/* -- a store taken as a local one against another region's promotion of its holder ------- */

namespace {

/* What the other region does between the store's read of its holder's kind and
 * its write (detail::local_store_hook): its load check promotes the holder x,
 * and it loads what x.f[0] refers to. */
struct Promotion {
    TestRegion *b;
    Thing *p, *x;
    bool enter;        /* b's unit begins here (after the owner's mark started) */
    bool keep;         /* b checks what it loaded and keeps it in a local */
    Object *loaded;    /* else: loaded and not checked yet */
};
Promotion *promotion = nullptr;

void promote_under_the_store() noexcept
{
    promotion->b->in([] {
        if (promotion->enter)
            gc::mutator_enter();
        Access access = Access::other_region;
        Thing *got = get(promotion->p, 0, &access);
        CHECK(access == Access::ok && got == promotion->x && gc::is_shared(promotion->x));
        if (promotion->keep) {
            Thing *below = get(promotion->x, 0, &access);
            CHECK(access == Access::ok && below != nullptr);
            promotion->b->locals.push_back(below);
            promotion->loaded = below;
        } else {
            promotion->loaded = promotion->x->f[0].raw();  /* the first half of the next load check */
        }
        return 0;
    });
}

}  // namespace

/* The owner's store into x reads x's kind (not shared); another region's load
 * check promotes x and loads x's child c; the store's write, taken as a local
 * one, overwrites c. The owner is marking inside its unit, and the other
 * region's unit began after that mark started.
 *
 * - The store looks at its holder again after its write, finds it promoted and
 *   applies a shared store's barriers after the fact: c is promoted.
 * - Without that (mutant 32), the acknowledgement gate still holds the owner's
 *   sweep until the other region's check is over, because its epoch is taken at
 *   the mark's end. (Taken at the mark's start, the gate let the sweep free c
 *   under the half-done check: the review's first probe.) */
TEST(store_taken_as_local_races_a_promotion_and_the_owner_sweeps)
{
    for (int mutant : {0, 32}) {
        Settle settle;
        /* (the tests' switch 40: a's walk has not reached p yet, as with a long queue walked in slices) */
        Mutant m(40, mutant);
        Globals globals;
        Region a = region(1), b = region(2);
        Thing *p = nullptr, *x = nullptr, *c = nullptr;
        a->in([&] {
            p = make();
            x = make();
            c = make();
            CHECK(set(x, 0, c) == Access::ok);
            CHECK(set(p, 0, x) == Access::ok);
            CHECK(globals.set(0, p) == Access::ok);
            for (int i = 0; i < 20; ++i)
                a->locals.push_back(make());
            /* a's unit: it collects inside it; its mark starts */
            gc::mutator_enter();
            gc::set_test_mode(true);
            CHECK(gc::collect_step() == Status::ok);
            CHECK(gc::marking());
            return 0;
        });
        CHECK(gc::is_unscanned(p) && !gc::is_shared(x));
        const gc::SharedStats before = gc::shared_stats();
        Promotion race{b.get(), p, x, true, false, nullptr};
        promotion = &race;
        gc::detail::local_store_hook = &promote_under_the_store;
        a->in([&] {
            CHECK(set(x, 0, nullptr) == Access::ok);
            /* the mark ends; the sweep frees what it may */
            for (int k = 0; k < 400; ++k)
                CHECK(gc::collect_step() == Status::ok);
            return 0;
        });
        CHECK(race.loaded == c);
        CHECK(intact(c));  /* under b's half-done load check */
        CHECK(gc::is_shared(c) == (mutant == 0));
        CHECK_EQ(gc::shared_stats().raced_stores - before.raced_stores, mutant == 0 ? 1 : 0);
        b->in([&] {
            CHECK(gc::load_check(race.loaded) == Access::ok);
            gc::mutator_leave();
            return 0;
        });
        CHECK(gc::is_shared(c));
        a->in([&] {
            CHECK(step_until_idle());
            gc::set_test_mode(false);
            gc::mutator_leave();
            a->locals.clear();
            return 0;
        });
        CHECK(intact(c));
        promotion = nullptr;
        CHECK(globals.set(0, nullptr) == Access::ok);
    }
}

/* The same race against the shared cycle (the review's second probe): x
 * referred to the shared object s; the other region, which has answered the
 * cycle with its mark, loads s from x and keeps it; the owner's store, taken
 * as a local one, overwrites it with no W1. With collection at the boundary
 * alone. The store's second look shades s (mutant 32: s is swept while the
 * other region holds it). */
TEST(store_taken_as_local_races_a_promotion_during_a_shared_cycle)
{
    for (int mutant : {0, 32}) {
        Settle settle;
        Mutant m(40, mutant);
        Globals globals;
        Region a = region(1), b = region(2);
        Thing *p = nullptr, *x = nullptr, *s = nullptr;
        a->in([&] {
            s = make_shared();
            x = make();
            CHECK(set(x, 0, s) == Access::ok);
            p = make();
            CHECK(set(p, 0, x) == Access::ok);
            CHECK(globals.set(0, p) == Access::ok);
            return 0;
        });
        b->in([&] {
            b->locals.push_back(make());
            return 0;
        });
        finish_shared_sweep();
        gc::shared_boundary_begin(true);
        CHECK(gc::shared_marking());
        CHECK(b->collect() == Status::ok);  /* b answers the cycle first */
        Promotion race{b.get(), p, x, false, true, nullptr};
        promotion = &race;
        gc::detail::local_store_hook = &promote_under_the_store;
        a->in([&] {
            CHECK(set(x, 0, nullptr) == Access::ok);
            return 0;
        });
        CHECK(race.loaded == s);
        CHECK(finish_shared_cycle({a.get(), b.get()}));
        if (mutant == 0)
            CHECK(intact(s));
        else
            CHECK(!allocated(s));  /* swept while b's local holds it */
        b->locals.clear();
        promotion = nullptr;
        CHECK(globals.set(0, nullptr) == Access::ok);
    }
}

/* A shared container erases an element by moving the others down, after
 * before_move(), during a shared cycle: the erased element, which another
 * region loaded and keeps, is shaded by before_move() (the moves themselves
 * run no W1). */
TEST(before_move_shades_what_a_shared_container_refers_to)
{
    Settle settle;
    Globals globals;
    Region a = region(1), b = region(2);
    Thing *list = nullptr, *e = nullptr, *k = nullptr;
    a->in([&] {
        list = make_shared();
        e = make_shared();
        k = make_shared();
        CHECK(list->f[0].set_shared(e) == Access::ok);
        CHECK(list->f[1].set_shared(k) == Access::ok);
        CHECK(globals.set(0, list) == Access::ok);
        return 0;
    });
    b->in([&] {
        b->locals.push_back(make());
        return 0;
    });
    finish_shared_sweep();
    gc::shared_boundary_begin(true);
    CHECK(gc::shared_marking());
    CHECK(b->collect() == Status::ok);  /* b answers the cycle first */
    b->in([&] {
        Access access = Access::other_region;
        Thing *got = get(list, 0, &access);
        CHECK(access == Access::ok && got == e);
        b->locals.push_back(got);
        return 0;
    });
    a->in([&] {
        /* del list[0]: before_move(), then the elements moved down without the entry */
        gc::before_move(list);
        Object **slots = reinterpret_cast<Object **>(&list->f[0]);
        gc::detail::write_slot(&slots[0], slots[1], std::memory_order_release);
        gc::detail::write_slot(&slots[1], nullptr, std::memory_order_release);
        return 0;
    });
    CHECK(finish_shared_cycle({a.get(), b.get()}));
    CHECK(intact(e) && intact(k));
    b->locals.clear();
    CHECK(globals.set(0, nullptr) == Access::ok);
}
