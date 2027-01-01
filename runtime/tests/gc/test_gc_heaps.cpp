// SPDX-License-Identifier: MIT
/*
 * Several heaps (S1): a heap per thread, each allocating and collecting
 * in test mode at once, with no missed mark and no pointer across heaps; a
 * pointer planted from one heap into another, which test mode reports; the
 * current heap a Heap::Scope switches; and a heap's destruction.
 *
 * The worker threads never CHECK (the runner's report is not shared between
 * threads): each returns what it saw, and the main thread checks it.
 */
#include "check.hpp"

#include "snakehead/gc/gc.hpp"
#include "snakehead/gc/ref.hpp"

#include <cstddef>
#include <cstdint>
#include <cstring>
#include <memory>
#include <new>
#include <thread>
#include <vector>

using snakehead::gc::Heap;
using snakehead::gc::Object;
using snakehead::gc::Ref;
using snakehead::gc::Status;
using snakehead::gc::Tracer;
using snakehead::gc::Type;

namespace {

constexpr std::uint64_t MAGIC = 0x4ea95eedULL;

struct Node : Object {
    static const Type info;
    Ref<Node> left;
    Ref<Node> right;
    Object *raw = nullptr;  /* traced, stored without the barrier: where the test plants a pointer */
    std::uint64_t magic = MAGIC;
    std::uint64_t value = 0;
};

void trace_node(Object *o, Tracer &t) noexcept
{
    auto *n = static_cast<Node *>(o);
    n->left.trace(t);
    n->right.trace(t);
    t.mark(n->raw);
}

/* finalized nodes, per thread */
thread_local int finalized = 0;

void count_finalized(Object *) noexcept
{
    ++finalized;
}

const Type Node::info{sizeof(Node), &trace_node, &count_finalized, false, 1};

/* A node on the current heap (null if the allocation failed). */
Node *make_node(std::uint64_t value) noexcept
{
    void *p = nullptr;
    if (snakehead::gc::allocate(sizeof(Node), &p) != Status::ok)
        return nullptr;
    const Type *type = &Node::info;
    std::memcpy(p, &type, sizeof type);
    if (snakehead::gc::adopt(p, static_cast<Object *>(p)) != Status::ok)
        return nullptr;
    const Type *outer = snakehead::gc::constructing();
    snakehead::gc::set_constructing(type);
    Node *n = ::new (p) Node();
    snakehead::gc::set_constructing(outer);
    n->value = value;
    return n;
}

constexpr int TABLE = 32;

struct Table {
    Node *slots[TABLE] = {};
};

void trace_table(Tracer &t, void *data) noexcept
{
    for (Node *n : static_cast<Table *>(data)->slots)
        t.mark(n);
}

/* What one heap's thread saw. */
struct Outcome {
    int failures = 0;              /* an allocation failed, or a kept node was not intact */
    int bad_status = 0;            /* a step or a collection reported something but ok */
    Status first_bad = Status::ok;
    std::uint64_t collections = 0;
    std::uint64_t live_after = 0;  /* objects left once its roots were gone */
    int made = 0;
    int finalized = 0;
    bool started_on_default = false;
    bool scoped = false;
};

void note(Outcome &out, Status st) noexcept
{
    if (st != Status::ok && out.bad_status++ == 0)
        out.first_bad = st;
}

/* A churn on its own heap, in test mode: garbage, kept nodes moved between
 * each other through the barrier, steps after each round. */
void churn(Heap &heap, int rounds, Outcome &out) noexcept
{
    out.started_on_default = &snakehead::gc::current_heap() == &snakehead::gc::default_heap();
    Heap::Scope scope(heap);
    out.scoped = &snakehead::gc::current_heap() == &heap;
    finalized = 0;
    snakehead::gc::set_test_mode(true);
    Table table;
    note(out, snakehead::gc::add_root_tracer(&trace_table, &table));
    std::uint64_t serial = 0;
    for (int step = 0; step < rounds && out.failures == 0; ++step) {
        Node *g = make_node(0);
        for (int i = 0; i < 4 && g != nullptr; ++i) {
            Node *n = make_node(0);
            if (n != nullptr)
                n->left = g;
            g = n;
        }
        Node *keep = make_node(++serial);
        out.made += 6;
        if (g == nullptr || keep == nullptr) {
            out.failures += 1;
            break;
        }
        const int i = step % TABLE;
        Node *other = table.slots[(i * 7 + 3) % TABLE];
        if (other != nullptr) {
            keep->left = other->left;  /* moved to the new node */
            other->left = nullptr;
            other->right = keep;       /* a store into an old node */
        } else {
            keep->left = make_node(0);
            out.made += 1;
        }
        table.slots[i] = keep;
        for (Node *n : table.slots)
            for (Node *m = n; m != nullptr; m = m->right.get())
                if (m->magic != MAGIC || (m->left.get() != nullptr && m->left->magic != MAGIC))
                    out.failures += 1;
        /* test mode traces one object per step: more steps than new objects, so marks end */
        for (int k = 0; k < 10; ++k)
            note(out, snakehead::gc::collect_step());
    }
    out.collections = snakehead::gc::stats().collections;
    for (Node *&slot : table.slots)
        slot = nullptr;
    snakehead::gc::remove_root_tracer(&trace_table, &table);
    note(out, snakehead::gc::collect());  /* finishes the mark under way: what it reached floats */
    note(out, snakehead::gc::collect());
    out.live_after = snakehead::gc::stats().live_objects;
    out.finalized = finalized;
    snakehead::gc::set_test_mode(false);
}

void heaps_on_threads(int count, int rounds) noexcept
{
    const std::uint64_t default_collections = snakehead::gc::stats().collections;
    std::vector<std::unique_ptr<Heap>> heaps;
    std::vector<Outcome> outcomes(static_cast<std::size_t>(count));
    std::vector<std::thread> threads;
    for (int i = 0; i < count; ++i)
        heaps.push_back(std::make_unique<Heap>());
    for (int i = 0; i < count; ++i)
        threads.emplace_back([&heaps, &outcomes, i, rounds] { churn(*heaps[i], rounds, outcomes[i]); });
    for (std::thread &t : threads)
        t.join();
    for (const Outcome &out : outcomes) {
        CHECK(out.started_on_default);
        CHECK(out.scoped);
        CHECK_EQ(out.failures, 0);
        CHECK_EQ(out.bad_status, 0);
        CHECK_EQ(static_cast<int>(out.first_bad), static_cast<int>(Status::ok));
        CHECK(out.collections >= 3);
        CHECK_EQ(out.live_after, 0);
        CHECK_EQ(out.finalized, out.made);
    }
    /* the default heap was not touched */
    CHECK_EQ(snakehead::gc::stats().collections, default_collections);
}

}  // namespace

