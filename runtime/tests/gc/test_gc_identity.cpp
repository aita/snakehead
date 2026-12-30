// SPDX-License-Identifier: MIT
/*
 * Identity numbers (gc.hpp, identity(); Snakehead's id()): the same for an
 * object's life, across collections; different for objects alive together, on
 * one heap and on heaps of several threads; not handed on to an object made in
 * a dead one's cell, nor in a released one's (small or large); kept when a heap
 * is adopted. Memory outside every heap (an object in a function's frame) gives
 * its address, which no number meets.
 *
 * The worker threads never CHECK (the runner's report is not shared between
 * threads): each returns what it saw, and the main thread checks it.
 */
#include "check.hpp"

#include "snakehead/gc/gc.hpp"

#include <cstdint>
#include <cstring>
#include <new>
#include <set>
#include <thread>
#include <vector>

using snakehead::gc::Heap;
using snakehead::gc::Object;
using snakehead::gc::Status;
using snakehead::gc::Tracer;
using snakehead::gc::Type;

namespace {

struct Cell : Object {
    static const Type info;
    std::uint64_t value = 0;
};

const Type Cell::info{sizeof(Cell), nullptr};

Cell *make_cell() noexcept
{
    void *p = nullptr;
    if (snakehead::gc::allocate(sizeof(Cell), &p) != Status::ok)
        return nullptr;
    const Type *type = &Cell::info;
    std::memcpy(p, &type, sizeof type);
    if (snakehead::gc::adopt(p, static_cast<Object *>(p)) != Status::ok)
        return nullptr;
    const Type *outer = snakehead::gc::constructing();
    snakehead::gc::set_constructing(type);
    Cell *c = ::new (p) Cell();
    snakehead::gc::set_constructing(outer);
    return c;
}

/* A large object (over small_max bytes: a medium cell of its own). */
struct Wide : Object {
    static const Type info;
    unsigned char bytes[2000] = {};
};

const Type Wide::info{sizeof(Wide), nullptr};

Wide *make_wide() noexcept
{
    void *p = nullptr;
    if (snakehead::gc::allocate(sizeof(Wide), &p) != Status::ok)
        return nullptr;
    const Type *type = &Wide::info;
    std::memcpy(p, &type, sizeof type);
    if (snakehead::gc::adopt(p, static_cast<Object *>(p)) != Status::ok)
        return nullptr;
    const Type *outer = snakehead::gc::constructing();
    snakehead::gc::set_constructing(type);
    Wide *w = ::new (p) Wide();
    snakehead::gc::set_constructing(outer);
    return w;
}

/* The objects a test keeps, traced by a root tracer. */
struct Kept {
    std::vector<Object *> objects;
};

void trace_kept(Tracer &t, void *data) noexcept
{
    for (Object *o : static_cast<Kept *>(data)->objects)
        t.mark(o);
}

std::uint64_t id_of(const Object *o) noexcept
{
    std::uint64_t n = 0;
    if (snakehead::gc::identity(o, &n) != Status::ok)
        return 0;
    return n;
}

}  // namespace

TEST(gc_identity_is_kept_across_collections)
{
    Heap heap;
    Heap::Scope scope(heap);
    snakehead::gc::set_test_mode(true);
    Kept kept;
    CHECK(snakehead::gc::add_root_tracer(&trace_kept, &kept) == Status::ok);
    std::vector<std::uint64_t> ids;
    for (int i = 0; i < 1000; ++i) {
        Cell *c = make_cell();
        CHECK(c != nullptr);
        kept.objects.push_back(c);
        CHECK(make_cell() != nullptr);  /* garbage between them */
    }
    for (Object *o : kept.objects)
        ids.push_back(id_of(o));
    std::set<std::uint64_t> distinct(ids.begin(), ids.end());
    CHECK_EQ(distinct.size(), ids.size());
    for (std::uint64_t n : ids)
        CHECK(n % 2 == 1);  /* a number, never an address */
    for (int round = 0; round < 3; ++round) {
        CHECK(snakehead::gc::collect() == Status::ok);
        for (std::size_t i = 0; i < kept.objects.size(); ++i)
            CHECK_EQ(id_of(kept.objects[i]), ids[i]);
    }
    /* asked again, the same number, with no collection between */
    CHECK_EQ(id_of(kept.objects[0]), id_of(kept.objects[0]));
    snakehead::gc::remove_root_tracer(&trace_kept, &kept);
    snakehead::gc::set_test_mode(false);
}

