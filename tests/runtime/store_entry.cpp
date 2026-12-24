// SPDX-License-Identifier: MIT
// T7's store entry (SPEC.md 5.3) in the runtime's containers: built with SNAKEHEAD_GC_STORE_ENTRY
// (tests/runtime_test.py --store-entry), a value stored into a shared holder (a module
// variable's, a list's, a dict's, a member field's) is published with all it reaches, so that a
// shared cycle finds no shared object referring to an unshared one; a raw store that passes the
// entry by is what the cycle counts (snakehead::gc::SharedStats::violations). Built without it,
// stored() is the write barrier alone. Built and run by tests/runtime_test.py; exits 0 when
// every check holds.
#include "snakehead/snakehead.hpp"

#include <cstdint>
#include <cstdio>
#include <cstdlib>

using namespace snakehead;

namespace {

int failures = 0;

void expect(bool ok, const char* what)
{
    if (!ok) {
        std::fprintf(stderr, "FAIL: %s\n", what);
        ++failures;
    }
}

#if defined(SNAKEHEAD_GC_STORE_ENTRY)
namespace gc = snakehead::gc;

bool shared(const void* o)
{
    return gc::shared_at(o);
}

// A whole shared cycle (the program's one region marks when the cycle asks it); the violations
// it counted. Not one finished: the fatal error.
std::uint64_t shared_cycle()
{
    gc::set_violation_fault(nullptr);   // (counted, where a program is stopped)
    const std::uint64_t before = gc::shared_stats().violations;
    gc::shared_boundary_begin(true);
    for (int round = 0; round < 8 && gc::shared_marking(); ++round) {
        if (gc::owes_shared_mark())
            (void)gc::collect();
        gc::shared_collect_until(INT64_MAX);
        gc::shared_boundary_end();
    }
    if (gc::shared_marking()) {
        std::fprintf(stderr, "FAIL: the shared cycle did not finish\n");
        std::exit(1);
    }
    gc::SharedBoxReport rep;
    do {
        gc::shared_collect_until(INT64_MAX, &rep);
    } while (rep.sweeping);
    return gc::shared_stats().violations - before;
}

void containers()
{
    // a module variable: published at its store, with what it reaches
    Handle<list<list<Int>>> outer(stored_global(list<list<Int>>{list<Int>{1, 2}}));
    expect(shared(outer.get().object()) && shared(outer.get()[0].object()), "a module variable's value, and its element");
    // into a shared list: append, set, insert, extend
    list<Int> a{3}, b{4}, c{5}, d{6};
    outer.get().append(a);
    outer.get().set(0, b);
    outer.get().insert(0, c);
    outer.get().extend(list<list<Int>>{d});
    expect(shared(a.object()) && shared(b.object()) && shared(c.object()) && shared(d.object()),
           "append, set, insert and extend publish into a shared list");
    // an unshared list's stores publish nothing
    Handle<list<list<Int>>> mine(list<list<Int>>{});
    list<Int> e{7};
    mine.get().append(e);
    expect(!shared(mine.get().object()) && !shared(e.object()), "an unshared holder publishes nothing");
    // a dict
    Handle<dict<Int, list<Int>>> table(stored_global(dict<Int, list<Int>>{}));
    list<Int> f{8};
    table.get().set(Int(1), f);
    expect(shared(f.object()), "a dict's store publishes");
    // growth: a shared list's new block
    for (int i = 0; i < 100; ++i)
        outer.get().append(list<Int>{i});
    expect(shared(outer.get()[99].object()), "elements stored across a growth");
    expect(shared_cycle() == 0, "no shared object refers to an unshared one");

    // the negative control: a raw store into a shared list passes the entry by. (Kept by a root
    // of its own: a region's collection does not trace through a shared object, so a value only
    // a raw store holds would be freed under the shared list, which still refers to it.)
    Handle<list<Int>> raw(list<Int>{9});
    outer.get().object()->items[0] = raw.get();
    expect(!shared(raw.get().object()), "a raw store publishes nothing");
    expect(shared_cycle() > 0, "the cycle counts the shared list's reference to an unshared one");
    outer.get().set(0, raw.get());   // and the entry publishes it
    expect(shared(raw.get().object()) && shared_cycle() == 0, "stored again through the entry");
}
#endif

}  // namespace

int main()
{
    // stored() returns its value (the write barrier, without the macro)
    int x = 0;
    const Int v(42);
    expect(stored(&x, v) == v && stored_global(v) == v, "stored() is the value");
#if defined(SNAKEHEAD_GC_STORE_ENTRY)
    containers();   // (at script depth 0, as a program's end is: the region's collection runs)
#endif
    return failures == 0 ? 0 : 1;
}