TEST(gc_heaps_on_2_threads)
{
    heaps_on_threads(2, 4000);
}

TEST(gc_heaps_on_8_threads)
{
    heaps_on_threads(8, 2000);
}

#if defined(SNAKEHEAD_GC_DEBUG)
/* A heap's end frees what is left in it, and fills it as the sweep would:
 * a small cell and a run, freed with the heap, hold the pattern. */
TEST(gc_heap_end_poisons_what_was_left_in_a_debug_build)
{
    constexpr unsigned char freed_byte = 0xdb;  /* gc.cpp's */
    const auto filled = [](const void *p, std::size_t n) noexcept {
        for (std::size_t k = 0; k < n; ++k)
            if (static_cast<const unsigned char *>(p)[k] != freed_byte)
                return false;
        return true;
    };
    void *small = nullptr;
    void *large = nullptr;
    {
        Heap h;
        Heap::Scope scope(h);
        CHECK(snakehead::gc::allocate(48, &small) == Status::ok);
        CHECK(snakehead::gc::allocate(70000, &large) == Status::ok);
        std::memset(small, 0x5a, 48);
        std::memset(large, 0x5a, 70000);
    }
    /* (their pages wait, committed, among the range's cached ones) */
    CHECK(filled(small, 48));
    CHECK(filled(large, 70000));
}
#endif

TEST(gc_heap_scope_switches_the_current_heap)
{
    Heap &main_heap = snakehead::gc::current_heap();
    CHECK(&main_heap == &snakehead::gc::default_heap());
    Heap a;
    Heap b;
    {
        Heap::Scope in_a(a);
        CHECK(&snakehead::gc::current_heap() == &a);
        {
            Heap::Scope in_b(b);
            CHECK(&snakehead::gc::current_heap() == &b);
        }
        CHECK(&snakehead::gc::current_heap() == &a);
        /* each heap counts its own allocation */
        CHECK(make_node(1) != nullptr);
        CHECK_EQ(snakehead::gc::allocated_bytes(), sizeof(Node));
    }
    CHECK(&snakehead::gc::current_heap() == &main_heap);
    Heap::Scope in_b(b);
    CHECK_EQ(snakehead::gc::allocated_bytes(), 0);
}

