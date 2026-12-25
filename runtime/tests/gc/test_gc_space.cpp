// SPDX-License-Identifier: MIT
/*
 * The reserved range and its side table: every page of a heap
 * (small cells, the cells of large objects, a run's pages) carries the heap's
 * id in the table, memory outside the heaps carries none, and a destroyed
 * heap's pages carry none again; large objects come zeroed from their size
 * class or from a run, are reused after a collection, and a pointer into the
 * middle of a run is no object's.
 */
#include "check.hpp"

#include "snakehead/gc/gc.hpp"

#include <cstdint>
#include <cstdio>
#include <cstring>
#include <vector>

using snakehead::gc::Heap;
using snakehead::gc::Object;
using snakehead::gc::Status;
using snakehead::gc::Tracer;
using snakehead::gc::Type;
namespace detail = snakehead::gc::detail;

namespace {

struct Plain : Object {
    static const Type info;
    Object *other = nullptr;
};

void trace_plain(Object *o, Tracer &t) noexcept
{
    t.mark(static_cast<Plain *>(o)->other);
}

const Type Plain::info{sizeof(Plain), &trace_plain};

/* An object of `bytes` bytes on the current heap whose type is `type` (null: the allocation failed). */
Object *make(const Type *type, std::size_t bytes) noexcept
{
    void *p = nullptr;
    if (snakehead::gc::allocate(bytes, &p) != Status::ok)
        return nullptr;
    std::memcpy(p, &type, sizeof type);
    if (snakehead::gc::adopt(p, static_cast<Object *>(p)) != Status::ok)
        return nullptr;
    return static_cast<Object *>(p);
}

bool all_zero(const void *p, std::size_t from, std::size_t to) noexcept
{
    const auto *b = static_cast<const unsigned char *>(p);
    for (std::size_t i = from; i < to; ++i)
        if (b[i] != 0)
            return false;
    return true;
}

struct Roots {
    std::vector<Object *> all;
};

void trace_roots(Tracer &t, void *data) noexcept
{
    for (Object *o : static_cast<Roots *>(data)->all)
        t.mark(o);
}

std::uint16_t id_of(const void *p) noexcept
{
    return detail::entry_of(p) & detail::id_mask;
}

}  // namespace

TEST(gc_side_table_names_the_heap_of_every_page)
{
    static const Type blob{0, nullptr};
    int on_the_stack = 0;
    static int in_static_storage = 0;
    CHECK_EQ(detail::entry_of(nullptr), 0);
    CHECK_EQ(detail::entry_of(&on_the_stack), 0);
    CHECK_EQ(detail::entry_of(&in_static_storage), 0);

    std::uint16_t first_id = 0;
    std::vector<const void *> seen;
    {
        Heap a, b;
        std::uint16_t id_a, id_b;
        {
            Heap::Scope scope(a);
            Object *small = make(&Plain::info, sizeof(Plain));
            Object *medium = make(&blob, 2000);        /* a cell of a medium class */
            Object *big = make(&blob, 300 * 1024);     /* a run of five pages */
            CHECK(small != nullptr && medium != nullptr && big != nullptr);
            id_a = a.state.id;
            first_id = id_a;
            CHECK(id_a >= detail::first_heap_id);
            CHECK_EQ(detail::entry_of(small), id_a);
            CHECK_EQ(detail::entry_of(medium), id_a);
            CHECK_EQ(detail::entry_of(big), id_a);
            /* the run's later pages are the heap's, and marked as holding no object's start */
            const char *inside = reinterpret_cast<const char *>(big) + 200 * 1024;
            CHECK_EQ(detail::entry_of(inside), id_a | detail::cont_bit);
            CHECK(detail::page_of(small) != detail::page_of(medium));
            CHECK_EQ(static_cast<int>(detail::page_of(medium)->kind), static_cast<int>(detail::PageKind::block));
            CHECK_EQ(static_cast<int>(detail::page_of(big)->kind), static_cast<int>(detail::PageKind::run));
            CHECK_EQ(detail::page_of(big)->run_pages, 5);
            /* zeroed past the type word */
            CHECK(all_zero(medium, sizeof(void *), 2000));
            CHECK(all_zero(big, sizeof(void *), 300 * 1024));
            seen = {small, medium, big, inside};
        }
        {
            Heap::Scope scope(b);
            Object *small = make(&Plain::info, sizeof(Plain));
            CHECK(small != nullptr);
            id_b = b.state.id;
            CHECK(id_b >= detail::first_heap_id && id_b != id_a);
            CHECK_EQ(detail::entry_of(small), id_b);
            seen.push_back(small);
        }
    }
    /* the heaps are gone: their pages are nobody's */
    for (const void *p : seen)
        CHECK_EQ(id_of(p), 0);
    /* and their ids are free again */
    Heap c;
    {
        Heap::Scope scope(c);
        CHECK(make(&Plain::info, sizeof(Plain)) != nullptr);
        CHECK(c.state.id >= detail::first_heap_id);
        CHECK(c.state.id <= first_id + 1);
    }
}