TEST(gc_identity_of_a_dead_object_is_not_its_cells_next)
{
    Heap heap;
    Heap::Scope scope(heap);
    Kept kept;
    CHECK(snakehead::gc::add_root_tracer(&trace_kept, &kept) == Status::ok);
    Cell *a = make_cell();
    CHECK(a != nullptr);
    const void *where = a;
    const std::uint64_t first = id_of(a);
    CHECK(first != 0);
    a = nullptr;
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK(snakehead::gc::collect() == Status::ok);
    /* the freed cell is taken again: the new object there is given a new number */
    Cell *again = nullptr;
    for (int i = 0; i < 100000 && again == nullptr; ++i) {
        Cell *c = make_cell();
        CHECK(c != nullptr);
        kept.objects.push_back(c);
        if (static_cast<const void *>(c) == where)
            again = c;
    }
    CHECK(again != nullptr);
    if (again != nullptr)
        CHECK(id_of(again) != first);
    snakehead::gc::remove_root_tracer(&trace_kept, &kept);
}

TEST(gc_identity_of_a_released_object_is_not_its_cells_next)
{
    /* release() gives a cell back at once (eager freeing): a small one to its class, a large
     * one's to its medium class; the next object made there is not given the number */
    Heap h;
    Heap::Scope scope(h);
    Cell *c = make_cell();
    CHECK(c != nullptr);
    const std::uint64_t small_first = id_of(c);
    snakehead::gc::release(c);
    Cell *c2 = make_cell();
    CHECK(static_cast<void *>(c2) == static_cast<void *>(c));
    CHECK(id_of(c2) != small_first);
    Wide *w = make_wide();
    CHECK(w != nullptr);
    const std::uint64_t large_first = id_of(w);
    snakehead::gc::release(w);
    Wide *w2 = make_wide();
    CHECK(static_cast<void *>(w2) == static_cast<void *>(w));
    CHECK(id_of(w2) != large_first);
}

TEST(gc_identity_outside_every_heap_is_the_address)
{
    alignas(16) unsigned char frame[sizeof(Cell)] = {};
    const Object *o = reinterpret_cast<const Object *>(frame);
    std::uint64_t n = 1;
    CHECK(snakehead::gc::identity(o, &n) == Status::ok);
    CHECK_EQ(n, static_cast<std::uint64_t>(reinterpret_cast<std::uintptr_t>(o)));
    CHECK(n % 2 == 0);
}

TEST(gc_identity_of_another_heaps_object_is_refused)
{
    Heap other;
    Cell *c = nullptr;
    {
        Heap::Scope scope(other);
        c = make_cell();
    }
    CHECK(c != nullptr);
    Heap mine;
    Heap::Scope scope(mine);
    std::uint64_t n = 0;
    CHECK(snakehead::gc::identity(c, &n) == Status::not_owned);
}

namespace {

/* A worker's heap, the objects it keeps and their numbers. */
struct Worker {
    Heap heap;
    std::vector<Object *> objects;
    std::vector<std::uint64_t> ids;
    int failures = 0;
};

void run_worker(Worker &w, int count) noexcept
{
    Heap::Scope scope(w.heap);
    Kept kept;
    if (snakehead::gc::add_root_tracer(&trace_kept, &kept) != Status::ok)
        w.failures += 1;
    for (int i = 0; i < count; ++i) {
        Cell *c = make_cell();
        if (c == nullptr) {
            w.failures += 1;
            break;
        }
        kept.objects.push_back(c);
        w.ids.push_back(id_of(c));
        if (i % 1000 == 999 && snakehead::gc::collect() != Status::ok)
            w.failures += 1;
    }
    /* after the collections, the same numbers */
    for (std::size_t i = 0; i < kept.objects.size(); ++i)
        if (id_of(kept.objects[i]) != w.ids[i])
            w.failures += 1;
    w.objects = kept.objects;
    snakehead::gc::remove_root_tracer(&trace_kept, &kept);
}

}  // namespace

TEST(gc_identity_on_threads_is_distinct_and_kept_by_adoption)
{
    constexpr int threads = 4;
    constexpr int count = 10000;
    std::vector<Worker> workers(threads);
    std::vector<std::thread> running;
    for (Worker &w : workers)
        running.emplace_back([&w] { run_worker(w, count); });
    for (std::thread &t : running)
        t.join();
    std::set<std::uint64_t> all;
    for (Worker &w : workers) {
        CHECK_EQ(w.failures, 0);
        all.insert(w.ids.begin(), w.ids.end());
    }
    CHECK_EQ(all.size(), static_cast<std::size_t>(threads * count));
    /* adopted, the objects keep their numbers in the adopting heap */
    Heap main;
    Heap::Scope scope(main);
    Kept kept;
    CHECK(snakehead::gc::add_root_tracer(&trace_kept, &kept) == Status::ok);
    for (Worker &w : workers) {
        CHECK(snakehead::gc::adopt_heap(w.heap) == Status::ok);
        kept.objects.insert(kept.objects.end(), w.objects.begin(), w.objects.end());
    }
    CHECK(snakehead::gc::collect() == Status::ok);
    std::size_t same = 0;
    std::size_t k = 0;
    for (Worker &w : workers)
        for (std::uint64_t n : w.ids)
            same += id_of(kept.objects[k++]) == n ? 1 : 0;
    CHECK_EQ(same, all.size());
    snakehead::gc::remove_root_tracer(&trace_kept, &kept);
}
