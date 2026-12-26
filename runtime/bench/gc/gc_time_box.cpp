// SPDX-License-Identifier: MIT
/*
 * The collector in time boxes (S2): collect_until() at frame boundaries,
 * a box of 1 ms, over heaps of 10^4, 10^5 and 10^6 live objects. Reports, per
 * heap, the time each box took outside the uncut steps (the done line: at most
 * the box + 100 us at 10^6 live) and its longest cut step, and the uncut steps
 * (the root scan that starts a mark, the mark's finish, the sweep's start), for
 * which there is no pass line yet.
 *
 * Two shapes of heap: a binary tree under one root (the root scan is short), and
 * the same nodes each held by a root table as well (the root scan marks every
 * node, the worst case). One node in 16 has a finalizer, one object in 1000 is
 * large (512 bytes). Between boxes the "game" makes garbage and moves a few
 * references through the barrier; each collection starts once twice as much was
 * allocated as is live, made at once after the last one ended.
 *
 * Not part of the test runners; build it optimized with the collector alone,
 * from snakehead/runtime:
 *
 *     clang++ -std=c++20 -O2 -fno-exceptions -fno-rtti -Iinclude bench/gc/gc_time_box.cpp src/gc/gc.cpp -o gc_time_box
 *     cl /std:c++20 /O2 /GR- /EHs-c- /Iinclude bench\gc\gc_time_box.cpp src\gc\gc.cpp
 *
 * Exits with 1 when the done line is missed.
 */
#include "snakehead/gc/gc.hpp"
#include "snakehead/gc/ref.hpp"

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <memory>
#include <new>
#include <vector>

using snakehead::gc::BoxReport;
using snakehead::gc::Object;
using snakehead::gc::Ref;
using snakehead::gc::Status;
using snakehead::gc::Tracer;
using snakehead::gc::Type;

