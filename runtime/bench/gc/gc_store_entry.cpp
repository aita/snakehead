// SPDX-License-Identifier: MIT
/*
 * The store entry and the load check: what
 * they cost over a plain store and a plain load, in the loop shapes of the
 * heap study's revision 4, section 5 (`xs4`), on 64-byte objects with four
 * references:
 *
 * - S: stores only, into independent holders;
 * - R: a field of the holder read and used, then the store (independent);
 * - D: each holder reached through a reference of the one before, then the
 *   store (what code walking a structure does);
 * - L: a reference loaded from a holder, then its target read ("reference
 *   then target"), with and without the load check.
 *
 * Cold: 4,000,000 objects (256 MB) visited in a random order; hot: 10,000.
 * Rows of the stores:
 *
 * - plain: the pointer written, nothing else;
 * - barrier: Ref<T>'s store (today's: the heap's `marking` flag read);
 * - entry: store() with no promoted object anywhere (the holder's page entry
 *   and the value's, both from the side table);
 * - entry, mixed pages: the same after one object of every page was promoted,
 *   so every store reads the holder's bits (the page filter is set);
 * - entry, shared holders: the holders made in the shared heap.
 *
 * And the walk: a 4-ary tree promoted by one store, its region's collector
 * then walking it (allocation order).
 *
 * The time of each cell is per operation, the median of `rounds` rounds. Not
 * part of the test runners; build it optimized with the collector alone, from
 * snakehead/runtime:
 *
 *     clang++ -std=c++20 -O2 -fno-exceptions -fno-rtti -Iinclude bench/gc/gc_store_entry.cpp src/gc/gc.cpp -o gc_store_entry -pthread
 *     cl /std:c++20 /O2 /GR- /EHs-c- /Iinclude bench\gc\gc_store_entry.cpp src\gc\gc.cpp
 */
#include "snakehead/gc/gc.hpp"
#include "snakehead/gc/ref.hpp"
#include "snakehead/gc/shared.hpp"

#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <new>
#include <vector>

using snakehead::gc::Access;
using snakehead::gc::Object;
using snakehead::gc::Status;
using snakehead::gc::Tracer;
using snakehead::gc::Type;