TEST(gc_large_objects_are_cells_marked_swept_and_reused)
{
    static const Type blob{0, nullptr};
    Heap heap;
    Heap::Scope scope(heap);
    Roots roots;
    CHECK(snakehead::gc::add_root_tracer(&trace_roots, &roots) == Status::ok);
    /* sizes across the medium classes, at their edges, and two runs */
    const std::size_t sizes[] = {257, 512, 1000, 1024, 1025, 1152, 1153, 2048, 2049, 4096, 4097, 16384, 16385, 70000, 200000};
    std::vector<Object *> garbage;
    for (std::size_t n : sizes) {
        Object *kept = make(&blob, n);
        Object *dropped = make(&blob, n);
        CHECK(kept != nullptr && dropped != nullptr);
        if (kept == nullptr || dropped == nullptr)
            return;
        CHECK(kept != dropped);
        std::memset(reinterpret_cast<char *>(kept) + sizeof(void *), 0x5a, n - sizeof(void *));
        std::memset(reinterpret_cast<char *>(dropped) + sizeof(void *), 0x6b, n - sizeof(void *));
        roots.all.push_back(kept);
        garbage.push_back(dropped);
    }
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK_EQ(snakehead::gc::stats().live_objects, std::size(sizes));
    /* the kept ones are intact */
    for (std::size_t i = 0; i < std::size(sizes); ++i) {
        const auto *b = reinterpret_cast<const unsigned char *>(roots.all[i]);
        bool intact = true;
        for (std::size_t k = sizeof(void *); k < sizes[i]; ++k)
            intact = intact && b[k] == 0x5a;
        CHECK(intact);
    }
    /* the next ones of the same sizes are zeroed, whatever memory they got */
    for (std::size_t n : sizes) {
        Object *again = make(&blob, n);
        CHECK(again != nullptr);
        if (again != nullptr)
            CHECK(all_zero(again, sizeof(void *), n));
    }
    /* a pointer into the middle of a run marks nothing and is no violation */
    Plain *holder = static_cast<Plain *>(make(&Plain::info, sizeof(Plain)));
    CHECK(holder != nullptr);
    if (holder == nullptr)
        return;
    holder->other = reinterpret_cast<Object *>(reinterpret_cast<char *>(roots.all[std::size(sizes) - 1]) + 100000);
    roots.all.push_back(holder);
    snakehead::gc::set_test_mode(true);
    CHECK(snakehead::gc::collect() == Status::ok);
    snakehead::gc::set_test_mode(false);
    snakehead::gc::remove_root_tracer(&trace_roots, &roots);
}

TEST(gc_many_runs_come_and_go)
{
    static const Type blob{0, nullptr};
    Heap heap;
    Heap::Scope scope(heap);
    Roots roots;
    CHECK(snakehead::gc::add_root_tracer(&trace_roots, &roots) == Status::ok);
    /* runs of growing and shrinking lengths, each dropped after the next is
     * made: released runs are split and reused, and every new one is zero */
    bool zero = true;
    for (int round = 0; round < 200; ++round) {
        const std::size_t n = 20000 + static_cast<std::size_t>((round * 7919) % 400) * 1024;
        Object *o = make(&blob, n);
        CHECK(o != nullptr);
        if (o == nullptr)
            return;
        zero = zero && all_zero(o, sizeof(void *), n);
        std::memset(reinterpret_cast<char *>(o) + sizeof(void *), 0xee, n - sizeof(void *));
        roots.all.assign(1, o);
        if (round % 10 == 9)
            CHECK(snakehead::gc::collect() == Status::ok);
    }
    CHECK(zero);
    roots.all.clear();
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK_EQ(snakehead::gc::stats().live_objects, 0);
    snakehead::gc::remove_root_tracer(&trace_roots, &roots);
}

/* The medium classes: above 4 KiB a page's cells are split evenly, so no class
 * leaves a large tail of its page unused. */
