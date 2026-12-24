// SPDX-License-Identifier: MIT
// A mark stepped from inside the key functions of sort(key=), sorted(key=), min and max(key=)
// (list.hpp): in the collector's test mode a step marks one object, and each mark is compared with a
// stop-the-world mark of the same heap before its sweep, which stops the program if one was missed. The
// elements are held by the list alone and the keys by the sort alone; the number of steps a key takes
// changes from call to call, so that a mark begins and ends at every place of the sort. Built and run by
// tests/runtime_test.py; exits 0 when every check holds.
// runtime_test: not gc-mini (the precise collector's contract)
#include "snakehead/snakehead.hpp"

#include <cstdint>
#include <cstdio>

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

std::uint32_t seed = 12345;
std::uint32_t next(std::uint32_t n) { return (seed = seed * 1103515245u + 12345u) / 65536u % n; }

void steps()
{
    // (more than the objects a key makes, on average: a step marks one, and the mark has to end)
    for (std::uint32_t k = next(60); k != 0; --k)
        snakehead::shadow::step();
}

str text(std::int64_t v)
{
    // (new each time, long enough to be on the heap)
    return str("a key long enough for a block of its own, number ") + to_str(Int(v));
}

struct Node : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    std::int64_t v = 0;
    str name;
    void trace_fields(Tracer& t) const { trace(t, this->name); }
};
const GcType Node::gc_type{sizeof(Node), &trace_object<Node>, nullptr, false, 0, &Node::descriptor};
const Descriptor Node::descriptor{"Node", nullptr, &Node::gc_type, "__main__", type_id("__main__", "Node"), Kind::Class, 0,
                                  object_offset_of<Node>};

str key_of(Node* x)
{
    steps();
    return text((x->v * 37) % 101);
}

list<Node*> nodes(std::int64_t n)
{
    list<Node*> xs;
    SNK_ROOTS(ctx(), list<Node*>, Node*);
    snakehead::shadow::root<0>(snk_roots_, xs);
    for (std::int64_t i = 0; i < n; ++i) {
        Node* x = make<Node>();
        snakehead::shadow::root<1>(snk_roots_, x);
        x->v = i;
        x->name = stored(x, text(i));
        xs.append(x);
    }
    return xs;
}

// every element once, its own text still there
void whole(const list<Node*>& xs, std::int64_t n, const char* what)
{
    std::int64_t sum = 0;
    bool texts = xs.size() == Int(n);
    for (Node* x : xs) {
        sum += x->v;
        texts = texts && x->name == text(x->v);
    }
    expect(texts && sum == n * (n - 1) / 2, what);
}

void rounds()
{
    for (int round = 0; round < 400; ++round) {
        const std::int64_t n = 2 + next(40);
        SNK_ROOTS(ctx(), list<Node*>, list<Node*>, Node*, Node*);
        list<Node*> xs = snakehead::shadow::root<0>(snk_roots_, nodes(n));
        steps();
        xs.sort_by(&key_of, round % 2 == 0);
        steps();
        whole(xs, n, "sort(key=) keeps the elements");
        list<Node*> ys = snakehead::shadow::root<1>(snk_roots_, sorted_by(xs, &key_of));
        steps();
        whole(ys, n, "sorted(key=) keeps the elements");
        Node* low = snakehead::shadow::root<2>(snk_roots_, list_min_by(xs, &key_of));
        steps();
        Node* high = snakehead::shadow::root<3>(snk_roots_, list_max_by(ys, &key_of));
        steps();
        expect(low->name == text(low->v) && high->name == text(high->v), "min and max(key=) keep the best");
        expect(min_by(&key_of, low, high) == low, "min(a, b, key=)");
        steps();
        whole(xs, n, "the list after");
    }
}

