/*
 * The write barrier's slow path and allocation during a mark (S5 follow-up
 * (a)): what a store and an allocation cost while a mark is under way, against
 * the same with no mark, on a heap shaped like XM1's factory (10^6 live nodes of
 * 32 bytes; stores of a random node into a random node's field, so both the
 * holder and the stored node are cold).
 *
 * The nodes are kept alive by one chain (node i's `next` is node i + 1) under a
 * single root, so the mark's root scan marks one node and the stores meet
 * unmarked nodes. While a mark is open the barrier appends the stored node to
 * the heap's log, and the collector marks from the log in its own steps (the
 * page found, the bitmaps read, the node marked and pushed grey: what the
 * barrier itself did before the log, at 108-111 ns a store here). Rows:
 *
 * - store, no mark: `holder.other = node` through Ref<T>, marking() false;
 * - store, mark open, values unmarked: the same stores just after the root scan;
 * - the collector's side of those stores: the log marked in slices, per entry;
 * - store, mark open, values marked: the same stores again, and the collector's
 *   side of them (each node already marked: up to the bitmap test);
 * - shade alone (no store), mark open, unmarked: the barrier's call without the
 *   holder's miss;
 * - allocation (allocate + adopt + construct), no mark and mark open.
 *
 * The time of each row is per operation, the median of `rounds` rounds of `ops`
 * operations, each round on fresh random nodes (a new mark for the unmarked
 * rows). Not part of the test runners; build it optimized with the collector
 * alone, from snakehead/runtime:
 *
 *     clang++ -std=c++20 -O2 -fno-exceptions -fno-rtti -Iinclude bench/gc/gc_barrier.cpp src/gc/gc.cpp -o gc_barrier
 *     cl /std:c++20 /O2 /GR- /EHs-c- /Iinclude bench\gc\gc_barrier.cpp src\gc\gc.cpp
 */
#include "snakehead/gc/gc.hpp"
#include "snakehead/gc/ref.hpp"

#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <new>
#include <vector>

using snakehead::gc::Object;
using snakehead::gc::Ref;
using snakehead::gc::Status;
using snakehead::gc::Tracer;
using snakehead::gc::Type;

namespace {

struct Node : Object {
    Ref<Node> next;
    Ref<Node> other;
    double value = 0;
};

void trace_node(Object *o, Tracer &t) noexcept
{
    auto *n = static_cast<Node *>(o);
    n->next.trace(t);
    n->other.trace(t);
}

const Type node_type{sizeof(Node), &trace_node, nullptr, false, 1};

Node *make() noexcept
{
    void *p = nullptr;
    if (snakehead::gc::allocate(sizeof(Node), &p) != Status::ok)
        std::abort();
    const Type *type = &node_type;
    std::memcpy(p, &type, sizeof type);
    if (snakehead::gc::adopt(p, static_cast<Object *>(p)) != Status::ok)
        std::abort();
    const Type *outer = snakehead::gc::constructing();
    snakehead::gc::set_constructing(type);
    Node *o = ::new (p) Node();
    snakehead::gc::set_constructing(outer);
    return o;
}

struct Roots {
    Node *head = nullptr;
    std::vector<Node *> temps;  /* this round's allocations, kept so they are not swept under us */
};

void trace_roots(Tracer &t, void *data) noexcept
{
    auto *r = static_cast<Roots *>(data);
    t.mark(r->head);
    for (Node *n : r->temps)
        t.mark(n);
}

std::int64_t now() noexcept
{
    return std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now().time_since_epoch())
        .count();
}

std::int64_t ticks = 0;
std::int64_t tick_clock(void *) noexcept
{
    return ticks++;
}

std::uint64_t seed = 88172645463325252ULL;
std::uint64_t next_random() noexcept
{
    seed ^= seed << 13;
    seed ^= seed >> 7;
    seed ^= seed << 17;
    return seed;
}

double median(std::vector<double> v)
{
    std::sort(v.begin(), v.end());
    return v[v.size() / 2];
}

/* A mark started now (the root scan only: one node marked), with nothing swept
 * or marked before it: the mark under way finished and swept first, then as
 * much garbage as is live made, then a box of a microsecond. */
