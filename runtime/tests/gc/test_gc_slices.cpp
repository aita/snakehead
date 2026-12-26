// SPDX-License-Identifier: MIT
/*
 * The collector's work cut into slices where S4's native runs found it uncut:
 * the sweep frees the unreached large objects a slice at a time
 * (counted with a test clock that ticks once per read, so that a box of two
 * ticks is one slice), keeps their memory as spares for the next large
 * allocations of their sizes, and leaves alone a large object made during the
 * sweep; and one object with many references (Type::trace_range) is traced in
 * pieces over many slices, with stores into its traced and untraced parts in
 * between, each finished mark checked by test mode against a stop-the-world
 * one. before_move() keeps a move from the untraced part into the traced part
 * safe; without it, test mode reports the miss.
 *
 * Each test runs on a heap of its own.
 */
#include "check.hpp"

#include "snakehead/gc/gc.hpp"
#include "snakehead/gc/ref.hpp"

#include <cstddef>
#include <cstdint>
#include <cstring>
#include <new>
#include <unordered_set>

using snakehead::gc::BoxReport;
using snakehead::gc::Heap;
using snakehead::gc::Object;
using snakehead::gc::Ref;
using snakehead::gc::Settings;
using snakehead::gc::Status;
using snakehead::gc::Tracer;
using snakehead::gc::Type;

