// SPDX-License-Identifier: MIT
/*
 * Time-boxed collection (S2): collect_until() stops at its deadline and
 * traces at most a slice (of objects, and of references marked) between two
 * clock reads, which a test clock counts (it ticks once per read) instead of
 * timing; the uncut steps are reported apart; the barrier still holds across
 * boxes (test mode: a white node moved under a black one, which fails without
 * the barrier); overruns; the heap limit; and the settings kept in range. (The
 * pacer, which chooses a box, is the host's, and so are its tests.)
 *
 * Each test runs on a heap of its own.
 */
#include "check.hpp"

#include "snakehead/gc/gc.hpp"
#include "snakehead/gc/ref.hpp"

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <new>

using snakehead::gc::BoxReport;
using snakehead::gc::Heap;
using snakehead::gc::Object;
using snakehead::gc::Ref;
using snakehead::gc::Settings;
using snakehead::gc::Status;
using snakehead::gc::Tracer;
using snakehead::gc::Type;

namespace {

/* Objects traced so far (by the trace functions), references they marked, and
 * the most of each between two reads of the test clock. */
std::uint64_t traced = 0;
std::uint64_t traced_at_read = 0;
std::uint64_t most_between_reads = 0;
std::uint64_t marked = 0;
std::uint64_t marked_at_read = 0;
std::uint64_t most_marks_between_reads = 0;
std::int64_t ticks = 0;

/* data: the tick count it advances */
std::int64_t test_clock(void *data) noexcept
{
    const std::uint64_t since = traced - traced_at_read;
    if (since > most_between_reads)
        most_between_reads = since;
    traced_at_read = traced;
    const std::uint64_t marks = marked - marked_at_read;
    if (marks > most_marks_between_reads)
        most_marks_between_reads = marks;
    marked_at_read = marked;
    return (*static_cast<std::int64_t *>(data))++;
}

void reset_clock() noexcept
{
    traced = traced_at_read = most_between_reads = 0;
    marked = marked_at_read = most_marks_between_reads = 0;
    ticks = 0;
}

/* The test clock on the current heap. */
void use_test_clock() noexcept
{
    reset_clock();
    snakehead::gc::set_clock(&test_clock, &ticks);
}

struct Node : Object {
    static const Type info;
    Ref<Node> left;
    Ref<Node> right;
    std::uint64_t value = 0;
};

void trace_node(Object *o, Tracer &t) noexcept
{
    ++traced;
    auto *n = static_cast<Node *>(o);
    n->left.trace(t);
    n->right.trace(t);
}

const Type Node::info{sizeof(Node), &trace_node, nullptr, false, 1};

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

void trace_head(Tracer &t, void *data) noexcept
{
    t.mark(*static_cast<Node **>(data));
}

/* A chain of `count` nodes through `left`, its head into *head. Enough of them
 * (over 1 MiB) and a mark is due. */
bool make_chain(Node **head, int count) noexcept
{
    for (int i = 0; i < count; ++i) {
        Node *n = make_node(static_cast<std::uint64_t>(i));
        if (n == nullptr)
            return false;
        n->left = *head;
        *head = n;
    }
    return true;
}

constexpr int CHAIN = 40000;  /* 40000 cells of 32 bytes: over 1 MiB */

constexpr int SLOTS = 16;

void trace_slots(Tracer &t, void *data) noexcept
{
    for (int i = 0; i < SLOTS; ++i)
        t.mark(static_cast<Node **>(data)[i]);
}

}  // namespace