// Long lists, traced in pieces: time boxes of two slices (this clock moves on by a microsecond each time it
// is read) from inside the keys, with marks asked for again and again. A Node freed counts itself; the keys
// are old strs taken out of a list, so that nothing but the sort holds them.
std::int64_t ticks = 0;
std::int64_t read_ticks(void* at) noexcept { return *static_cast<std::int64_t*>(at) += 1000; }
void box()
{
    if (!snakehead::gc::marking())
        snakehead::gc::request_mark();
    const std::uint32_t depth = snakehead::gc::unrooted_frames();
    snakehead::gc::set_unrooted_frames(0);
    expect(snakehead::gc::collect_within(2000) == snakehead::gc::Status::ok, "a time box");
    snakehead::gc::set_unrooted_frames(depth);
}

list<str>* pool = nullptr;   // (kept by the frame of pieces())
int calls = 0, every = 4;
bool failing = false;
str pooled(Node*)
{
    if (++calls % every == 0) {
        // (the frame traced first, so that the list of the keys to come is the last thing a mark that begins
        // here comes to: the sort's scratch is traced before it, and a key then taken from it is in no mark)
        SNK_ROOTS(ctx(), list<str>);
        snakehead::shadow::root<0>(snk_roots_, *pool);
        box();
    }
    if (failing && calls > 3000) {
        raise(make<ValueError>());
        return str("");
    }
    return pool->pop();
}

void pieces()
{
    const std::int64_t n = 5000;
    for (int round = 0; round < 40; ++round) {
        SNK_ROOTS(ctx(), list<Node*>, list<str>);
        list<Node*> xs = snakehead::shadow::root<0>(snk_roots_, nodes(n));
        list<str> texts;
        snakehead::shadow::root<1>(snk_roots_, texts);
        // popped from the end: the element i gets the key of n - 1 - i, in an order of its own
        for (std::int64_t i = 0; i < n; ++i)
            texts.append(text(100000 + (i * 7919) % n));
        pool = &texts;
        for (std::uint32_t k = next(30); k != 0; --k)
            box();
        calls = 0;
        every = 1 + static_cast<int>(next(40));
        failing = round % 4 == 3;
        // (a handle is traced after the frames, so that a mark comes to the list, empty meanwhile, first)
        const Handle<list<Node*>> held{xs};
        xs.sort_by(&pooled, round % 2 == 0);
        if (failing) {
            expect(take_raised() != nullptr, "the key's exception");
        }
        for (int k = 0; k < 60; ++k)
            box();
        whole(xs, n, "a long list's elements after its sort in pieces");
        bool ordered = true;
        for (std::int64_t i = 0; !failing && i < n; ++i) {
            // the key the element had, and so its place
            const std::int64_t key = ((n - 1 - xs[i]->v) * 7919) % n;
            ordered = ordered && key == (round % 2 == 0 ? n - 1 - i : i);
        }
        expect(ordered, "the order the keys give");
        // the best key so far is an old one too, held by nothing else
        failing = false;
        while (texts.size() != Int(0))
            (void)texts.pop();
        for (std::int64_t i = 0; i < n; ++i)
            texts.append(text(i == n - 2 ? 100000 : 200000 + i));
        // (popped from the end: the second element's key is the least, and then the largest)
        Node* second = xs[1];
        expect(list_min_by(xs, &pooled) == second, "min(key=) of a long list");
        for (std::int64_t i = 0; i < n; ++i)
            texts.append(text(i == n - 2 ? 300000 : 200000 + i));
        expect(list_max_by(xs, &pooled) == second, "max(key=) of a long list");
    }
}

}  // namespace

int main()
{
    snakehead::gc::set_test_mode(true);
    const std::uint64_t before = heap_stats().collections;
    auto program = [] { rounds(); };
    const Outcome out = detail::enter_as(RecoveryRole::main, program);
    expect(static_cast<bool>(out), "the main entry returned");
    const std::uint64_t marks = heap_stats().collections - before;
    std::printf("key_steps: %llu marks\n", static_cast<unsigned long long>(marks));
    expect(marks > 100, "marks finished while the keys were computed");
    snakehead::gc::set_test_mode(false);
    snakehead::gc::set_clock(&read_ticks, &ticks);
    auto long_lists = [] { pieces(); };
    expect(static_cast<bool>(detail::enter_as(RecoveryRole::main, long_lists)), "the second entry returned");
    return failures == 0 ? 0 : 1;
}
