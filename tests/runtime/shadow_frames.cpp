// SPDX-License-Identifier: MIT
// The shadow stack's frames as roots (SPEC.md 10, Snakehead 0.2; snakehead/gc/shadow.hpp): a
// collection keeps what a frame's slots hold, of each kind of slot (a reference, a tuple, a
// value of a type the compiler did not spell, an object in its function's frame), and what a
// frame object refers to only once it is made; once the frame is gone, the collector frees it.
// The frames here are made at script depth 0, where a collection may run today. Then the safe
// points (snakehead::shadow::safe_point, step()): inside the program's main entry they collect,
// keeping what the slots hold; under an unrooted frame of the runtime (Unrooted) or a host entry
// (enter()), and outside any entry, they do nothing. Built and run by tests/runtime_test.py;
// exits 0 when every check holds.
// runtime_test: not gc-mini (the precise collector's contract: the mini collector scans the C stack
// conservatively, so a frame's old slots may still keep what it held)
#include "snakehead/snakehead.hpp"

#include <cstdint>
#include <cstdio>
#include <utility>

using namespace snakehead;

namespace {

int failures = 0;
const char* current_case = "";

void expect(bool ok, const char* what)
{
    if (!ok) {
        std::fprintf(stderr, "FAIL: %s\n", what);
        ++failures;
    }
}

struct Box : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    member<ListObject<Int>> items{};
    void trace_fields(Tracer& t) const { trace(t, this->items); }
};
const GcType Box::gc_type{sizeof(Box), &trace_object<Box>, nullptr, false, 0, &Box::descriptor};
const Descriptor Box::descriptor{"Box", nullptr, &Box::gc_type, "__main__", type_id("__main__", "Box"), Kind::Class, 0,
                                 object_offset_of<Box>};

constexpr std::int64_t n = 100000;   // a list of n ints: 800 KB, which the live bytes show
constexpr std::uint64_t big = 700000;

list<Int> big_list()
{
    list<Int> l;
    for (std::int64_t i = 0; i < n; ++i)
        l.append(Int(i));
    return l;
}

std::uint64_t live_after_collection()
{
    const snakehead::gc::Status st = snakehead::gc::collect();
    if (st != snakehead::gc::Status::ok)
        std::fprintf(stderr, "  %s: collect: %s\n", current_case, snakehead::gc::status_text(st));
    expect(st == snakehead::gc::Status::ok, "a whole collection at script depth 0");
    return heap_stats().live_bytes;
}

// A case makes a frame whose slots alone keep a big list, and gives the live bytes after a
// collection while the frame is pushed; once it has returned, the list goes.
template <class Case>
void keeps(const char* what, Case one)
{
    current_case = what;
    const std::uint64_t base = live_after_collection();
    const std::uint64_t during = one();
    const std::uint64_t after = live_after_collection();
    if (during < base + big || after >= base + big)
        std::fprintf(stderr, "  %s: %llu before, %llu with the frame, %llu after\n", what, (unsigned long long)base,
                     (unsigned long long)during, (unsigned long long)after);
    expect(during >= base + big, what);
    expect(after < base + big, "freed once its frame is gone");
}