TEST(gc_test_mode_catches_a_pointer_into_another_heap)
{
    Heap a;
    Heap b;
    Table in_a;
    Table in_b;
    static Node outside;  /* not on any heap: ignored, as always */
    {
        Heap::Scope s(b);
        snakehead::gc::set_test_mode(true);
        CHECK(snakehead::gc::add_root_tracer(&trace_table, &in_b) == Status::ok);
        in_b.slots[0] = make_node(2);
    }
    Heap::Scope s(a);
    snakehead::gc::set_test_mode(true);
    CHECK(snakehead::gc::add_root_tracer(&trace_table, &in_a) == Status::ok);
    Node *n = make_node(1);
    in_a.slots[0] = n;
    n->raw = &outside;
    CHECK(snakehead::gc::collect() == Status::ok);
    /* planted: a's node refers to b's */
    n->raw = in_b.slots[0];
    CHECK(snakehead::gc::collect() == Status::cross_heap);
    /* in a root of a too, and found by an incremental mark as well */
    n->raw = nullptr;
    in_a.slots[1] = in_b.slots[0];
    Status last = Status::ok;
    for (int i = 0; i < 1000 && last == Status::ok; ++i)
        last = snakehead::gc::collect_step();
    CHECK(last == Status::cross_heap);
    for (int i = 0; i < 1000 && (snakehead::gc::marking() || snakehead::gc::sweeping()); ++i)
        CHECK(snakehead::gc::collect_step() == Status::ok);
    /* gone: the next mark is clean, and b's node is intact */
    in_a.slots[1] = nullptr;
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK(in_b.slots[0]->magic == MAGIC);
}

TEST(gc_visiting_tracer_and_contains)
{
    /* a visiting tracer hands over what a trace function marks, whatever heap it
     * is in, and marks nothing; contains() tells a heap's memory from the rest */
    Heap a;
    Heap b;
    Node *in_b = nullptr;
    {
        Heap::Scope s(b);
        in_b = make_node(2);
    }
    Heap::Scope s(a);
    static Node outside;
    Node *n = make_node(1);
    Node *left = make_node(3);
    n->left = left;
    n->raw = in_b;
    n->right = nullptr;
    struct Seen {
        std::vector<const Object *> got;
    } seen;
    Tracer visit([](const Object *o, void *data) noexcept { static_cast<Seen *>(data)->got.push_back(o); }, &seen);
    Node::info.trace(n, visit);
    CHECK_EQ(seen.got.size(), std::size_t{2});   /* left and raw (right is null) */
    CHECK(seen.got[0] == left);
    CHECK(seen.got[1] == in_b);
    CHECK_EQ(visit.marks(), 2);   /* (nothing is marked for an empty place) */
    CHECK(snakehead::gc::contains(a, n));
    CHECK(snakehead::gc::contains(a, left));
    CHECK(!snakehead::gc::contains(a, in_b));
    CHECK(snakehead::gc::contains(b, in_b));
    CHECK(!snakehead::gc::contains(a, &outside));
    CHECK(!snakehead::gc::contains(b, &outside));
    Heap never_used;
    CHECK(!snakehead::gc::contains(never_used, n));
}

TEST(gc_destroying_a_heap_finalizes_what_is_left)
{
    finalized = 0;
    /* a root that outlives its heap: cut loose, so unlinking it after writes only into it */
    snakehead::gc::Root late;
    late.trace_root = [](const snakehead::gc::Root *, Tracer &) noexcept {};
    {
        Heap h;
        Heap::Scope s(h);
        CHECK(snakehead::gc::link_root(&late) == Status::ok);
        Table table;
        CHECK(snakehead::gc::add_root_tracer(&trace_table, &table) == Status::ok);
        for (Node *&slot : table.slots)
            slot = make_node(1);
        CHECK(snakehead::gc::collect() == Status::ok);
        CHECK_EQ(finalized, 0);
        CHECK_EQ(snakehead::gc::stats().live_objects, TABLE);
    }
    CHECK_EQ(finalized, TABLE);
    CHECK(late.next == &late && late.prev == &late);
    snakehead::gc::unlink_root(&late);
}