void open_mark(Roots &roots) noexcept
{
    if (snakehead::gc::collect() != Status::ok)
        std::abort();
    while (snakehead::gc::sweeping())
        if (snakehead::gc::collect_step() != Status::ok)
            std::abort();
    roots.temps.clear();
    const std::uint64_t due = snakehead::gc::stats().live_bytes;
    const std::uint64_t at = snakehead::gc::allocated_bytes();
    while (snakehead::gc::allocated_bytes() - at < due)
        (void)make();
    /* a box of a microsecond starts it (retried: a box preempted before its
     * first step does nothing) */
    for (int tries = 0; !snakehead::gc::marking(); ++tries) {
        if (tries == 1000)
            std::abort();
        (void)snakehead::gc::collect_until(snakehead::gc::now_ns() + 1000);
    }
}

}  // namespace

int main(int argc, char **argv)
{
    const std::size_t live = argc > 1 ? static_cast<std::size_t>(std::atol(argv[1])) : 1'000'000;
    const int ops = 20'000;
    const int rounds = 15;
    auto heap = std::make_unique<snakehead::gc::Heap>();
    snakehead::gc::Heap::Scope here(*heap);
    std::vector<Node *> all(live);
    for (std::size_t i = 0; i < live; ++i)
        all[i] = make();
    for (std::size_t i = 0; i + 1 < live; ++i)
        all[i]->next = all[i + 1];
    Roots roots;
    roots.head = all[0];
    if (snakehead::gc::add_root_tracer(&trace_roots, &roots) != Status::ok)
        return 1;
    if (snakehead::gc::collect() != Status::ok)
        return 1;

    std::vector<std::size_t> holders(ops), values(ops);
    auto pick = [&] {
        for (int k = 0; k < ops; ++k) {
            holders[k] = next_random() % live;
            values[k] = next_random() % live;
        }
    };
    auto stores = [&]() -> double {
        const std::int64_t t0 = now();
        for (int k = 0; k < ops; ++k)
            all[holders[k]]->other = all[values[k]];
        return static_cast<double>(now() - t0) / ops;
    };
    auto shades = [&]() -> double {
        const std::int64_t t0 = now();
        for (int k = 0; k < ops; ++k)
            snakehead::gc::shade(all[values[k]]);
        return static_cast<double>(now() - t0) / ops;
    };
    /* the log marked, a slice per box (a clock that ticks once per read makes a
     * box of two ticks one slice): per entry */
    auto drains = [&]() -> double {
        const std::uint64_t entries = snakehead::gc::log_stats().entries;
        snakehead::gc::set_clock(&tick_clock);
        const std::int64_t t0 = now();
        while (snakehead::gc::log_stats().entries != 0)
            (void)snakehead::gc::collect_until(snakehead::gc::now_ns() + 2);
        const std::int64_t t1 = now();
        snakehead::gc::set_clock(nullptr);
        return entries != 0 ? static_cast<double>(t1 - t0) / static_cast<double>(entries) : 0.0;
    };
    auto allocs = [&]() -> double {
        const std::int64_t t0 = now();
        for (int k = 0; k < ops; ++k)
            roots.temps.push_back(make());
        return static_cast<double>(now() - t0) / ops;
    };

    std::vector<double> store_off, store_on, store_marked, shade_on, alloc_off, alloc_on, log_on, log_marked;
    for (int r = 0; r < rounds; ++r) {
        /* no mark */
        if (snakehead::gc::collect() != Status::ok)
            return 1;
        while (snakehead::gc::sweeping())
            (void)snakehead::gc::collect_step();
        roots.temps.clear();
        pick();
        store_off.push_back(stores());
        alloc_off.push_back(allocs());
        /* a mark open, the values unmarked; then the same values again, marked */
        open_mark(roots);
        pick();
        (void)drains();  /* (what the box that opened the mark left) */
        store_on.push_back(stores());
        log_on.push_back(drains());
        store_marked.push_back(stores());
        log_marked.push_back(drains());
        open_mark(roots);
        pick();
        shade_on.push_back(shades());
        open_mark(roots);
        alloc_on.push_back(allocs());
        if (!snakehead::gc::marking())
            return 1;
    }
    std::printf("gc_barrier: %zu live nodes, %d operations a round, median of %d rounds (ns per operation)\n", live,
                ops, rounds);
    std::printf("  store, no mark                      %7.1f\n", median(store_off));
    std::printf("  store, mark open, values unmarked   %7.1f\n", median(store_on));
    std::printf("    their entries marked from the log %7.1f\n", median(log_on));
    std::printf("  store, mark open, values marked     %7.1f\n", median(store_marked));
    std::printf("    their entries marked from the log %7.1f\n", median(log_marked));
    std::printf("  shade alone, mark open, unmarked    %7.1f\n", median(shade_on));
    std::printf("  allocation, no mark                 %7.1f\n", median(alloc_off));
    std::printf("  allocation, mark open               %7.1f\n", median(alloc_on));
    return 0;
}