TEST(gc_medium_classes_leave_no_large_tail)
{
    static const Type blob{0, nullptr};
    Heap heap;
    Heap::Scope scope(heap);
    Roots roots;
    CHECK(snakehead::gc::add_root_tracer(&trace_roots, &roots) == Status::ok);
    for (std::size_t n = snakehead::gc::small_max + 1; n <= snakehead::gc::medium_max; n += n < 4096 ? 61 : 331) {
        Object *o = make(&blob, n);
        CHECK(o != nullptr);
        if (o == nullptr)
            return;
        roots.all.push_back(o);
        const detail::PageHeader *pg = detail::page_of(o);
        CHECK_EQ(static_cast<int>(pg->kind), static_cast<int>(detail::PageKind::block));
        CHECK(pg->cell >= n);
        /* the cell wastes under a quarter, and the page's tail under a cell and under 7% of the page */
        CHECK((pg->cell - n) * 4 < pg->cell);
        const std::size_t tail = snakehead::gc::page_size - detail::page_header - std::size_t{pg->cell} * pg->cells;
        CHECK(tail < pg->cell && tail * 100 < 7 * snakehead::gc::page_size);
    }
    Object *first_run = make(&blob, snakehead::gc::medium_max + 1);
    CHECK(first_run != nullptr && detail::page_of(first_run)->kind == detail::PageKind::run);
    snakehead::gc::remove_root_tracer(&trace_roots, &roots);
}

/* After a mass death the pages of medium cells go back to the range (once the
 * spares kept from the first sweep have gone at the second). */
TEST(gc_empty_pages_of_medium_cells_are_released)
{
    static const Type blob{0, nullptr};
    Heap heap;
    Heap::Scope scope(heap);
    Roots roots;
    CHECK(snakehead::gc::add_root_tracer(&trace_roots, &roots) == Status::ok);
    std::vector<Object *> made;
    for (int i = 0; i < 6000; ++i) {
        Object *o = make(&blob, i % 2 ? 2000 : 3000);  /* 15 MB in pages of two classes */
        CHECK(o != nullptr);
        if (o == nullptr)
            return;
        made.push_back(o);
    }
    roots.all.assign(made.begin(), made.begin() + 10);  /* ten survive */
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK(snakehead::gc::collect() == Status::ok);
    std::size_t still = 0;
    for (Object *o : made)
        still += id_of(o) != 0 ? 1 : 0;
    /* what is left is the survivors' pages: at most 10 pages of at most 62 cells */
    CHECK(still >= 10 && still <= 10 * 62);
    for (std::size_t i = 0; i < 10; ++i)
        CHECK_EQ(id_of(made[i]), heap.state.id);
    /* and the classes still work: new objects are zero, in new or kept pages */
    for (int i = 0; i < 500; ++i) {
        Object *o = make(&blob, i % 2 ? 2000 : 3000);
        CHECK(o != nullptr && all_zero(o, sizeof(void *), i % 2 ? 2000 : 3000));
    }
    snakehead::gc::remove_root_tracer(&trace_roots, &roots);
}

#if defined(__linux__)
namespace {

/* The process's memory mappings (the lines of /proc/self/maps). */
int mappings() noexcept
{
    std::FILE *f = std::fopen("/proc/self/maps", "r");
    if (f == nullptr)
        return -1;
    int lines = 0;
    for (int ch = std::fgetc(f); ch != EOF; ch = std::fgetc(f))
        lines += ch == '\n' ? 1 : 0;
    std::fclose(f);
    return lines;
}

}  // namespace

/* Runs do not take a mapping each (the kernel allows a process 65,530 by
 * default): 4000 live large objects, then half of them dropped and others of
 * other lengths made, with the count of mappings about what it was. */
TEST(gc_runs_take_no_mapping_each)
{
    static const Type blob{0, nullptr};
    Heap heap;
    Heap::Scope scope(heap);
    Roots roots;
    CHECK(snakehead::gc::add_root_tracer(&trace_roots, &roots) == Status::ok);
    roots.all.reserve(8000);
    const int before = mappings();
    CHECK(before > 0);
    for (int i = 0; i < 4000; ++i) {
        Object *o = make(&blob, 20000);
        CHECK(o != nullptr);
        roots.all.push_back(o);
    }
    const int live = mappings();
    roots.all.resize(2000);
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK(snakehead::gc::collect() == Status::ok);
    for (int i = 0; i < 1000; ++i) {
        Object *o = make(&blob, 70000 + static_cast<std::size_t>(i % 7) * 65536);
        CHECK(o != nullptr);
        roots.all.push_back(o);
    }
    const int after = mappings();
    std::printf("  report: mappings: %d before, %d with 4000 runs live, %d after half were dropped and 1000 longer ones made\n",
                before, live, after);
    CHECK(live - before < 100);
    CHECK(after - before < 100);
    snakehead::gc::remove_root_tracer(&trace_roots, &roots);
}
#endif