TEST(gc_time_box_counts_slices_between_clock_reads)
{
    Heap heap;
    Heap::Scope here(heap);
    Node *head = nullptr;
    CHECK(snakehead::gc::add_root_tracer(&trace_head, &head) == Status::ok);
    CHECK(make_chain(&head, CHAIN));
    use_test_clock();

    /* The first box (4 ticks): the root scan, then at most 3 slices; work left. */
    BoxReport first;
    CHECK(snakehead::gc::collect_until(snakehead::gc::now_ns() + 4, &first) == Status::ok);
    CHECK(first.started_mark);
    CHECK(!first.finished_mark);
    CHECK(!first.idle);
    CHECK(first.used_ns >= first.box_ns);
    CHECK(first.slices <= 3);
    CHECK(first.objects_traced <= 3 * 256);
    CHECK(snakehead::gc::marking());

    /* Boxes until the collection is done. */
    std::uint64_t objects = first.objects_traced;
    std::uint64_t pages = first.pages_swept;
    int calls = 1;
    bool finished = false;
    bool idle = false;
    std::uint32_t most = first.most_in_slice;
    while (!idle && calls < 100000) {
        BoxReport rep;
        CHECK(snakehead::gc::collect_until(snakehead::gc::now_ns() + 4, &rep) == Status::ok);
        CHECK(rep.slices <= 4);
        CHECK(!rep.started_mark);
        objects += rep.objects_traced;
        pages += rep.pages_swept;
        if (rep.most_in_slice > most)
            most = rep.most_in_slice;
        finished = finished || rep.finished_mark;
        idle = rep.idle;
        ++calls;
    }
    CHECK(finished);
    CHECK(idle);
    /* no slice traced more than its share between two clock reads */
    CHECK(most_between_reads <= 256);
    CHECK(most <= 256);
    CHECK(pages > 0);
    /* every live object traced once, in the slices */
    CHECK_EQ(objects, CHAIN);
    CHECK_EQ(traced, CHAIN);
    CHECK(calls > CHAIN / (4 * 256));
    const snakehead::gc::Stats st = snakehead::gc::stats();
    CHECK_EQ(st.collections, 1);
    CHECK_EQ(st.live_objects, CHAIN);
    CHECK_EQ(pages, st.pages);

    /* nothing due: a box does nothing */
    BoxReport none;
    CHECK(snakehead::gc::collect_until(snakehead::gc::now_ns() + 4, &none) == Status::ok);
    CHECK(none.idle);
    CHECK_EQ(none.slices, 0);
    snakehead::gc::set_clock(nullptr);
    snakehead::gc::remove_root_tracer(&trace_head, &head);
}

TEST(gc_time_box_smaller_slices)
{
    Heap heap;
    Heap::Scope here(heap);
    Settings cfg;
    cfg.slice_objects = 10;
    cfg.slice_pages = 1;
    snakehead::gc::set_settings(cfg);
    Node *head = nullptr;
    CHECK(snakehead::gc::add_root_tracer(&trace_head, &head) == Status::ok);
    CHECK(make_chain(&head, CHAIN));
    use_test_clock();
    std::uint32_t most = 0;
    for (int calls = 0; calls < 100000; ++calls) {
        BoxReport rep;
        CHECK(snakehead::gc::collect_until(snakehead::gc::now_ns() + 8, &rep) == Status::ok);
        if (rep.most_in_slice > most)
            most = rep.most_in_slice;
        if (rep.idle)
            break;
    }
    CHECK(most_between_reads <= 10);
    CHECK(most <= 10);
    CHECK_EQ(snakehead::gc::stats().live_objects, CHAIN);
    snakehead::gc::set_clock(nullptr);
    snakehead::gc::remove_root_tracer(&trace_head, &head);
}