namespace {

struct Node : Object {
    Ref<Object> left;
    Ref<Object> right;
    std::uint64_t value;
};

struct Big : Object {
    Ref<Object> next;
    char payload[512 - 2 * sizeof(void *)];
};

void trace_node(Object *o, Tracer &t) noexcept
{
    auto *n = static_cast<Node *>(o);
    n->left.trace(t);
    n->right.trace(t);
}

void trace_big(Object *o, Tracer &t) noexcept
{
    static_cast<Big *>(o)->next.trace(t);
}

std::uint64_t finalized = 0;

void finalize_node(Object *) noexcept
{
    ++finalized;
}

const Type node_type{sizeof(Node), &trace_node, nullptr, false, 1};
const Type final_type{sizeof(Node), &trace_node, &finalize_node, false, 2};
const Type big_type{sizeof(Big), &trace_big, nullptr, false, 3};

template <class T>
T *make(const Type *type) noexcept
{
    void *p = nullptr;
    if (snakehead::gc::allocate(sizeof(T), &p) != Status::ok)
        return nullptr;
    std::memcpy(p, &type, sizeof type);
    if (snakehead::gc::adopt(p, static_cast<Object *>(p)) != Status::ok)
        return nullptr;
    const Type *outer = snakehead::gc::constructing();
    snakehead::gc::set_constructing(type);
    T *o = ::new (p) T();
    snakehead::gc::set_constructing(outer);
    return o;
}

Object *make_object(std::size_t i) noexcept
{
    if (i % 1000 == 999)
        return make<Big>(&big_type);
    return make<Node>(i % 16 == 15 ? &final_type : &node_type);
}

/* What the roots hold: the tree's root, and (the table shape) every object. */
struct Roots {
    Object *top = nullptr;
    std::vector<Object *> table;
};

void trace_roots(Tracer &t, void *data) noexcept
{
    auto *r = static_cast<Roots *>(data);
    t.mark(r->top);
    for (Object *o : r->table)
        t.mark(o);
}

void link(Object *parent, Object *left, Object *right) noexcept
{
    if (parent->type == &big_type) {
        static_cast<Big *>(parent)->next = left;  /* (the right child hangs elsewhere) */
        return;
    }
    static_cast<Node *>(parent)->left = left;
    static_cast<Node *>(parent)->right = right;
}

struct Samples {
    std::vector<double> v;
    void add(double x) { v.push_back(x); }
    double max() const { return v.empty() ? 0 : *std::max_element(v.begin(), v.end()); }
    double median()
    {
        if (v.empty())
            return 0;
        std::sort(v.begin(), v.end());
        return v[v.size() / 2];
    }
};

struct Result {
    double cut_max_us = 0;      /* the most a box took outside the uncut steps */
    double slice_max_us = 0;    /* the longest cut step */
    Samples start, finish, sweep_start;  /* the uncut steps, us */
    int boxes = 0;
    bool ok = true;
};

constexpr std::int64_t box_ns = 1'000'000;
constexpr int cycles = 3;

Result run(std::size_t live, bool table) noexcept
{
    Result res;
    auto heap = std::make_unique<snakehead::gc::Heap>();
    snakehead::gc::Heap::Scope here(*heap);
    Roots roots;
    {
        std::vector<Object *> all(live);
        for (std::size_t i = 0; i < live; ++i) {
            all[i] = make_object(i);
            if (all[i] == nullptr) {
                res.ok = false;
                return res;
            }
        }
        /* children of i: 2i+1 (and 2i+2, but a big object holds only one; the
         * other hangs from i's left subtree's last node, as a list, so all stay reached) */
        std::vector<Object *> orphans;
        for (std::size_t i = 0; i < live; ++i) {
            Object *l = 2 * i + 1 < live ? all[2 * i + 1] : nullptr;
            Object *r = 2 * i + 2 < live ? all[2 * i + 2] : nullptr;
            link(all[i], l, r);
            if (all[i]->type == &big_type && r != nullptr)
                orphans.push_back(r);
        }
        roots.top = all[0];
        roots.table = std::move(orphans);  /* held by the roots in either shape */
        if (table)
            roots.table.insert(roots.table.end(), all.begin(), all.end());
    }
    if (snakehead::gc::add_root_tracer(&trace_roots, &roots) != Status::ok) {
        res.ok = false;
        return res;
    }
    /* the heap at rest first: a whole collection, so that its live size is known */
    if (snakehead::gc::collect() != Status::ok)
        res.ok = false;
    std::uint64_t serial = 0;
    for (int c = 0; c < cycles && res.ok; ++c) {
        /* twice as much garbage as is live: a mark is due */
        const std::uint64_t due = 2 * snakehead::gc::stats().live_bytes;
        const std::uint64_t at = snakehead::gc::allocated_bytes();
        while (snakehead::gc::allocated_bytes() - at < due)
            if (make_object(serial++) == nullptr)
                res.ok = false;
        bool finished = false;
        for (int frame = 0; frame < 1'000'000 && res.ok; ++frame) {
            /* the game's frame: some garbage, a few references moved */
            for (int k = 0; k < 500; ++k)
                if (make_object(serial++) == nullptr)
                    res.ok = false;
            for (int k = 0; k < 8; ++k) {
                auto *n = static_cast<Node *>(roots.top);
                Object *fresh = make<Node>(&node_type);
                if (fresh == nullptr) {
                    res.ok = false;
                    break;
                }
                static_cast<Node *>(fresh)->left = n->left.get();  /* moved under a new node */
                n->left = fresh;
            }
            BoxReport rep;
            if (snakehead::gc::collect_until(snakehead::gc::now_ns() + box_ns, &rep) != Status::ok) {
                res.ok = false;
                break;
            }
            res.boxes += 1;
            const std::int64_t uncut = rep.start_mark_ns + rep.finish_mark_ns + rep.sweep_start_ns;
            res.cut_max_us = std::max(res.cut_max_us, static_cast<double>(rep.used_ns - uncut) / 1000.0);
            res.slice_max_us = std::max(res.slice_max_us, static_cast<double>(rep.longest_slice_ns) / 1000.0);
            if (rep.started_mark)
                res.start.add(static_cast<double>(rep.start_mark_ns) / 1000.0);
            if (rep.finished_mark) {
                res.finish.add(static_cast<double>(rep.finish_mark_ns) / 1000.0);
                res.sweep_start.add(static_cast<double>(rep.sweep_start_ns) / 1000.0);
                finished = true;
            }
            if (finished && rep.idle)
                break;
        }
        if (!finished)
            res.ok = false;
    }
    snakehead::gc::remove_root_tracer(&trace_roots, &roots);
    return res;
}

}  // namespace

int main()
{
    const double line_us = static_cast<double>(box_ns) / 1000.0 + 100.0;
    std::printf("box %.0f us; slices of %u objects / %u pages; done line at 10^6 live: box outside the uncut steps <= %.0f us\n",
                static_cast<double>(box_ns) / 1000.0, snakehead::gc::settings().slice_objects,
                snakehead::gc::settings().slice_pages, line_us);
    std::printf("%-6s %8s %6s %10s %10s | %20s %20s %20s\n", "shape", "live", "boxes", "cut max", "slice max",
                "start mark med/max", "finish mark med/max", "sweep start med/max");
    bool pass = true;
    for (const bool table : {false, true})
        for (const std::size_t live : {std::size_t{10'000}, std::size_t{100'000}, std::size_t{1'000'000}}) {
            Result r = run(live, table);
            if (!r.ok) {
                std::printf("%-6s %8zu: the run failed\n", table ? "table" : "tree", live);
                pass = false;
                continue;
            }
            std::printf("%-6s %8zu %6d %8.1fus %8.1fus | %9.1f/%8.1fus %9.1f/%8.1fus %9.1f/%8.1fus\n",
                        table ? "table" : "tree", live, r.boxes, r.cut_max_us, r.slice_max_us,
                        r.start.median(), r.start.max(), r.finish.median(), r.finish.max(),
                        r.sweep_start.median(), r.sweep_start.max());
            if (live == 1'000'000 && r.cut_max_us > line_us)
                pass = false;
        }
    std::printf("%s\n", pass ? "done line met" : "done line MISSED");
    return pass ? 0 : 1;
}
