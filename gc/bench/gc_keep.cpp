/*
 * What the keep test (Type::keep, G1) adds to a mark's uncut finish: the
 * walk of the rescan record for unreached objects whose type keeps them, and
 * the marking from each one handed over. A heap of `live` rescanned objects (a
 * game's suspended generators) held by a root table, each with a node, and
 * `dropped` more that nothing reaches, each holding a chain of `chain` nodes:
 *
 * - none: no dropped object (the finish rescans the live ones);
 * - freed: the dropped ones' type has no keep test (they are freed);
 * - kept: their type keeps them (handed over, with their chains marked).
 *
 * Reports the median of the mark's finish (BoxReport::finish_mark_ns) over the
 * runs, each a whole collection by collect_until() with a long box. Not part of
 * the test runners; build it optimized with the collector alone, from
 * snakehead/gc:
 *
 *     clang++ -std=c++20 -O2 -fno-exceptions -fno-rtti -Iinclude bench/gc_keep.cpp src/gc.cpp -o gc_keep
 *     cl /std:c++20 /O2 /GR- /EHs-c- /Iinclude bench\gc_keep.cpp src\gc.cpp
 */
#include "snakehead/gc/gc.hpp"

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <new>
#include <vector>

using snakehead::gc::BoxReport;
using snakehead::gc::Object;
using snakehead::gc::Status;
using snakehead::gc::Tracer;
using snakehead::gc::Type;

namespace {

struct Node : Object {
    Object *next = nullptr;
    std::uint64_t value = 0;
};

/* A generator's stand-in: rescanned, its reference stored without the barrier. */
struct Frame : Object {
    Object *held = nullptr;
    bool pending = true;
};

void trace_node(Object *o, Tracer &t) noexcept
{
    t.mark(static_cast<Node *>(o)->next);
}

void trace_frame(Object *o, Tracer &t) noexcept
{
    t.mark(static_cast<Frame *>(o)->held);
}

bool keep_frame(const Object *o) noexcept
{
    return static_cast<const Frame *>(o)->pending;
}

const Type node_type{sizeof(Node), &trace_node, nullptr, false, 1};
const Type frame_type{sizeof(Frame), &trace_frame, nullptr, true, 2};
#if defined(GC_KEEP_BASELINE)   /* the collector before the keep test: kept is freed too */
const Type kept_type{sizeof(Frame), &trace_frame, nullptr, true, 3};
}  // namespace
namespace snakehead::gc {
inline Object *take_kept_none() noexcept { return nullptr; }
}  // namespace snakehead::gc
namespace {
#define take_kept() take_kept_none()
#else
const Type kept_type{sizeof(Frame), &trace_frame, nullptr, true, 3, nullptr, nullptr, false, nullptr, &keep_frame};
#endif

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

std::vector<Frame *> table;

void trace_table(Tracer &t, void *) noexcept
{
    for (Frame *f : table)
        t.mark(f);
}

std::int64_t far_deadline() noexcept
{
    return snakehead::gc::now_ns() + std::int64_t{60} * 1000 * 1000 * 1000;
}

void drop(std::size_t dropped, std::size_t chain, const Type *type) noexcept
{
    for (std::size_t i = 0; i < dropped; ++i) {
        Frame *f = make<Frame>(type);
        Object *head = nullptr;
        for (std::size_t k = 0; k < chain; ++k) {
            Node *n = make<Node>(&node_type);
            n->next = head;
            head = n;
        }
        f->held = head;
    }
}

std::int64_t run(const char *shape, std::size_t live, std::size_t dropped, std::size_t chain, const Type *type)
{
    std::vector<std::int64_t> finishes;
    for (int r = 0; r < 7; ++r) {
        drop(dropped, chain, type);
        /* garbage, so that a mark is due (at least 1 MiB allocated) */
        for (std::size_t i = 0; i < std::max(3 * live, std::size_t{70000}); ++i)
            (void)make<Node>(&node_type);
        BoxReport rep;
        for (int k = 0; k < 16; ++k) {
            if (snakehead::gc::collect_until(far_deadline(), &rep) != Status::ok)
                return -1;
            if (rep.finished_mark) {
                finishes.push_back(rep.finish_mark_ns);
                break;
            }
        }
        /* their user is done with them (closed): the next collections free them */
        while (Object *o = snakehead::gc::take_kept())
            static_cast<Frame *>(o)->pending = false;
        (void)snakehead::gc::collect();
        (void)snakehead::gc::collect();
    }
    std::sort(finishes.begin(), finishes.end());
    const std::int64_t median = finishes.empty() ? -1 : finishes[finishes.size() / 2];
    std::printf("%-6s live %7zu dropped %6zu chain %2zu: finish %8.1f us (median of %zu)\n", shape, live, dropped, chain,
                static_cast<double>(median) / 1000.0, finishes.size());
    return median;
}

}  // namespace

int main()
{
    if (snakehead::gc::add_root_tracer(&trace_table, nullptr) != Status::ok)
        return 1;
    for (std::size_t live : {std::size_t{10000}, std::size_t{100000}}) {
        table.clear();
        for (std::size_t i = 0; i < live; ++i) {
            Frame *f = make<Frame>(&frame_type);
            f->held = make<Node>(&node_type);
            table.push_back(f);
        }
        for (std::size_t dropped : {std::size_t{1000}, std::size_t{10000}}) {
            run("none", live, 0, 0, &frame_type);
            for (std::size_t chain : {std::size_t{0}, std::size_t{8}}) {
                run("freed", live, dropped, chain, &frame_type);
                run("kept", live, dropped, chain, &kept_type);
            }
        }
    }
    table.clear();
    (void)snakehead::gc::collect();
    (void)snakehead::gc::collect();
    return 0;
}