TEST(gc_time_box_reports_the_uncut_steps)
{
    Heap heap;
    Heap::Scope here(heap);
    Node *head = nullptr;
    CHECK(snakehead::gc::add_root_tracer(&trace_head, &head) == Status::ok);
    CHECK(make_chain(&head, CHAIN));
    /* the steady clock, and a box long enough for the whole collection */
    BoxReport rep;
    CHECK(snakehead::gc::collect_until(snakehead::gc::now_ns() + 10'000'000'000LL, &rep) == Status::ok);
    CHECK(rep.started_mark);
    CHECK(rep.finished_mark);
    CHECK(rep.idle);
    CHECK(rep.start_mark_ns >= 0);
    CHECK(rep.finish_mark_ns >= 0);
    CHECK(rep.sweep_start_ns >= 0);
    CHECK(rep.longest_slice_ns >= 0);
    CHECK(rep.used_ns >= rep.start_mark_ns + rep.finish_mark_ns + rep.sweep_start_ns);
    CHECK(rep.used_ns >= rep.longest_slice_ns);
    CHECK(rep.used_ns < rep.box_ns);
    CHECK_EQ(rep.objects_traced, CHAIN);
    CHECK(rep.slices >= CHAIN / 256);
    CHECK_EQ(snakehead::gc::stats().collections, 1);
    CHECK_EQ(snakehead::gc::stats().live_objects, CHAIN);
    snakehead::gc::remove_root_tracer(&trace_head, &head);
}

/* collect_within(): its own finer slices, whatever the settings say, which are the heap's again
 * after it; a step ends within its time by the clock but for one slice or one uncut step; nothing
 * is lost; and the next step is soon while there is work and far off when there is none. */
TEST(gc_time_box_of_a_step)
{
    Heap heap;
    Heap::Scope here(heap);
    Settings cfg;
    cfg.slice_objects = 5000;
    snakehead::gc::set_settings(cfg);
    Node *head = nullptr;
    CHECK(snakehead::gc::add_root_tracer(&trace_head, &head) == Status::ok);
    CHECK(make_chain(&head, CHAIN));
    use_test_clock();
    int steps = 0;
    bool started = false;
    std::int64_t longest = 0;
    for (; steps < 100000; ++steps) {
        const std::int64_t before = ticks;
        CHECK(snakehead::gc::collect_within(8) == Status::ok);
        if (ticks - before > longest)
            longest = ticks - before;
        const bool busy = snakehead::gc::marking() || snakehead::gc::sweeping();
        started = started || busy;
        const std::uint64_t to_next = snakehead::gc::detail::current->state.due_at - snakehead::gc::detail::allocated(snakehead::gc::detail::current->state);
        CHECK(busy ? to_next <= 16 * 1024 : to_next >= 1024 * 1024);
        if (started && !busy)
            break;
    }
    CHECK(started);
    CHECK(steps > CHAIN / 64 / 8);
    CHECK(longest <= 16);
    CHECK(most_between_reads <= 64);
    CHECK_EQ(snakehead::gc::settings().slice_objects, 5000);
    CHECK_EQ(snakehead::gc::stats().live_objects, CHAIN);
    CHECK_EQ(snakehead::gc::stats().collections, 1);
    snakehead::gc::set_unrooted_frames(1);
    CHECK(snakehead::gc::collect_within(1'000'000) == Status::not_idle);
    snakehead::gc::set_unrooted_frames(0);
    snakehead::gc::set_clock(nullptr);
    snakehead::gc::remove_root_tracer(&trace_head, &head);
}

TEST(gc_time_box_runs_only_at_an_idle_point)
{
    Heap heap;
    Heap::Scope here(heap);
    snakehead::gc::set_unrooted_frames(1);
    BoxReport rep;
    rep.slices = 7;
    CHECK(snakehead::gc::collect_until(snakehead::gc::now_ns() + 1'000'000, &rep) == Status::not_idle);
    CHECK_EQ(rep.slices, 0);
    snakehead::gc::set_unrooted_frames(0);
}

/* A white node moved under a black one between boxes, its old path cut: only
 * the barrier keeps it, and test mode's stop-the-world check says mark_missed
 * without one. */
TEST(gc_time_box_keeps_what_the_barrier_shades)
{
    Heap heap;
    Heap::Scope here(heap);
    constexpr int N = 2000;
    static Node *nodes[N];
    Node *head = nullptr;
    for (int i = N - 1; i >= 0; --i) {
        nodes[i] = make_node(static_cast<std::uint64_t>(i));
        CHECK(nodes[i] != nullptr);
        if (nodes[i] == nullptr)
            return;
        nodes[i]->left = head;
        head = nodes[i];
    }
    CHECK(snakehead::gc::add_root_tracer(&trace_head, &head) == Status::ok);
    snakehead::gc::set_test_mode(true);
    Settings cfg;
    cfg.slice_objects = 3;
    snakehead::gc::set_settings(cfg);
    use_test_clock();
    int bad = 0;
    BoxReport rep;
    /* a few boxes: the head traced (black), the tail not yet */
    for (int k = 0; k < 4; ++k)
        if (snakehead::gc::collect_until(snakehead::gc::now_ns() + 5, &rep) != Status::ok)
            ++bad;
    CHECK(snakehead::gc::marking());
    nodes[0]->right = nodes[N - 10];  /* into a black holder: only the barrier shades it */
    nodes[N - 11]->left = nullptr;    /* its old path cut */
    /* to the mark's end (test mode then starts the next mark at once) */
    Status last = Status::ok;
    bool finished = false;
    for (int k = 0; k < 100000 && !finished; ++k) {
        last = snakehead::gc::collect_until(snakehead::gc::now_ns() + 5, &rep);
        finished = rep.finished_mark;
        if (last != Status::ok) {
            ++bad;
            break;
        }
    }
    CHECK(finished);
    CHECK_EQ(bad, 0);
    CHECK_EQ(static_cast<int>(last), static_cast<int>(Status::ok));
    CHECK_EQ(snakehead::gc::stats().collections, 1);
    snakehead::gc::set_clock(nullptr);
    snakehead::gc::remove_root_tracer(&trace_head, &head);
    snakehead::gc::set_test_mode(false);
}

/* Test mode across many boxes: nodes moved through the barrier between boxes,
 * every finished mark checked against a stop-the-world one. */
TEST(gc_time_box_churns_in_test_mode)
{
    Heap heap;
    Heap::Scope here(heap);
    snakehead::gc::set_test_mode(true);
    Settings cfg;
    cfg.slice_objects = 3;
    cfg.slice_pages = 1;
    snakehead::gc::set_settings(cfg);
    Node *slots[SLOTS] = {};
    CHECK(snakehead::gc::add_root_tracer(&trace_slots, slots) == Status::ok);
    use_test_clock();
    int bad = 0, finished = 0;
    for (int round = 0; round < 3000; ++round) {
        Node *keep = make_node(static_cast<std::uint64_t>(round));
        Node *junk = make_node(0);
        CHECK(keep != nullptr && junk != nullptr);
        if (keep == nullptr || junk == nullptr)
            break;
        junk->left = keep;
        const int i = round % SLOTS;
        Node *other = slots[(i * 5 + 1) % SLOTS];
        if (other != nullptr) {
            keep->left = other->left;  /* moved away from a node the mark may have passed */
            other->left = nullptr;
            other->right = keep;
        }
        slots[i] = keep;
        BoxReport rep;
        if (snakehead::gc::collect_until(snakehead::gc::now_ns() + 5, &rep) != Status::ok)
            ++bad;
        finished += rep.finished_mark ? 1 : 0;
    }
    CHECK_EQ(bad, 0);
    CHECK(finished >= 3);
    snakehead::gc::set_clock(nullptr);
    snakehead::gc::remove_root_tracer(&trace_slots, slots);
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK_EQ(snakehead::gc::stats().live_objects, 0);
    snakehead::gc::set_test_mode(false);
}

/* When a mark is due (SNAKEHEAD_GC_PACE not set): after twice what is live; of a heap with little in it, after 1 MiB,
 * or 8 MiB in the program's own heap, which waits longer while it is small. */
TEST(gc_mark_is_due_at_twice_what_is_live)
{
    const auto until_due = [] {
        for (int i = 0; i < 10000 && snakehead::gc::step_due(); ++i)   /* (the sweep's rest, and the next mark planned) */
            if (snakehead::gc::collect_step() != Status::ok)
                return std::uint64_t{0};
        const std::uint64_t before = snakehead::gc::allocated_bytes();
        while (!snakehead::gc::step_due())
            if (make_node(0) == nullptr)
                return std::uint64_t{0};
        return snakehead::gc::allocated_bytes() - before;
    };
    const auto near = [](std::uint64_t got, std::uint64_t want) { return got + 4096 >= want && got <= want + 4096; };
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK(near(until_due(), std::max<std::uint64_t>(8 << 20, 2 * snakehead::gc::stats().live_bytes)));
    CHECK(snakehead::gc::collect() == Status::ok);
    /* (the program's own heap, with little live: eight times that, up to 64 MiB; then twice) */
    for (const int chains : {3, 9, 30}) {
        Node *few = nullptr;
        CHECK(snakehead::gc::add_root_tracer(&trace_head, &few) == Status::ok);
        CHECK(make_chain(&few, chains * CHAIN));
        CHECK(snakehead::gc::collect() == Status::ok);
        const std::uint64_t held = snakehead::gc::stats().live_bytes;
        CHECK(near(until_due(), std::max(2 * held, std::min<std::uint64_t>(8 * held, 64 << 20))));
        snakehead::gc::remove_root_tracer(&trace_head, &few);
        CHECK(snakehead::gc::collect() == Status::ok);
    }
    Heap heap;
    Heap::Scope here(heap);
    CHECK(near(until_due(), 1 << 20));
    Node *kept = nullptr;
    CHECK(snakehead::gc::add_root_tracer(&trace_head, &kept) == Status::ok);
    CHECK(make_chain(&kept, 3 * CHAIN));
    CHECK(snakehead::gc::collect() == Status::ok);
    const std::uint64_t live = snakehead::gc::stats().live_bytes;
    CHECK(live >= 2 * 1024 * 1024);
    CHECK(near(until_due(), 2 * live));
    snakehead::gc::remove_root_tracer(&trace_head, &kept);
}

namespace {

struct Large : Object {
    static const Type info;
    char bytes[200'000];
};
const Type Large::info{sizeof(Large), nullptr, nullptr, false, 9};

bool make_large() noexcept
{
    void *p = nullptr;
    if (snakehead::gc::allocate(sizeof(Large), &p) != Status::ok)
        return false;
    const Type *type = &Large::info;
    std::memcpy(p, &type, sizeof type);
    return snakehead::gc::adopt(p, static_cast<Object *>(p)) == Status::ok;
}

}  // namespace

/* A host that takes steps while the heap is over its limit comes to an end, whatever the limit: also below the
 * three times what is live at which a mark starts by itself, and with freed large objects kept as spares. */
TEST(gc_steps_bring_the_heap_under_its_limit)
{
    for (const int chain : {0, 3 * CHAIN})
        for (const double limit : {1.0, 1.5, 2.5, 3.0, 4.0})
            for (const bool large : {false, true}) {
                Heap heap;
                Heap::Scope here(heap);
                Settings cfg = snakehead::gc::settings();
                cfg.heap_limit = limit;
                snakehead::gc::set_settings(cfg);
                Node *kept = nullptr;
                CHECK(snakehead::gc::add_root_tracer(&trace_head, &kept) == Status::ok);
                CHECK(make_chain(&kept, chain));
                for (int round = 0; round < 4; ++round) {
                    while (!snakehead::gc::over_heap_limit()) {
                        CHECK(make_node(0) != nullptr);
                        CHECK(!large || make_large());
                    }
                    int steps = 0;
                    while (snakehead::gc::over_heap_limit() && steps < 1'000'000) {
                        CHECK(snakehead::gc::collect_step() == Status::ok);
                        ++steps;
                    }
                    CHECK(steps < 1'000'000);
                }
                snakehead::gc::remove_root_tracer(&trace_head, &kept);
            }
}

/* Over heap_limit times what is live (at least 1 MiB): over_heap_limit(), and
 * heap_pressure() above 1, until a collection. */
TEST(gc_heap_limit_and_pressure)
{
    Heap heap;
    Heap::Scope here(heap);
    Settings cfg = snakehead::gc::settings();
    CHECK_EQ(cfg.heap_limit, 4);
    CHECK(!snakehead::gc::over_heap_limit());
    CHECK(snakehead::gc::heap_pressure() < 1.0);
    /* 4.5 MiB of garbage, never collected: over 4 x 1 MiB (the least live) */
    for (std::size_t i = 0; i < 9 * 512 * 1024 / sizeof(Node); ++i)
        CHECK(make_node(0) != nullptr);
    CHECK(snakehead::gc::over_heap_limit());
    CHECK(snakehead::gc::heap_pressure() > 1.0);
    /* a higher limit: not over it */
    cfg.heap_limit = 10.0;
    snakehead::gc::set_settings(cfg);
    CHECK(!snakehead::gc::over_heap_limit());
    cfg.heap_limit = 3.0;
    snakehead::gc::set_settings(cfg);
    CHECK(snakehead::gc::over_heap_limit());
    /* collected: under the limit again */
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK(!snakehead::gc::over_heap_limit());
    CHECK(snakehead::gc::heap_pressure() < 1.0);
    CHECK_EQ(snakehead::gc::stats().live_objects, 0);
}

/* collect_step() (paced by allocation) still runs beside the boxes. */
TEST(gc_time_box_and_collect_step_share_a_collection)
{
    Heap heap;
    Heap::Scope here(heap);
    Node *head = nullptr;
    CHECK(snakehead::gc::add_root_tracer(&trace_head, &head) == Status::ok);
    CHECK(make_chain(&head, CHAIN));
    use_test_clock();
    BoxReport rep;
    CHECK(snakehead::gc::collect_until(snakehead::gc::now_ns() + 3, &rep) == Status::ok);
    CHECK(rep.started_mark);
    CHECK(snakehead::gc::marking());
    for (int i = 0; i < 10000 && (snakehead::gc::marking() || snakehead::gc::sweeping()); ++i)
        CHECK(snakehead::gc::collect_step() == Status::ok);
    CHECK(!snakehead::gc::marking());
    CHECK(!snakehead::gc::sweeping());
    CHECK_EQ(snakehead::gc::stats().collections, 1);
    CHECK_EQ(snakehead::gc::stats().live_objects, CHAIN);
    snakehead::gc::set_clock(nullptr);
    snakehead::gc::remove_root_tracer(&trace_head, &head);
}

namespace {

/* A wide node: WIDE references, all to one shared leaf, so that tracing it is
 * WIDE marks and a single grey object. */
constexpr int WIDE = 100;

struct Wide : Object {
    static const Type info;
    Ref<Wide> next;
    Ref<Node> refs[WIDE];
};

void trace_wide(Object *o, Tracer &t) noexcept
{
    ++traced;
    auto *w = static_cast<Wide *>(o);
    w->next.trace(t);
    for (Ref<Node> &r : w->refs)
        r.trace(t);
    marked += WIDE + 1;
}

const Type Wide::info{sizeof(Wide), &trace_wide, nullptr, false, 2};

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

void trace_wide_head(Tracer &t, void *data) noexcept
{
    t.mark(*static_cast<Wide **>(data));
}

/* A clock that moves `step` per read, from `now`. */
struct Jumping {
    std::int64_t now = 0;
    std::int64_t step = 1;
};

std::int64_t jumping_clock(void *data) noexcept
{
    auto *j = static_cast<Jumping *>(data);
    const std::int64_t t = j->now;
    j->now += j->step;
    return t;
}

}  // namespace

/* A slice ends on the references marked too, not only on the objects traced:
 * objects with many references end it sooner (checked between objects). */
TEST(gc_time_box_counts_references_marked)
{
    Heap heap;
    Heap::Scope here(heap);
    Node *leaf = make_node(0);
    CHECK(leaf != nullptr);
    Wide *head = nullptr;
    constexpr int COUNT = 1500;  /* 1500 large objects of 816 bytes: a mark is due */
    for (int i = 0; i < COUNT; ++i) {
        Wide *w = make_wide();
        CHECK(w != nullptr);
        if (w == nullptr)
            return;
        w->next = head;
        for (Ref<Node> &r : w->refs)
            r = leaf;
        head = w;
    }
    CHECK(snakehead::gc::add_root_tracer(&trace_wide_head, &head) == Status::ok);
    use_test_clock();
    std::uint64_t most_marks = 0, marks = 0;
    std::uint32_t most = 0;
    bool finished = false;
    for (int calls = 0; calls < 100000; ++calls) {
        BoxReport rep;
        CHECK(snakehead::gc::collect_until(snakehead::gc::now_ns() + 4, &rep) == Status::ok);
        most_marks = rep.most_marks_in_slice > most_marks ? rep.most_marks_in_slice : most_marks;
        most = rep.most_in_slice > most ? rep.most_in_slice : most;
        marks += rep.references_marked;
        finished = finished || rep.finished_mark;
        if (finished && rep.idle)
            break;
    }
    CHECK(finished);
    const std::uint64_t one_object = WIDE + 1;
    /* past 1024 marks only by the one object traced last */
    CHECK(most_marks_between_reads < 1024 + one_object);
    CHECK(most_marks < 1024 + one_object);
    CHECK(most_marks >= 1024);
    /* so a slice traced about 11 wide nodes, not 256 */
    CHECK(most <= 1024 / one_object + 2);
    CHECK_EQ(marks, COUNT * one_object - 1);  /* (-1: the first one's `next`; a null one, the leaf's two too, is no mark) */
    CHECK_EQ(snakehead::gc::stats().live_objects, COUNT + 1);
    snakehead::gc::set_clock(nullptr);
    snakehead::gc::remove_root_tracer(&trace_wide_head, &head);
}

/* A box that runs past its end by more than the margin is an overrun. */
TEST(gc_time_box_counts_overruns)
{
    Heap heap;
    Heap::Scope here(heap);
    Node *head = nullptr;
    CHECK(snakehead::gc::add_root_tracer(&trace_head, &head) == Status::ok);
    CHECK(make_chain(&head, CHAIN));
    Jumping clock;
    clock.step = 10;
    snakehead::gc::set_clock(&jumping_clock, &clock);
    Settings cfg;
    cfg.overrun_margin_ns = 4;
    snakehead::gc::set_settings(cfg);
    /* each read moves 10: a box of 5 ends 5 past its end, more than the margin */
    BoxReport rep;
    CHECK(snakehead::gc::collect_until(snakehead::gc::now_ns() + 15, &rep) == Status::ok);
    CHECK_EQ(rep.box_ns, 5);
    CHECK_EQ(rep.used_ns, 10);
    CHECK(rep.overrun);
    /* inside the margin: none */
    cfg.overrun_margin_ns = 5;
    snakehead::gc::set_settings(cfg);
    CHECK(snakehead::gc::collect_until(snakehead::gc::now_ns() + 15, &rep) == Status::ok);
    CHECK(!rep.overrun);
    /* a deadline already past: nothing done, no overrun */
    CHECK(snakehead::gc::collect_until(snakehead::gc::now_ns() - 1'000'000, &rep) == Status::ok);
    CHECK_EQ(rep.used_ns, 0);
    CHECK(!rep.overrun);
    snakehead::gc::set_clock(nullptr);
    snakehead::gc::remove_root_tracer(&trace_head, &head);
}

TEST(gc_settings_are_kept_in_range)
{
    Heap heap;
    Heap::Scope here(heap);
    Settings cfg;
    cfg.slice_objects = 0;
    cfg.slice_marks = 0;
    cfg.slice_pages = 0;
    cfg.heap_limit = 0.5;
    cfg.overrun_margin_ns = -1;
    snakehead::gc::set_settings(cfg);
    Settings got = snakehead::gc::settings();
    CHECK_EQ(got.slice_objects, 1);
    CHECK_EQ(got.slice_marks, 1);
    CHECK_EQ(got.slice_pages, 1);
    CHECK(got.heap_limit == 1.0);
    CHECK_EQ(got.overrun_margin_ns, 0);
    /* NaN takes the safe end */
    volatile double zero = 0.0;
    cfg.heap_limit = zero / zero;
    snakehead::gc::set_settings(cfg);
    got = snakehead::gc::settings();
    CHECK(got.heap_limit == 1.0);
}