namespace {

struct Node : Object {
    static const Type info;
    Object *refs[4] = {};
    std::uint64_t value = 0;
    std::uint64_t pad[2] = {};
};
static_assert(sizeof(Node) == 64);

void trace_node(Object *o, Tracer &t) noexcept
{
    for (Object *&r : static_cast<Node *>(o)->refs)
        t.slot(&r);
}

const Type Node::info{sizeof(Node), &trace_node};

[[noreturn]] void die(const char *what) noexcept
{
    std::fprintf(stderr, "gc_store_entry: %s\n", what);
    std::exit(1);
}

Node *make_node(bool shared) noexcept
{
    void *p = nullptr;
    const Status st = shared ? snakehead::gc::allocate_shared(sizeof(Node), &p) : snakehead::gc::allocate(sizeof(Node), &p);
    if (st != Status::ok)
        die("out of memory");
    const Type *type = &Node::info;
    std::memcpy(p, &type, sizeof type);
    if ((shared ? snakehead::gc::adopt_shared(p, static_cast<Object *>(p)) : snakehead::gc::adopt(p, static_cast<Object *>(p))) !=
        Status::ok)
        die("adopt failed");
    snakehead::gc::set_constructing(type);
    Node *n = ::new (p) Node();
    snakehead::gc::set_constructing(nullptr);
    return n;
}

std::uint64_t rng_state = 0x2545f4914f6cdd1dULL;
std::uint64_t rng() noexcept
{
    rng_state ^= rng_state << 13;
    rng_state ^= rng_state >> 7;
    rng_state ^= rng_state << 17;
    return rng_state;
}

double now_ns() noexcept
{
    return static_cast<double>(std::chrono::duration_cast<std::chrono::nanoseconds>(
                                   std::chrono::steady_clock::now().time_since_epoch())
                                   .count());
}

std::uint64_t sink = 0;

enum class Store { plain, barrier, entry };

/* One round of `ops` stores in the loop shape `shape` ('S', 'R', 'D'). */
template <Store kind>
double round_of_stores(char shape, const std::vector<Node *> &holders, const std::vector<Node *> &values,
                       std::size_t ops) noexcept
{
    const std::size_t n = holders.size();
    std::uint64_t acc = 0;
    Node *chased = holders[0];
    const double t0 = now_ns();
    for (std::size_t i = 0; i < ops; ++i) {
        Node *holder;
        if (shape == 'D') {
            holder = chased;
            chased = static_cast<Node *>(holder->refs[3]);  /* the next holder, at a random address */
        } else {
            holder = holders[i % n];
        }
        if (shape == 'R')
            acc += holder->value;
        Node *value = values[(i + (acc & 1)) % n];
        if constexpr (kind == Store::plain) {
            holder->refs[0] = value;
        } else if constexpr (kind == Store::barrier) {
            holder->refs[0] = value;
            snakehead::gc::shade(value);
        } else {
            if (snakehead::gc::store(holder, &holder->refs[0], value) != Access::ok)
                acc += 1;
        }
    }
    const double t1 = now_ns();
    sink += acc;
    return (t1 - t0) / static_cast<double>(ops);
}

/* One round of `ops` loads of a reference and its target. */
double round_of_loads(bool check, const std::vector<Node *> &holders, std::size_t ops) noexcept
{
    const std::size_t n = holders.size();
    std::uint64_t acc = 0;
    const double t0 = now_ns();
    for (std::size_t i = 0; i < ops; ++i) {
        Node *holder = holders[i % n];
        Object *target = holder->refs[1];
        if (check && snakehead::gc::load_check(target) != Access::ok)
            continue;
        acc += static_cast<Node *>(target)->value;
    }
    const double t1 = now_ns();
    sink += acc;
    return (t1 - t0) / static_cast<double>(ops);
}

template <class F>
double median_of(int rounds, F &&f) noexcept
{
    std::vector<double> all;
    for (int r = 0; r < rounds; ++r)
        all.push_back(f());
    std::sort(all.begin(), all.end());
    return all[all.size() / 2];
}

struct Population {
    std::vector<Node *> order;    /* in a random order */
    std::vector<Node *> values;   /* in another */
};

/* count nodes kept alive by a root tracer, linked into one random cycle through refs[3], each with a random refs[1]. */
struct Keep {
    std::vector<Node *> all;
};

void trace_keep(Tracer &t, void *data) noexcept
{
    for (Node *n : static_cast<Keep *>(data)->all)
        t.mark(n);
}

Population populate(Keep &keep, std::size_t count, bool shared) noexcept
{
    keep.all.reserve(count);
    for (std::size_t i = 0; i < count; ++i) {
        Node *n = make_node(shared);
        n->value = i;
        keep.all.push_back(n);
    }
    Population p;
    p.order = keep.all;
    for (std::size_t i = count - 1; i > 0; --i)
        std::swap(p.order[i], p.order[rng() % (i + 1)]);
    p.values = keep.all;
    for (std::size_t i = count - 1; i > 0; --i)
        std::swap(p.values[i], p.values[rng() % (i + 1)]);
    for (std::size_t i = 0; i < count; ++i) {
        p.order[i]->refs[3] = p.order[(i + 1) % count];  /* written before anything is shared: no entry needed */
        p.order[i]->refs[1] = p.values[i];
    }
    return p;
}

void report(const char *row, double plain, double value) noexcept
{
    std::printf("    %-34s %7.2f  (%+.2f)\n", row, value, value - plain);
}

void measure(const char *name, std::size_t count, std::size_t ops, int rounds) noexcept
{
    std::printf("%s: %zu objects, %zu operations a round, median of %d rounds (ns per operation; + over plain)\n", name,
                count, ops, rounds);
    double plain[3] = {}, barrier[3] = {}, entry[3] = {}, mixed[3] = {}, shared_holders[3] = {};
    double load_plain = 0, load_check = 0, load_check_mixed = 0;
    const char shapes[3] = {'S', 'R', 'D'};
    {
        snakehead::gc::Heap heap;
        snakehead::gc::Heap::Scope scope(heap);
        Keep keep;
        if (snakehead::gc::add_root_tracer(&trace_keep, &keep) != Status::ok)
            die("no root tracer");
        const Population p = populate(keep, count, false);
        for (int s = 0; s < 3; ++s) {
            plain[s] = median_of(rounds, [&] { return round_of_stores<Store::plain>(shapes[s], p.order, p.values, ops); });
            barrier[s] = median_of(rounds, [&] { return round_of_stores<Store::barrier>(shapes[s], p.order, p.values, ops); });
            entry[s] = median_of(rounds, [&] { return round_of_stores<Store::entry>(shapes[s], p.order, p.values, ops); });
        }
        load_plain = median_of(rounds, [&] { return round_of_loads(false, p.order, ops); });
        load_check = median_of(rounds, [&] { return round_of_loads(true, p.order, ops); });
        /* one object of every page promoted (the first of each 64 KiB): the filter set everywhere */
        static Object *slot;
        const snakehead::gc::detail::PageHeader *last = nullptr;
        for (Node *n : keep.all) {
            if (snakehead::gc::detail::page_of(n) == last)
                continue;
            last = snakehead::gc::detail::page_of(n);
            if (snakehead::gc::store_shared(&slot, n) != Access::ok)
                die("promotion refused");
        }
        slot = nullptr;
        for (int s = 0; s < 3; ++s)
            mixed[s] = median_of(rounds, [&] { return round_of_stores<Store::entry>(shapes[s], p.order, p.values, ops); });
        load_check_mixed = median_of(rounds, [&] { return round_of_loads(true, p.order, ops); });
        snakehead::gc::remove_root_tracer(&trace_keep, &keep);
    }
    {
        /* holders and values in the shared heap */
        snakehead::gc::Heap heap;
        snakehead::gc::Heap::Scope scope(heap);
        Keep keep;
        const Population p = populate(keep, count, true);
        for (int s = 0; s < 3; ++s)
            shared_holders[s] =
                median_of(rounds, [&] { return round_of_stores<Store::entry>(shapes[s], p.order, p.values, ops); });
        /* (left for the shared cycle: nothing roots them) */
    }
    for (int s = 0; s < 3; ++s) {
        std::printf("  %c: plain %.2f\n", shapes[s], plain[s]);
        report("barrier (Ref<T>)", plain[s], barrier[s]);
        report("entry", plain[s], entry[s]);
        report("entry, mixed pages", plain[s], mixed[s]);
        report("entry, shared holders", plain[s], shared_holders[s]);
    }
    std::printf("  L: plain %.2f\n", load_plain);
    report("load check", load_plain, load_check);
    report("load check, mixed pages", load_plain, load_check_mixed);
}

/* A 4-ary tree of `count` nodes promoted by one store; the collector's walk timed. */
void measure_walk(std::size_t count) noexcept
{
    snakehead::gc::Heap heap;
    snakehead::gc::Heap::Scope scope(heap);
    std::vector<Node *> nodes;
    nodes.reserve(count);
    for (std::size_t i = 0; i < count; ++i)
        nodes.push_back(make_node(false));
    for (std::size_t i = 1; i < count; ++i)
        nodes[(i - 1) / 4]->refs[(i - 1) % 4] = nodes[i];
    static Object *slot;
    const snakehead::gc::SharedStats before = snakehead::gc::shared_stats();
    const double t0 = now_ns();
    if (snakehead::gc::store_shared(&slot, nodes[0]) != Access::ok)
        die("promotion refused");
    const double t1 = now_ns();
    /* the walk alone: boxes until nothing is left to walk (no mark is due) */
    snakehead::gc::BoxReport rep;
    std::uint64_t walked = 0;
    double longest = 0;
    do {
        const double b0 = now_ns();
        if (snakehead::gc::collect_until(snakehead::gc::now_ns() + 1'000'000, &rep) != Status::ok)
            die("collect_until failed");
        longest = std::max(longest, now_ns() - b0);
        walked += rep.objects_walked;
    } while (rep.objects_walked != 0);
    const double t2 = now_ns();
    const snakehead::gc::SharedStats after = snakehead::gc::shared_stats();
    std::printf("walk: a 4-ary tree of %zu objects: the store %.0f ns; the walk %.2f ms in 1 ms boxes (longest %.2f ms), "
                "%.1f ns per object (%llu walked, %llu promoted by it)\n",
                count, t1 - t0, (t2 - t1) / 1e6, longest / 1e6, (t2 - t1) / static_cast<double>(walked),
                static_cast<unsigned long long>(walked),
                static_cast<unsigned long long>(after.promoted_by_walk - before.promoted_by_walk));
    slot = nullptr;
}

}  // namespace

int main(int argc, char **argv)
{
    const bool quick = argc > 1 && std::strcmp(argv[1], "--quick") == 0;
    measure("hot", 10'000, 1'000'000, quick ? 5 : 21);
    measure("cold", quick ? 400'000 : 4'000'000, quick ? 400'000 : 2'000'000, quick ? 5 : 11);
    measure_walk(100'000);
    if (!quick)
        measure_walk(1'000'000);
    std::printf("(sink %llu)\n", static_cast<unsigned long long>(sink));
    return 0;
}