namespace {

std::int64_t ticks = 0;

std::int64_t tick_clock(void *) noexcept
{
    return ticks++;
}

/* A box of one slice: the clock is read at the call and after each slice, so a
 * deadline two ticks after now_ns() leaves room for one. */
Status one_slice(BoxReport *rep) noexcept
{
    return snakehead::gc::collect_until(snakehead::gc::now_ns() + 2, rep);
}

template <class T>
T *make(const Type *type, std::size_t bytes = sizeof(T)) noexcept
{
    void *p = nullptr;
    if (snakehead::gc::allocate(bytes, &p) != Status::ok)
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

/* -- large objects ---------------------------------------------------------------- */

constexpr std::uint64_t MAGIC = 0x5eed5eed5eed5eedULL;

/* A large object (over small_max bytes): from calloc, or a spare. */
struct Blob : Object {
    static const Type info;
    std::uint64_t magic = MAGIC;
    unsigned char pad[1024];
};

const Type Blob::info{sizeof(Blob), nullptr, nullptr, false, 3};

constexpr int KEPT = 16;

void trace_blobs(Tracer &t, void *data) noexcept
{
    for (int i = 0; i < KEPT + 1; ++i)
        t.mark(static_cast<Blob **>(data)[i]);
}

bool all_zero(const unsigned char *p, std::size_t n) noexcept
{
    for (std::size_t i = 0; i < n; ++i)
        if (p[i] != 0)
            return false;
    return true;
}

/* -- an array traced in pieces ------------------------------------------------------ */

struct Node : Object {
    static const Type info;
    Ref<Node> left;
    std::uint64_t value = 0;
};

void trace_node(Object *o, Tracer &t) noexcept
{
    static_cast<Node *>(o)->left.trace(t);
}

const Type Node::info{sizeof(Node), &trace_node, nullptr, false, 1};

/* A heap object of `n` references, after its header. */
struct Array : Object {
    static const Type info;
    std::size_t n = 0;
    Ref<Node> *slots() noexcept { return reinterpret_cast<Ref<Node> *>(this + 1); }
};

std::uint64_t piece_marks_most = 0;  /* the most marks one trace_range call made */
std::size_t last_next = 0;           /* where the last call left off (trace_done: the end) */
std::uint64_t pieces = 0;

void trace_array(Object *o, Tracer &t) noexcept
{
    auto *a = static_cast<Array *>(o);
    for (std::size_t i = 0; i < a->n; ++i)
        a->slots()[i].trace(t);
}

std::size_t trace_array_range(Object *o, Tracer &t, std::size_t from, std::uint64_t max_marks) noexcept
{
    auto *a = static_cast<Array *>(o);
    const std::uint64_t start = t.marks();
    std::size_t i = from;
    while (i < a->n) {
        a->slots()[i++].trace(t);
        if (t.marks() - start >= max_marks)
            break;
    }
    const std::uint64_t made = t.marks() - start;
    if (made > piece_marks_most)
        piece_marks_most = made;
    pieces += 1;
    last_next = i < a->n ? i : snakehead::gc::trace_done;
    return last_next;
}

const Type Array::info{sizeof(Array), &trace_array, nullptr, false, 4, nullptr, &trace_array_range};

constexpr std::size_t N = 1000000;
constexpr int POOL = 1024;

void trace_array_root(Tracer &t, void *data) noexcept
{
    t.mark(*static_cast<Array **>(data));
}

/* An array of N references into a pool of POOL nodes, with three nodes no one
 * refers to yet (white once a mark starts) and a third, w3, only at slot N - 3. */
struct Scene {
    Array *array = nullptr;
    Node *w1 = nullptr;
    Node *w2 = nullptr;
    Node *w3 = nullptr;
};

bool make_scene(Scene *s) noexcept
{
    Node *pool[POOL];
    for (int i = 0; i < POOL; ++i) {
        pool[i] = make<Node>(&Node::info);
        if (pool[i] == nullptr)
            return false;
        pool[i]->value = static_cast<std::uint64_t>(i);
    }
    s->array = make<Array>(&Array::info, sizeof(Array) + N * sizeof(Ref<Node>));
    s->w1 = make<Node>(&Node::info);
    s->w2 = make<Node>(&Node::info);
    s->w3 = make<Node>(&Node::info);
    if (s->array == nullptr || s->w1 == nullptr || s->w2 == nullptr || s->w3 == nullptr)
        return false;
    s->array->n = N;
    for (std::size_t i = 0; i < N; ++i)
        s->array->slots()[i] = pool[i % POOL];
    s->array->slots()[N - 3] = s->w3;
    return true;
}

/* Boxes of one slice until the array is partway traced past its middle. */
bool trace_past_the_middle(const Scene &s, int *bad) noexcept
{
    BoxReport rep;
    for (int k = 0; k < 100000; ++k) {
        if (one_slice(&rep) != Status::ok)
            *bad += 1;
        if (snakehead::gc::current_heap().state.partial == s.array && last_next != snakehead::gc::trace_done && last_next > N / 2)
            return true;
    }
    return false;
}

/* A raw move of slot `from` to slot `to` (no barrier: what a container's erase does). */
void raw_move(Array *a, std::size_t from, std::size_t to) noexcept
{
    std::memcpy(static_cast<void *>(&a->slots()[to]), static_cast<const void *>(&a->slots()[from]), sizeof(Ref<Node>));
    std::memset(static_cast<void *>(&a->slots()[from]), 0, sizeof(Ref<Node>));
}

}  // namespace

TEST(gc_sweep_frees_large_objects_in_slices)
{
    Heap heap;
    Heap::Scope here(heap);
    Settings cfg;
    cfg.slice_larges = 8;
    cfg.slice_pages = 1;
    snakehead::gc::set_settings(cfg);
    Blob *roots[KEPT + 1] = {};
    CHECK(snakehead::gc::add_root_tracer(&trace_blobs, roots) == Status::ok);
    /* 4000 large objects (2 MiB: a mark is due), all but KEPT garbage, dirtied */
    constexpr int COUNT = 4000;
    std::unordered_set<std::uintptr_t> garbage;
    for (int i = 0; i < COUNT; ++i) {
        Blob *b = make<Blob>(&Blob::info);
        CHECK(b != nullptr);
        if (b == nullptr)
            return;
        std::memset(b->pad, 0xab, sizeof b->pad);
        if (i < KEPT)
            roots[i] = b;
        else
            garbage.insert(reinterpret_cast<std::uintptr_t>(b));
    }
    ticks = 0;
    snakehead::gc::set_clock(&tick_clock);
    std::uint64_t freed = 0, swept = 0, released = 0;
    int calls = 0, sweep_slices = 0;
    bool finished = false, idle = false;
    Blob *fresh = nullptr;
    while (!idle && calls < 100000) {
        BoxReport rep;
        CHECK(one_slice(&rep) == Status::ok);
        ++calls;
        CHECK(rep.slices <= 1);
        /* between two clock reads, at most a slice of large objects */
        CHECK(rep.larges_swept <= 8);
        CHECK(rep.larges_freed <= rep.larges_swept);
        CHECK(rep.most_larges_in_slice <= 8);
        /* and at most slice_frees (2) given back to the system */
        CHECK(rep.spares_released <= 2);
        CHECK(rep.most_released_in_slice <= 2);
        released += rep.spares_released;
        sweep_slices += rep.larges_swept > 0 ? 1 : 0;
        freed += rep.larges_freed;
        swept += rep.larges_swept;
        finished = finished || rep.finished_mark;
        /* a large object made partway through the sweep: not that sweep's to free */
        if (fresh == nullptr && freed > 0 && snakehead::gc::sweeping()) {
            fresh = make<Blob>(&Blob::info);
            CHECK(fresh != nullptr);
            roots[KEPT] = fresh;
        }
        idle = rep.idle;
    }
    CHECK(finished);
    CHECK(idle);
    CHECK(fresh != nullptr);
    CHECK_EQ(freed, COUNT - KEPT);
    CHECK(swept >= COUNT);
    CHECK(sweep_slices >= COUNT / 8);
    CHECK_EQ(snakehead::gc::stats().collections, 1);
    /* (what the sweep kept: the one made during it is counted by the next) */
    CHECK_EQ(snakehead::gc::stats().live_objects, KEPT);
    for (Blob *b : roots)
        CHECK(b != nullptr && b->magic == MAGIC);
    /* the spares stay under their cap (what the cycle allocated), and after this mass death
     * are trimmed to what is live now (16 objects: 1 MiB); the rest went back */
    const std::uint64_t spare = snakehead::gc::stats().spare_bytes;
    CHECK(spare > 0 && spare <= (std::uint64_t{1} << 20));
    CHECK(released > 0);
    /* (+1: the one made during the sweep took a spare) */
    CHECK_EQ(spare + (released + 1) * sizeof(Blob), static_cast<std::uint64_t>(COUNT - KEPT) * sizeof(Blob));
    /* a freed one's memory comes back, zeroed, for the next of its size */
    void *again = nullptr;
    CHECK(snakehead::gc::allocate(sizeof(Blob), &again) == Status::ok);
    CHECK(garbage.count(reinterpret_cast<std::uintptr_t>(again)) == 1);
    CHECK(again != nullptr && all_zero(static_cast<unsigned char *>(again), sizeof(Blob)));
    if (again != nullptr) {
        const Type *type = &Blob::info;
        std::memcpy(again, &type, sizeof type);
        CHECK(snakehead::gc::adopt(again, static_cast<Object *>(again)) == Status::ok);
    }
    /* the next cycle (1.3 MiB of small garbage makes one due): the spares it starts with go
     * back to the system, at most two a slice */
    const std::uint64_t untaken = snakehead::gc::stats().spare_bytes / sizeof(Blob);
    CHECK(untaken > 1000);
    for (int i = 0; i < 20000; ++i) {
        void *cell = nullptr;
        CHECK(snakehead::gc::allocate(64, &cell) == Status::ok);
    }
    std::uint64_t released2 = 0;
    bool started = false;
    idle = false;
    for (int k = 0; k < 100000 && !idle; ++k) {
        BoxReport rep;
        CHECK(one_slice(&rep) == Status::ok);
        CHECK(rep.spares_released <= 2);
        released2 += rep.spares_released;
        started = started || rep.started_mark;
        idle = rep.idle;
    }
    CHECK(started);
    CHECK_EQ(released2, untaken);
    CHECK_EQ(snakehead::gc::stats().collections, 2);
    /* the kept ones' marks were cleared: one whole collection frees what is no longer held */
    snakehead::gc::set_clock(nullptr);
    for (Blob *&b : roots)
        b = nullptr;
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK_EQ(snakehead::gc::stats().live_objects, 0);
    CHECK(!snakehead::gc::sweeping());
    snakehead::gc::remove_root_tracer(&trace_blobs, roots);
}

/* collect_step() sweeps the large objects too, a few per step, and collect() all at once. */
TEST(gc_collect_step_sweeps_large_objects)
{
    Heap heap;
    Heap::Scope here(heap);
    for (int i = 0; i < 3000; ++i)
        CHECK(make<Blob>(&Blob::info) != nullptr);
    for (int i = 0; i < 100000 && !snakehead::gc::sweeping(); ++i)
        CHECK(snakehead::gc::collect_step() == Status::ok);
    CHECK(snakehead::gc::sweeping());
    int steps = 0;
    for (; steps < 100000 && snakehead::gc::sweeping(); ++steps)
        CHECK(snakehead::gc::collect_step() == Status::ok);
    CHECK(!snakehead::gc::sweeping());
    CHECK(steps > 1);
    CHECK_EQ(snakehead::gc::stats().live_objects, 0);
    /* the spares not taken are given back at the next sweep */
    for (int i = 0; i < 10; ++i)
        CHECK(make<Blob>(&Blob::info) != nullptr);
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK(!snakehead::gc::sweeping());
    CHECK_EQ(snakehead::gc::stats().live_objects, 0);
}

TEST(gc_long_array_is_traced_in_pieces)
{
    Heap heap;
    Heap::Scope here(heap);
    Scene s;
    CHECK(make_scene(&s));
    if (s.array == nullptr)
        return;
    CHECK(snakehead::gc::add_root_tracer(&trace_array_root, &s.array) == Status::ok);
    snakehead::gc::set_test_mode(true);
    ticks = 0;
    snakehead::gc::set_clock(&tick_clock);
    piece_marks_most = 0;
    pieces = 0;
    last_next = 0;
    int bad = 0;
    CHECK(trace_past_the_middle(s, &bad));
    CHECK(snakehead::gc::marking());
    /* white objects stored into the traced half and the untraced half (the barrier shades both) */
    s.array->slots()[10] = s.w1;
    s.array->slots()[N - 2] = s.w2;
    /* each piece so far stayed inside a slice's share of marks */
    CHECK(piece_marks_most <= 1024);
    /* a move from the untraced part into the traced part, announced: the trace is finished first */
    snakehead::gc::before_move(s.array);
    CHECK(snakehead::gc::current_heap().state.partial == nullptr);
    raw_move(s.array, N - 3, 5);
    /* to the mark's end, checked by test mode against a stop-the-world mark */
    Status last = Status::ok;
    bool finished = false;
    std::uint64_t most_marks = 0;
    std::uint32_t cut = 0;
    for (int k = 0; k < 100000 && !finished; ++k) {
        BoxReport rep;
        last = one_slice(&rep);
        if (rep.most_marks_in_slice > most_marks)
            most_marks = rep.most_marks_in_slice;
        cut += rep.pieces;
        finished = rep.finished_mark;
        if (last != Status::ok)
            break;
    }
    CHECK(finished);
    CHECK_EQ(bad, 0);
    CHECK_EQ(static_cast<int>(last), static_cast<int>(Status::ok));
    CHECK(cut == 0);  /* (its trace finished at before_move(): nothing left to cut) */
    /* the array took many slices; none marked much past a slice's share */
    CHECK(pieces > N / 1024 / 2);
    CHECK(most_marks <= 1024 + 1);
    CHECK_EQ(snakehead::gc::stats().collections, 1);
    snakehead::gc::set_clock(nullptr);
    /* everything stored survives the sweep */
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK(s.w1->value == 0 && s.array->slots()[10].get() == s.w1);
    CHECK(s.array->slots()[N - 2].get() == s.w2 && s.array->slots()[5].get() == s.w3);
    snakehead::gc::remove_root_tracer(&trace_array_root, &s.array);
    snakehead::gc::set_test_mode(false);
}

/* The same move unannounced: an element moved from the untraced part into the
 * traced part is missed, and test mode says so. */
TEST(gc_move_without_before_move_is_missed)
{
    Heap heap;
    Heap::Scope here(heap);
    Scene s;
    CHECK(make_scene(&s));
    if (s.array == nullptr)
        return;
    CHECK(snakehead::gc::add_root_tracer(&trace_array_root, &s.array) == Status::ok);
    snakehead::gc::set_test_mode(true);
    ticks = 0;
    snakehead::gc::set_clock(&tick_clock);
    last_next = 0;
    int bad = 0;
    CHECK(trace_past_the_middle(s, &bad));
    CHECK(snakehead::gc::current_heap().state.partial == s.array);
    raw_move(s.array, N - 3, 5);
    Status last = Status::ok;
    for (int k = 0; k < 100000; ++k) {
        BoxReport rep;
        last = one_slice(&rep);
        if (rep.finished_mark || last != Status::ok)
            break;
    }
    CHECK_EQ(bad, 0);
    CHECK_EQ(static_cast<int>(last), static_cast<int>(Status::mark_missed));
    snakehead::gc::set_clock(nullptr);
    snakehead::gc::remove_root_tracer(&trace_array_root, &s.array);
    snakehead::gc::set_test_mode(false);
}

/* collect_step() and collect() finish an object partway traced. */
TEST(gc_collect_finishes_a_partial_trace)
{
    Heap heap;
    Heap::Scope here(heap);
    Scene s;
    CHECK(make_scene(&s));
    if (s.array == nullptr)
        return;
    CHECK(snakehead::gc::add_root_tracer(&trace_array_root, &s.array) == Status::ok);
    snakehead::gc::set_test_mode(true);
    ticks = 0;
    snakehead::gc::set_clock(&tick_clock);
    last_next = 0;
    int bad = 0;
    CHECK(trace_past_the_middle(s, &bad));
    CHECK_EQ(bad, 0);
    s.array->slots()[N - 1] = s.w1;
    /* test mode: a step traces one object, the partial one first, whole */
    CHECK(snakehead::gc::collect_step() == Status::ok);
    CHECK(snakehead::gc::current_heap().state.partial == nullptr);
    snakehead::gc::set_clock(nullptr);
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK(s.array->slots()[N - 1].get() == s.w1 && s.w1->value == 0);
    snakehead::gc::remove_root_tracer(&trace_array_root, &s.array);
    snakehead::gc::set_test_mode(false);
}

/* A mass death of small objects: the pages with nothing left in them go back a few a slice, not all at the sweep's end, the
 * sweep stays open until they have, and the heap is then within its limit. */
TEST(gc_vacant_pages_go_back_in_slices)
{
    static const Type plain{0, nullptr};
    Heap heap;
    Heap::Scope scope(heap);
    snakehead::gc::set_clock(&tick_clock, nullptr);
    std::size_t bytes = 0;
    for (; bytes < std::size_t{48} << 20; bytes += 512) {
        void *cell = nullptr;
        CHECK(snakehead::gc::allocate(512, &cell) == Status::ok);
        const Type *type = &plain;
        std::memcpy(cell, &type, sizeof type);
        CHECK(snakehead::gc::adopt(cell, static_cast<Object *>(cell)) == Status::ok);
    }
    CHECK(snakehead::gc::over_heap_limit());
    std::uint64_t released = 0, swept = 0;
    bool idle = false;
    for (int k = 0; k < 100000 && !idle; ++k) {
        BoxReport rep;
        CHECK(one_slice(&rep) == Status::ok);
        CHECK(rep.pages_released <= snakehead::gc::settings().slice_frees);
        CHECK(rep.pages_swept <= snakehead::gc::settings().slice_pages);
        released += rep.pages_released;
        swept += rep.pages_swept;
        idle = rep.idle;
    }
    CHECK(idle);
    CHECK(swept >= bytes / snakehead::gc::page_size);
    CHECK(released > 700);
    CHECK_EQ(snakehead::gc::stats().live_objects, 0u);
    /* what is kept is counted, and is what is live at the least: 1 MiB */
    CHECK_EQ(snakehead::gc::stats().spare_bytes, snakehead::gc::stats().pages * snakehead::gc::page_size);
    CHECK(snakehead::gc::stats().spare_bytes <= std::uint64_t{1} << 20);
    CHECK(!snakehead::gc::over_heap_limit());
}
