// SPDX-License-Identifier: MIT
// runtime_test: threads
// While the shared heap is being marked, a change of a shared object marks what it takes out (snakehead/gc/shared.hpp): a
// thread whose own mark is done may have loaded it from there and hold it where no mark looks again. Each way
// a value goes out, None stored over it above all, step by step on one thread; the end of the mark is
// checked against a full stop's.
#include <cstdio>
#include <cstdlib>

#include "snakehead/snakehead.hpp"
#include "snakehead/check.hpp"

using namespace snakehead;

namespace {

#define CHECK(x)                                                              \
    do {                                                                      \
        if (!(x)) {                                                           \
            std::fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #x);         \
            std::exit(1);                                                     \
        }                                                                     \
    } while (0)

struct Leaf : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    void trace_fields(Tracer&) const {}
};
const GcType Leaf::gc_type = heap_type<Leaf>();
const Descriptor Leaf::descriptor = detail::runtime_descriptor<Leaf>("Leaf");

struct Two {   // (a value of two words, stored under the object's lock)
    Leaf* a = nullptr;
    std::int64_t b = 0;
};
void trace(Tracer& t, const Two& v) { snakehead::trace(t, v.a); }

struct Holder : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    member<Leaf> ref;
    Leaf* word = nullptr;
    Any any;
    Two two;
    list<Leaf*> items = list<Leaf*>::of_object(nullptr);
    dict<Int, Leaf*> named = dict<Int, Leaf*>::of_object(nullptr);
    void trace_fields(Tracer& t) const
    {
        snakehead::trace(t, ref);
        snakehead::trace(t, word);
        snakehead::trace(t, any);
        trace(t, two);
        snakehead::trace(t, items);
        snakehead::trace(t, named);
    }
};
const GcType Holder::gc_type = heap_type<Holder>();
const Descriptor Holder::descriptor = detail::runtime_descriptor<Holder>("Holder");

int failed = 0;

// put(h, leaf) stores a leaf into the holder, take(h) stores None over it, or takes it out.
template <class Put, class Take>
void one(const char* name, Put put, Take take)
{
    Handle<Holder*> holder(make<Holder>());
    Holder* const h = holder.get();
    store(h, h->items, stored(h, list<Leaf*>{}));
    store(h, h->named, stored(h, dict<Int, Leaf*>{}));
    Handle<Leaf*> held;   // (as a frame: what is put there is marked by the thread's own mark alone)
    Leaf* const leaf = make<Leaf>();
    held = leaf;
    put(h, leaf);
    holder.share();
    CHECK(gc::is_shared(h) && gc::is_shared(leaf));
    held = nullptr;
    CHECK(gc::collect() == gc::Status::ok);
    while (!gc::shared_sweep(~std::uint32_t{0})) {
    }

    gc::Region region{&gc::current_heap(), nullptr, nullptr, nullptr, nullptr};
    gc::shared_mark_begin(&region);
    CHECK(gc::shared_mark_under_way());
    CHECK(gc::collect() == gc::Status::ok);   // (the thread's own mark, done before it loads the leaf)
    CHECK(!gc::region_owes_mark(gc::current_heap()));
    held = leaf;
    take(h);
    bool ended = false;
    std::uint32_t in_stop = 0;
    const gc::Status st = gc::shared_mark_end(&region, ~std::uint64_t{0}, true, &ended, &in_stop);
    if (st != gc::Status::ok) {
        std::fprintf(stderr, "FAIL %s: what went out is not marked\n", name);
        failed += 1;
        gc::shared_boundary_end();   // (the marks are whole now)
    }
    while (!gc::shared_sweep(~std::uint32_t{0})) {
    }
}

void body()
{
    gc::set_unrooted_frames(0);   // (all that this holds is in handles)
    one("nothing", [](Holder* h, Leaf* v) { store(h, h->ref, v); }, [](Holder*) {});
    one("a member, with its holder", [](Holder* h, Leaf* v) { store(h, h->ref, v); }, [](Holder* h) { store(h, h->ref, nullptr); });
    one("a member", [](Holder* h, Leaf* v) { store(h, h->ref, v); }, [](Holder* h) { store(h->ref, nullptr); });
    one("a word, with its holder", [](Holder* h, Leaf* v) { store(h, h->word, stored(h, v)); }, [](Holder* h) { store(h, h->word, nullptr); });
    one("a word", [](Holder* h, Leaf* v) { store(h, h->word, stored(h, v)); }, [](Holder* h) { store(h->word, nullptr); });
    one("an Any", [](Holder* h, Leaf* v) { store(h, h->any, stored(h, Any::of_object(&Leaf::descriptor, v))); }, [](Holder* h) { store(h, h->any, Any()); });
    one("two words", [](Holder* h, Leaf* v) { store(h, h->two, stored(h, Two{v, 1})); }, [](Holder* h) { store(h, h->two, Two{}); });
    one("a list's element", [](Holder* h, Leaf* v) { h->items.append(v); }, [](Holder* h) { h->items.set(0, nullptr); });
    one("a list's pop()", [](Holder* h, Leaf* v) { h->items.append(v); }, [](Holder* h) { (void)h->items.pop(); });
    one("a list's clear()", [](Holder* h, Leaf* v) { h->items.append(v); }, [](Holder* h) { h->items.clear(); });
    one("a dict's value", [](Holder* h, Leaf* v) { h->named.set(1, v); }, [](Holder* h) { h->named.set(1, nullptr); });
    one("a dict's pop()", [](Holder* h, Leaf* v) { h->named.set(1, v); }, [](Holder* h) { (void)h->named.pop(1); });
    one("a dict's clear()", [](Holder* h, Leaf* v) { h->named.set(1, v); }, [](Holder* h) { h->named.clear(); });
}

}  // namespace

int main(int argc, char** argv)
{
    const int status = run_main(&body, argc, argv);
    std::printf("threads_marked_none: %d failed\n", failed);
    return failed != 0 ? 1 : status;
}