void slots()
{
    keeps("a reference in its slot", [] {
        SNK_ROOT_SLOTS(ctx(), Box*);
        Box* b = make<Box>();
        b->items = shaded(big_list()).object();
        snakehead::shadow::root<0>(snk_roots_, b);
        return live_after_collection();
    });
    keeps("a pair in its slot", [] {
        SNK_ROOT_SLOTS(ctx(), Box*, std::pair<Int, list<Int>>);
        std::pair<Int, list<Int>> p{Int(1), big_list()};
        snakehead::shadow::root<1>(snk_roots_, p);
        return live_after_collection();
    });
    keeps("a value of an unspelled type (Erased)", [] {
        SNK_ROOT_SLOTS(ctx(), snakehead::shadow::Erased);
        auto l = big_list();
        snakehead::shadow::root<0>(snk_roots_, l);
        return live_after_collection();
    });
    keeps("an object in the frame, made", [] {
        SNK_ROOT_SLOTS(ctx(), snakehead::stack<Box>);
        snakehead::stack<Box> box_obj;
        snakehead::shadow::root<0>(snk_roots_, box_obj);
        const std::uint64_t unmade = live_after_collection();   // (no type yet: traces nothing)
        Box* b = box_obj.make();
        b->items = shaded(big_list()).object();
        (void)unmade;
        return live_after_collection();
    });
    keeps("the last value assigned", [] {
        SNK_ROOT_SLOTS(ctx(), list<Int>);
        list<Int> l = big_list();
        snakehead::shadow::root<0>(snk_roots_, l);
        snakehead::shadow::root<0>(snk_roots_, l = big_list());   // the first is garbage now
        const std::uint64_t live = live_after_collection();
        return live;
    });
    // a slot emptied (its local is not used again) keeps nothing, its frame still pushed
    keeps("a slot beside emptied ones", [] {
        SNK_ROOT_SLOTS(ctx(), list<Int>, snakehead::shadow::Erased, list<Int>);
        snakehead::shadow::root<0>(snk_roots_, big_list());
        snakehead::shadow::root<1>(snk_roots_, big_list());
        snakehead::shadow::root<2>(snk_roots_, big_list());
        const std::uint64_t three = live_after_collection();
        snakehead::shadow::unroot<0>(snk_roots_);
        snakehead::shadow::unroot<1>(snk_roots_);
        const std::uint64_t one = live_after_collection();
        expect(three >= one + 2 * big, "the emptied slots' lists were freed");
        return one;
    });
    // frames nested: the outer one's slots are kept while the inner one is pushed
    keeps("an outer frame's slot", [] {
        SNK_ROOT_SLOTS(ctx(), list<Int>);
        list<Int> l = big_list();
        snakehead::shadow::root<0>(snk_roots_, l);
        return [] {
            SNK_ROOT_SLOTS(ctx(), Box*);
            return live_after_collection();
        }();
    });
}

// Safe points' steps until a mark has finished (test mode: an object a step), or `limit` of them;
// whether one finished.
bool steps_finish_a_mark(std::int64_t limit = 10000000)
{
    const std::uint64_t before = heap_stats().collections;
    for (std::int64_t i = 0; i < limit; ++i) {
        snakehead::shadow::step();
        if (heap_stats().collections != before)
            return true;
    }
    return false;
}

// Under the program's main entry: what only a slot holds outlives the marks safe points finish,
// and goes after its frame has; under an unrooted frame or a host entry nothing is collected.
void safe_points()
{
    current_case = "safe points";
    expect(!steps_finish_a_mark(1000), "no step outside the main entry (script depth 0)");
    auto program = [] {
        expect(ctx().rooted_depth == snakehead::gc::unrooted_frames(), "the main entry's depth is the rooted one");
        // (a finished mark first, so that the next one is all after the list's making)
        expect(steps_finish_a_mark(), "a safe point's steps finish a mark");
        std::uint64_t with = 0;
        {
            SNK_ROOT_SLOTS(ctx(), list<Int>);
            list<Int> l = big_list();
            snakehead::shadow::root<0>(snk_roots_, l);
            expect(steps_finish_a_mark(), "a mark finished with the frame pushed");
            expect(steps_finish_a_mark(), "and another");
            with = heap_stats().live_bytes;
            {
                const Unrooted runtime;
                expect(!steps_finish_a_mark(1000), "no step under an unrooted frame");
            }
            const Outcome out = enter([] { expect(!steps_finish_a_mark(1000), "no step under a host entry"); });
            expect(static_cast<bool>(out), "the host entry returned");
        }
        expect(steps_finish_a_mark(), "a mark finished after the frame is gone");
        expect(steps_finish_a_mark(), "and another");
        const std::uint64_t without = heap_stats().live_bytes;
        if (with < without + big)
            std::fprintf(stderr, "  safe points: %llu live with the frame, %llu without\n", (unsigned long long)with,
                         (unsigned long long)without);
        expect(with >= without + big, "the slot kept the list through the marks, which then freed it");
    };
    const Outcome out = detail::enter_as(true, program);
    expect(static_cast<bool>(out), "the main entry returned");
    expect(ctx().rooted_depth == ~std::uint32_t{0}, "no rooted depth after the main entry");
}

}  // namespace

int main()
{
    snakehead::gc::set_test_mode(true);
    slots();
    safe_points();
    if (failures != 0) {
        std::fprintf(stderr, "%d failures\n", failures);
        return 1;
    }
    return 0;
}
