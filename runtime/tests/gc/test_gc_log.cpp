// SPDX-License-Identifier: MIT
/*
 * The write barrier's log (snakehead/gc/gc.hpp, "the write barrier"): while a
 * mark is under way a store and a new object are recorded, not marked, and the
 * collector's steps mark them. What must hold whatever the order of stores and
 * steps: nothing a store or adopt() recorded is lost, no mark ends with an entry
 * unmarked, the log stays within its limit (a store past it marks a chunk at
 * once), and a heap may go with entries left.
 *
 * Each test runs on a heap of its own, in test mode: a step marks one entry or
 * traces one object, and every mark is checked against a stop-the-world one
 * before its sweep (mark_missed), so a lost entry fails the test even when the
 * check's own mark then keeps the object.
 */
#include "check.hpp"

#include "snakehead/gc/gc.hpp"
#include "snakehead/gc/ref.hpp"

#include <cstddef>
#include <cstdint>
#include <cstring>
#include <new>
#include <type_traits>

using snakehead::gc::BoxReport;
using snakehead::gc::Heap;
using snakehead::gc::LogStats;
using snakehead::gc::Object;
using snakehead::gc::Ref;
using snakehead::gc::Settings;
using snakehead::gc::Status;
using snakehead::gc::Tracer;
using snakehead::gc::Type;

namespace {

constexpr std::uint64_t MAGIC = 0x10660fa57ULL;

int finalized = 0;

void count_finalized(Object *) noexcept
{
    ++finalized;
}

/* A node: two references stored through the barrier, two stored without it
 * (the test then calls shade() itself, or leaves the store to the log's entry
 * for a new object). */
struct Node : Object {
    static const Type info;
    Ref<Node> left;
    Ref<Node> right;
    Object *raw = nullptr;
    Object *raw2 = nullptr;
    std::uint64_t magic = MAGIC;
    std::uint64_t seen = 0;
};

void trace_node(Object *o, Tracer &t) noexcept
{
    auto *n = static_cast<Node *>(o);
    n->left.trace(t);
    n->right.trace(t);
    t.mark(n->raw);
    t.mark(n->raw2);
}

const Type Node::info{sizeof(Node), &trace_node, &count_finalized, false, 1};

/* A large object (a cell of a medium class). */
struct Big : Object {
    static const Type info;
    std::uint64_t magic = MAGIC;
    unsigned char bytes[2600] = {};
};

const Type Big::info{sizeof(Big), nullptr, &count_finalized, false, 2};

/* A type with virtual functions: its header follows the vtable pointer. */
struct Virt : Object {
    static const Type info;
    std::uint64_t magic = MAGIC;
    virtual ~Virt() = default;
    virtual std::uint64_t check() const noexcept { return magic; }
};

const Type Virt::info{sizeof(Virt), nullptr, &count_finalized, false, 3};

/* A table of nodes (a run of pages of its own), its slots stored without the barrier. */
constexpr int SLOTS = 10000;

struct Table : Object {
    static const Type info;
    Node *slots[SLOTS] = {};
};

void trace_table(Object *o, Tracer &t) noexcept
{
    auto *table = static_cast<Table *>(o);
    for (int i = 0; i < SLOTS; ++i)
        t.mark(table->slots[i]);
}

const Type Table::info{sizeof(Table), &trace_table, nullptr, false, 4};

/* T() on the heap, as a binding's make<T> does it. Null: no memory, or a bad layout. */
template <class T>
T *make() noexcept
{
    void *p = nullptr;
    if (snakehead::gc::allocate(sizeof(T), &p) != Status::ok)
        return nullptr;
    constexpr std::size_t offset = std::is_polymorphic_v<T> ? sizeof(void *) : 0;
    const Type *type = &T::info;
    auto *header = reinterpret_cast<Object *>(static_cast<char *>(p) + offset);
    std::memcpy(static_cast<void *>(header), &type, sizeof type);
    if (snakehead::gc::adopt(p, header) != Status::ok)
        return nullptr;
    const Type *outer = snakehead::gc::constructing();
    snakehead::gc::set_constructing(type);
    T *o = ::new (p) T();
    snakehead::gc::set_constructing(outer);
    return o;
}

/* The roots of a test: the last one is the first object a mark traces. */
struct Roots {
    Object *held[4] = {};
};

void trace_roots(Tracer &t, void *data) noexcept
{
    for (Object *o : static_cast<Roots *>(data)->held)
        t.mark(o);
}

/* Steps until the mark under way has ended. Returns what the last step said
 * (mark_missed: the mark lost an object). */
Status finish_mark() noexcept
{
    Status last = Status::ok;
    for (int i = 0; i < 10000000 && snakehead::gc::marking(); ++i) {
        last = snakehead::gc::collect_step();
        if (last != Status::ok)
            break;
    }
    return last;
}

/* The rest of the sweep under way (test mode: a page a step). */
void finish_sweep() noexcept
{
    for (int i = 0; i < 10000000 && snakehead::gc::sweeping(); ++i)
        CHECK(snakehead::gc::collect_step() == Status::ok);
}

std::int64_t ticks = 0;

std::int64_t tick_clock(void *) noexcept
{
    return ticks++;
}

}  // namespace

/* A store into a holder the mark has passed is an entry of the log, and the
 * next steps mark it: small, large and shifted objects alike. A value stored
 * twice in a row is one entry; null is none. */
TEST(gc_log_keeps_what_is_stored_during_a_mark)
{
    Heap heap;
    Heap::Scope here(heap);
    Roots roots;
    CHECK(snakehead::gc::add_root_tracer(&trace_roots, &roots) == Status::ok);
    snakehead::gc::set_test_mode(true);
    finalized = 0;
    Node *a = make<Node>();
    Node *b = make<Node>();
    Node *c = make<Node>();
    Big *big = make<Big>();
    Virt *virt = make<Virt>();
    CHECK(a != nullptr && b != nullptr && c != nullptr && big != nullptr && virt != nullptr);
    if (a == nullptr || b == nullptr || c == nullptr || big == nullptr || virt == nullptr)
        return;
    roots.held[0] = a;
    a->left = b;
    b->left = c;
    b->raw = big;
    b->raw2 = virt;
    CHECK_EQ(snakehead::gc::log_stats().entries, 0);  /* no mark under way: nothing is logged */
    /* the mark starts and traces a: a is black, b grey, the rest white */
    CHECK(snakehead::gc::collect_step() == Status::ok);
    CHECK(snakehead::gc::marking());
    const LogStats before = snakehead::gc::log_stats();
    CHECK_EQ(before.entries, 0);
    /* everything under b moves under a, and b lets go of it */
    a->right = c;
    CHECK_EQ(snakehead::gc::log_stats().entries, 1);
    a->right = c;                    /* the value just logged: no second entry */
    snakehead::gc::shade(nullptr);          /* null: none */
    CHECK_EQ(snakehead::gc::log_stats().entries, 1);
    a->raw = big;
    snakehead::gc::shade(big);
    a->raw2 = virt;
    snakehead::gc::shade(virt);
    CHECK_EQ(snakehead::gc::log_stats().entries, 3);
    snakehead::gc::shade(c);                /* a repeat further back is an entry again */
    CHECK_EQ(snakehead::gc::log_stats().entries, 4);
    b->left = nullptr;
    b->raw = nullptr;
    b->raw2 = nullptr;
    /* a step marks one entry */
    CHECK(snakehead::gc::collect_step() == Status::ok);
    CHECK_EQ(snakehead::gc::log_stats().entries, 3);
    CHECK(snakehead::gc::marking());
    CHECK_EQ(static_cast<int>(finish_mark()), static_cast<int>(Status::ok));
    const LogStats after = snakehead::gc::log_stats();
    CHECK_EQ(after.entries, 0);
    CHECK_EQ(after.marked - before.marked, 4);
    CHECK_EQ(after.overflows, 0);
    finish_sweep();
    CHECK_EQ(finalized, 0);
    CHECK(c->magic == MAGIC && big->magic == MAGIC && virt->check() == MAGIC);
    /* and they go once nothing holds them */
    roots.held[0] = nullptr;
    snakehead::gc::set_test_mode(false);
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK_EQ(finalized, 5);
    snakehead::gc::remove_root_tracer(&trace_roots, &roots);
}

/* An object made during a mark is an entry too: it is kept through that mark,
 * also when only a holder the mark has passed refers to it, by a store without
 * the barrier; unreferenced, it goes at the next mark. Storing it at once adds
 * no second entry. */
TEST(gc_log_keeps_what_is_made_during_a_mark)
{
    Heap heap;
    Heap::Scope here(heap);
    Roots roots;
    CHECK(snakehead::gc::add_root_tracer(&trace_roots, &roots) == Status::ok);
    snakehead::gc::set_test_mode(true);
    finalized = 0;
    Node *a = make<Node>();
    Node *b = make<Node>();
    CHECK(a != nullptr && b != nullptr);
    if (a == nullptr || b == nullptr)
        return;
    roots.held[0] = a;
    a->left = b;
    CHECK(snakehead::gc::collect_step() == Status::ok);  /* a traced */
    CHECK(snakehead::gc::marking());
    Node *young = make<Node>();
    CHECK_EQ(snakehead::gc::log_stats().entries, 1);
    Node *stored = make<Node>();
    a->right = stored;  /* the object just made: its entry is there */
    CHECK_EQ(snakehead::gc::log_stats().entries, 2);
    Node *floating = make<Node>();
    Big *big = make<Big>();
    CHECK(young != nullptr && stored != nullptr && floating != nullptr && big != nullptr);
    if (young == nullptr || stored == nullptr || floating == nullptr || big == nullptr)
        return;
    CHECK_EQ(snakehead::gc::log_stats().entries, 4);
    a->raw = young;     /* no barrier: a new object needs none */
    young->raw = big;
    CHECK_EQ(static_cast<int>(finish_mark()), static_cast<int>(Status::ok));
    CHECK_EQ(snakehead::gc::log_stats().entries, 0);
    finish_sweep();
    CHECK_EQ(finalized, 0);  /* (the unreferenced one floats through the mark it was made in) */
    CHECK(young->magic == MAGIC && stored->magic == MAGIC && big->magic == MAGIC);
    CHECK(floating->magic == MAGIC);
    CHECK(snakehead::gc::collect_step() == Status::ok);  /* the next mark */
    CHECK_EQ(static_cast<int>(finish_mark()), static_cast<int>(Status::ok));
    finish_sweep();
    CHECK_EQ(finalized, 1);
    CHECK(young->magic == MAGIC && stored->magic == MAGIC && big->magic == MAGIC);
    roots.held[0] = nullptr;
    snakehead::gc::set_test_mode(false);
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK_EQ(finalized, 6);
    snakehead::gc::remove_root_tracer(&trace_roots, &roots);
}

/* A collection that finishes the mark at once (collect()) marks the entries
 * left in the log first. */
TEST(gc_log_is_marked_before_a_whole_collection_ends_the_mark)
{
    Heap heap;
    Heap::Scope here(heap);
    Roots roots;
    CHECK(snakehead::gc::add_root_tracer(&trace_roots, &roots) == Status::ok);
    snakehead::gc::set_test_mode(true);
    finalized = 0;
    Node *a = make<Node>();
    Node *b = make<Node>();
    Node *c = make<Node>();
    Node *d = make<Node>();
    CHECK(a != nullptr && b != nullptr && c != nullptr && d != nullptr);
    if (a == nullptr || b == nullptr || c == nullptr || d == nullptr)
        return;
    roots.held[0] = a;
    a->left = b;
    b->left = c;
    c->left = d;
    CHECK(snakehead::gc::collect_step() == Status::ok);  /* a traced */
    CHECK(snakehead::gc::marking());
    a->right = c;
    b->left = nullptr;
    Node *young = make<Node>();
    CHECK(young != nullptr);
    a->raw = young;
    CHECK_EQ(snakehead::gc::log_stats().entries, 2);
    CHECK_EQ(static_cast<int>(snakehead::gc::collect()), static_cast<int>(Status::ok));
    CHECK(!snakehead::gc::marking());
    CHECK_EQ(snakehead::gc::log_stats().entries, 0);
    CHECK_EQ(finalized, 0);
    CHECK(c->magic == MAGIC && d->magic == MAGIC && young != nullptr && young->magic == MAGIC);
    roots.held[0] = nullptr;
    snakehead::gc::set_test_mode(false);
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK_EQ(finalized, 5);
    snakehead::gc::remove_root_tracer(&trace_roots, &roots);
}

/* With nothing grey left but an entry in the log, the mark is not over: the
 * next step marks the entry and traces what it reaches. */
TEST(gc_log_holds_the_mark_open)
{
    Heap heap;
    Heap::Scope here(heap);
    Roots roots;
    CHECK(snakehead::gc::add_root_tracer(&trace_roots, &roots) == Status::ok);
    snakehead::gc::set_test_mode(true);
    ticks = 0;
    snakehead::gc::set_clock(&tick_clock);
    finalized = 0;
    Node *a = make<Node>();
    Node *b = make<Node>();
    Node *c = make<Node>();
    Node *d = make<Node>();
    CHECK(a != nullptr && b != nullptr && c != nullptr && d != nullptr);
    if (a == nullptr || b == nullptr || c == nullptr || d == nullptr)
        return;
    /* one root, a, with nothing under it; c (with d under it) is held by b, which nothing holds */
    roots.held[0] = a;
    b->left = c;
    c->left = d;
    BoxReport rep;
    /* a box of the root scan and one slice (the clock ticks once per read): a traced, nothing grey left */
    CHECK(snakehead::gc::collect_until(snakehead::gc::now_ns() + 3, &rep) == Status::ok);
    CHECK(rep.started_mark && !rep.finished_mark);
    CHECK_EQ(rep.objects_traced, 1);
    CHECK(snakehead::gc::marking());
    a->left = c;  /* logged */
    CHECK_EQ(snakehead::gc::log_stats().entries, 1);
    /* a box of one slice: the entry marked, so the mark does not end here */
    CHECK(snakehead::gc::collect_until(snakehead::gc::now_ns() + 2, &rep) == Status::ok);
    CHECK_EQ(rep.log_marked, 1);
    CHECK(!rep.finished_mark);
    CHECK(snakehead::gc::marking());
    Status last = Status::ok;
    for (int k = 0; k < 1000 && !rep.finished_mark && last == Status::ok; ++k)
        last = snakehead::gc::collect_until(snakehead::gc::now_ns() + 2, &rep);
    CHECK(rep.finished_mark);
    CHECK_EQ(static_cast<int>(last), static_cast<int>(Status::ok));
    snakehead::gc::set_test_mode(false);
    snakehead::gc::set_clock(nullptr);
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK_EQ(finalized, 1);  /* b */
    CHECK(c->magic == MAGIC && d->magic == MAGIC);
    roots.held[0] = nullptr;
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK_EQ(finalized, 4);
    snakehead::gc::remove_root_tracer(&trace_roots, &roots);
}

/* The log at its limit: a store past it marks a chunk of entries at once,
 * inside the store, and nothing is lost on either path. */
TEST(gc_log_overflow_marks_inside_the_store)
{
    Heap heap;
    Heap::Scope here(heap);
    Roots roots;
    CHECK(snakehead::gc::add_root_tracer(&trace_roots, &roots) == Status::ok);
    snakehead::gc::set_test_mode(true);
    Settings cfg;
    cfg.log_entries = 1;  /* one chunk */
    snakehead::gc::set_settings(cfg);
    finalized = 0;
    Table *from = make<Table>();
    Table *to = make<Table>();
    CHECK(from != nullptr && to != nullptr);
    if (from == nullptr || to == nullptr)
        return;
    for (int i = 0; i < SLOTS; ++i) {
        from->slots[i] = make<Node>();
        CHECK(from->slots[i] != nullptr);
        if (from->slots[i] == nullptr)
            return;
    }
    roots.held[0] = from;
    roots.held[1] = to;
    CHECK(snakehead::gc::collect_step() == Status::ok);  /* `to` traced, empty: black; `from` grey */
    CHECK(snakehead::gc::marking());
    /* every node moves from the table not traced yet to the one traced already */
    for (int i = 0; i < SLOTS; ++i) {
        to->slots[i] = from->slots[i];
        snakehead::gc::shade(to->slots[i]);
        from->slots[i] = nullptr;
    }
    const LogStats full = snakehead::gc::log_stats();
    CHECK(full.overflows > 0);
    CHECK(full.entries > 0 && full.entries < static_cast<std::uint64_t>(SLOTS));
    CHECK_EQ(full.marked_in_store + full.entries, SLOTS);
    CHECK_EQ(full.marked_in_store % full.overflows, 0);  /* whole chunks */
    CHECK_EQ(full.marked, 0);
    /* a few steps (an entry and a grey object in turn: each entry marked makes one), then the rest at once */
    for (int i = 0; i < 100; ++i)
        CHECK(snakehead::gc::collect_step() == Status::ok);
    CHECK_EQ(snakehead::gc::log_stats().entries, full.entries - 50);
    CHECK_EQ(static_cast<int>(snakehead::gc::collect()), static_cast<int>(Status::ok));
    const LogStats after = snakehead::gc::log_stats();
    CHECK_EQ(after.entries, 0);
    CHECK_EQ(after.marked, full.entries);
    CHECK_EQ(finalized, 0);
    int bad = 0;
    for (int i = 0; i < SLOTS; ++i)
        bad += to->slots[i]->magic == MAGIC ? 0 : 1;
    CHECK_EQ(bad, 0);
    roots.held[0] = roots.held[1] = nullptr;
    snakehead::gc::set_test_mode(false);
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK_EQ(finalized, SLOTS);
    snakehead::gc::remove_root_tracer(&trace_roots, &roots);
}

/* A time box marks the log in slices of slice_marks entries, before it traces,
 * and reports them. */
TEST(gc_log_is_marked_in_slices_of_a_time_box)
{
    Heap heap;
    Heap::Scope here(heap);
    Roots roots;
    CHECK(snakehead::gc::add_root_tracer(&trace_roots, &roots) == Status::ok);
    snakehead::gc::set_test_mode(true);
    Settings cfg;
    cfg.slice_objects = 3;
    cfg.slice_marks = 8;
    snakehead::gc::set_settings(cfg);
    ticks = 0;
    snakehead::gc::set_clock(&tick_clock);
    finalized = 0;
    constexpr int N = 300;
    static Node *nodes[N];
    Node *head = nullptr;
    for (int i = N - 1; i >= 0; --i) {
        nodes[i] = make<Node>();
        CHECK(nodes[i] != nullptr);
        if (nodes[i] == nullptr)
            return;
        nodes[i]->left = head;
        head = nodes[i];
    }
    roots.held[0] = head;
    BoxReport rep;
    /* the root scan and one slice (the clock ticks once per read): the chain's head traced */
    CHECK(snakehead::gc::collect_until(snakehead::gc::now_ns() + 3, &rep) == Status::ok);
    CHECK(rep.started_mark);
    CHECK(snakehead::gc::marking());
    CHECK_EQ(rep.slices, 1);
    CHECK(rep.objects_traced > 0);
    CHECK_EQ(rep.log_marked, 0);
    /* 100 nodes from the chain's far end move under its head, and the chain is cut before them */
    constexpr int MOVED = 100;
    static Node *kept[MOVED];
    for (int i = 0; i < MOVED; ++i) {
        kept[i] = nodes[N - MOVED + i];
        kept[i]->left = nullptr;
        if (i % 2 == 0)
            nodes[0]->right = kept[i];
        else {
            nodes[0]->raw = kept[i];
            snakehead::gc::shade(kept[i]);
        }
        /* (each is overwritten by the next: only the last two stay under the head) */
    }
    nodes[N - MOVED - 1]->left = nullptr;
    CHECK_EQ(snakehead::gc::log_stats().entries, MOVED);
    /* one slice: of the log, not of the grey stack */
    CHECK(snakehead::gc::collect_until(snakehead::gc::now_ns() + 2, &rep) == Status::ok);
    CHECK_EQ(rep.slices, 1);
    CHECK_EQ(rep.log_marked, 8);
    CHECK_EQ(rep.objects_traced, 0);
    CHECK_EQ(rep.most_marks_in_slice, 8);
    CHECK_EQ(snakehead::gc::log_stats().entries, MOVED - 8);
    /* to the mark's end */
    std::uint64_t log_marked = 8;
    std::uint64_t most = 0;
    Status last = Status::ok;
    bool finished = false;
    for (int k = 0; k < 100000 && !finished && last == Status::ok; ++k) {
        last = snakehead::gc::collect_until(snakehead::gc::now_ns() + 5, &rep);
        log_marked += rep.log_marked;
        most = rep.most_marks_in_slice > most ? rep.most_marks_in_slice : most;
        finished = rep.finished_mark;
    }
    CHECK(finished);
    CHECK_EQ(static_cast<int>(last), static_cast<int>(Status::ok));
    CHECK_EQ(log_marked, MOVED);
    /* (a slice of the chain: three nodes of three marks, an empty `right` being none, the last begun before the eighth mark) */
    CHECK_EQ(most, 9);
    snakehead::gc::set_test_mode(false);
    snakehead::gc::set_clock(nullptr);
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK(snakehead::gc::collect() == Status::ok);
    /* the 98 moved nodes that were overwritten under the head were kept by their entries for one mark only */
    CHECK_EQ(finalized, MOVED - 2);
    CHECK(kept[MOVED - 1]->magic == MAGIC && kept[MOVED - 2]->magic == MAGIC);
    roots.held[0] = nullptr;
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK_EQ(finalized, N);
    snakehead::gc::remove_root_tracer(&trace_roots, &roots);
}

/* A tracer made outside the collector is the barrier: its mark() is shade(). */
TEST(gc_log_takes_what_a_tracer_of_the_barrier_marks)
{
    Heap heap;
    Heap::Scope here(heap);
    Roots roots;
    CHECK(snakehead::gc::add_root_tracer(&trace_roots, &roots) == Status::ok);
    snakehead::gc::set_test_mode(true);
    finalized = 0;
    Node *a = make<Node>();
    Node *b = make<Node>();
    Node *c = make<Node>();
    Node *d = make<Node>();
    CHECK(a != nullptr && b != nullptr && c != nullptr && d != nullptr);
    if (a == nullptr || b == nullptr || c == nullptr || d == nullptr)
        return;
    roots.held[0] = a;
    a->left = b;
    b->raw = c;
    b->raw2 = d;
    {
        /* no mark under way: it does nothing (and leaves no mark behind) */
        Tracer t;
        t.mark(c);
        CHECK_EQ(snakehead::gc::log_stats().entries, 0);
    }
    CHECK(snakehead::gc::collect_step() == Status::ok);  /* a traced */
    CHECK(snakehead::gc::marking());
    a->raw = c;
    a->raw2 = d;
    {
        Tracer t;
        t.mark(c);
        Tracer of_heap(heap);
        of_heap.mark(d);
        CHECK_EQ(t.marks(), 1);
    }
    CHECK_EQ(snakehead::gc::log_stats().entries, 2);
    b->raw = nullptr;
    b->raw2 = nullptr;
    CHECK_EQ(static_cast<int>(finish_mark()), static_cast<int>(Status::ok));
    finish_sweep();
    CHECK_EQ(finalized, 0);
    CHECK(c->magic == MAGIC && d->magic == MAGIC);
    /* c let go: the tracer's mark() before the first mark kept nothing */
    a->raw = nullptr;
    snakehead::gc::set_test_mode(false);
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK_EQ(finalized, 1);
    roots.held[0] = nullptr;
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK_EQ(finalized, 4);
    snakehead::gc::remove_root_tracer(&trace_roots, &roots);
}

/* A heap may be destroyed with a mark open and entries in its log (the log's
 * chunks go with it: the sanitized build's leak check sees to that). */
TEST(gc_log_goes_with_its_heap)
{
    finalized = 0;
    {
        Heap heap;
        Heap::Scope here(heap);
        Roots roots;
        CHECK(snakehead::gc::add_root_tracer(&trace_roots, &roots) == Status::ok);
        snakehead::gc::set_test_mode(true);
        Node *a = make<Node>();
        Node *b = make<Node>();
        CHECK(a != nullptr && b != nullptr);
        if (a == nullptr || b == nullptr)
            return;
        roots.held[0] = a;
        a->left = b;
        CHECK(snakehead::gc::collect_step() == Status::ok);  /* a traced, b grey */
        CHECK(snakehead::gc::marking());
        Node *last = b;
        for (int i = 0; i < 9998; ++i) {
            Node *n = make<Node>();
            CHECK(n != nullptr);
            if (n == nullptr)
                return;
            last->left = n;
            a->right = n;
            last = n;
        }
        /* (each new node is one entry: its two stores right after add none) */
        CHECK_EQ(snakehead::gc::log_stats().entries, 9998);
        snakehead::gc::remove_root_tracer(&trace_roots, &roots);
    }
    CHECK_EQ(finalized, 10000);
}

namespace {

std::uint64_t rng_state = 0x9e3779b97f4a7c15ULL;

std::uint32_t rng(std::uint32_t below) noexcept
{
    rng_state ^= rng_state << 13;
    rng_state ^= rng_state >> 7;
    rng_state ^= rng_state << 17;
    return static_cast<std::uint32_t>((rng_state >> 32) % below);
}

/* Every node reachable from the table has its magic (a freed cell is zeroed or
 * reused). Returns how many nodes it reached; *bad counts the broken ones. */
std::uint64_t walk(Table *table, std::uint64_t stamp, int *bad) noexcept
{
    static Node *stack[1 << 16];
    std::size_t depth = 0;
    std::uint64_t reached = 0;
    const auto visit = [&](Node *n) noexcept {
        if (n == nullptr || n->seen == stamp)
            return;
        if (n->magic != MAGIC || n->type != &Node::info) {
            *bad += 1;
            return;
        }
        n->seen = stamp;
        reached += 1;
        if (depth < sizeof stack / sizeof stack[0])
            stack[depth++] = n;
        else
            *bad += 1;  /* (the walk's own stack: not expected) */
    };
    for (int i = 0; i < SLOTS; ++i)
        visit(table->slots[i]);
    while (depth > 0) {
        Node *n = stack[--depth];
        visit(n->left.get());
        visit(n->right.get());
        visit(static_cast<Node *>(n->raw));
    }
    return reached;
}

}  // namespace

/* Random stores, new objects and steps in any order, with a log of one chunk
 * that overflows in the bursts: every mark is checked against a stop-the-world
 * one, and everything reachable is intact after every round. */
TEST(gc_log_churns_in_test_mode)
{
    Heap heap;
    Heap::Scope here(heap);
    Roots roots;
    CHECK(snakehead::gc::add_root_tracer(&trace_roots, &roots) == Status::ok);
    snakehead::gc::set_test_mode(true);
    Settings cfg;
    cfg.log_entries = 1;
    cfg.slice_objects = 5;
    cfg.slice_marks = 16;
    snakehead::gc::set_settings(cfg);
    ticks = 0;
    snakehead::gc::set_clock(&tick_clock);
    finalized = 0;
    rng_state = 0x9e3779b97f4a7c15ULL;
    Table *table = make<Table>();
    CHECK(table != nullptr);
    if (table == nullptr)
        return;
    roots.held[0] = table;
    constexpr int USED = 512;  /* the slots in use */
    int bad_status = 0;
    int bad = 0;
    std::uint64_t marks = 0;
    const std::uint64_t collections_before = snakehead::gc::stats().collections;
    for (int round = 0; round < 400; ++round) {
        const int ops = round % 40 == 7 ? 12000 : 30;
        for (int k = 0; k < ops; ++k) {
            const int i = static_cast<int>(rng(USED));
            const int j = static_cast<int>(rng(USED));
            Node *at = table->slots[i];
            Node *other = table->slots[j];
            switch (rng(6)) {
            case 0: {  /* a new node into a slot */
                Node *n = make<Node>();
                if (n == nullptr) {
                    ++bad;
                    break;
                }
                table->slots[i] = n;
                snakehead::gc::shade(n);
                break;
            }
            case 1:  /* a slot's node copied to another slot */
                table->slots[i] = other;
                snakehead::gc::shade(other);
                break;
            case 2:  /* a node under another, through the barrier's Ref */
                if (at != nullptr)
                    at->left = other;
                break;
            case 3:  /* a new node under one: no barrier needed for the new one's own fields */
                if (at != nullptr) {
                    Node *n = make<Node>();
                    if (n == nullptr) {
                        ++bad;
                        break;
                    }
                    n->raw = at->right.get();
                    at->right = n;
                }
                break;
            case 4:  /* what a node holds moves to the slot, and the node lets go */
                if (at != nullptr && at->left.get() != nullptr) {
                    table->slots[j] = at->left.get();
                    snakehead::gc::shade(table->slots[j]);
                    at->left = nullptr;
                }
                break;
            default:  /* a slot emptied */
                table->slots[i] = nullptr;
                break;
            }
        }
        /* some of the collector's work, in one of its three forms */
        Status st = Status::ok;
        const std::uint32_t form = rng(8);
        if (form == 0) {
            st = snakehead::gc::collect();
        } else if (form < 4) {
            BoxReport rep;
            st = snakehead::gc::collect_until(snakehead::gc::now_ns() + 1 + static_cast<std::int64_t>(rng(6)), &rep);
            marks += rep.log_marked;
        } else {
            const std::uint32_t steps = 1 + rng(12);
            for (std::uint32_t s = 0; s < steps && st == Status::ok; ++s)
                st = snakehead::gc::collect_step();
        }
        if (st != Status::ok)
            ++bad_status;
        walk(table, static_cast<std::uint64_t>(round) + 1, &bad);
    }
    CHECK_EQ(bad_status, 0);
    CHECK_EQ(bad, 0);
    const LogStats log = snakehead::gc::log_stats();
    CHECK(log.overflows > 0);
    CHECK(log.marked > 0);
    CHECK(marks > 0);
    CHECK(snakehead::gc::stats().collections - collections_before > 10);
    CHECK(finalized > 0);
    snakehead::gc::set_clock(nullptr);
    CHECK_EQ(static_cast<int>(snakehead::gc::collect()), static_cast<int>(Status::ok));
    CHECK_EQ(walk(table, 1000000, &bad) > 0 ? 1 : 0, 1);
    CHECK_EQ(bad, 0);
    snakehead::gc::set_test_mode(false);
    snakehead::gc::remove_root_tracer(&trace_roots, &roots);
}

namespace {

/* A chain of n nodes under the test's first root; nodes[0] is its head. False: no memory. */
bool make_chain(Roots &roots, Node **nodes, int n) noexcept
{
    Node *head = nullptr;
    for (int i = n - 1; i >= 0; --i) {
        nodes[i] = make<Node>();
        if (nodes[i] == nullptr)
            return false;
        nodes[i]->left = head;
        head = nodes[i];
    }
    roots.held[0] = head;
    return true;
}

}  // namespace

/* Stores that refill the log every frame do not keep the grey objects from
 * being traced: a box's slices alternate between the two, and the mark ends in
 * about twice the frames it takes without the stores. */
TEST(gc_log_leaves_the_trace_its_turns)
{
    int frames_of[2] = {0, 0};
    for (int stores = 0; stores <= 16; stores += 16) {
        Heap heap;
        Heap::Scope here(heap);
        Roots roots;
        CHECK(snakehead::gc::add_root_tracer(&trace_roots, &roots) == Status::ok);
        snakehead::gc::set_test_mode(true);
        Settings cfg;
        cfg.slice_objects = 3;
        cfg.slice_marks = 8;
        snakehead::gc::set_settings(cfg);
        ticks = 0;
        snakehead::gc::set_clock(&tick_clock);
        constexpr int N = 300;
        static Node *nodes[N];
        CHECK(make_chain(roots, nodes, N));
        BoxReport rep;
        bool finished = false;
        int frames = 0;
        int starved = 0;
        Status last = Status::ok;
        for (; frames < 2000 && !finished && last == Status::ok; ++frames) {
            /* the frame's stores: the chain's first nodes stored again into its head
             * (marked already after the first frames: entries that give the collector no work but the test of a mark) */
            if (snakehead::gc::marking())
                for (int i = 0; i < stores; ++i) {
                    nodes[0]->raw = nodes[i];
                    snakehead::gc::shade(nodes[i]);
                }
            /* four slices: the log (8 entries), the grey (3 objects), the log, the grey */
            last = snakehead::gc::collect_until(snakehead::gc::now_ns() + 5, &rep);
            finished = rep.finished_mark;
            if (stores != 0 && !rep.started_mark && !finished && rep.log_marked > 0 && rep.objects_traced == 0)
                ++starved;
            CHECK(!rep.log_closed);
        }
        CHECK(finished);
        CHECK_EQ(static_cast<int>(last), static_cast<int>(Status::ok));
        CHECK_EQ(starved, 0);
        CHECK_EQ(snakehead::gc::log_stats().closed, 0);
        CHECK_EQ(snakehead::gc::log_stats().entries, 0);
        frames_of[stores != 0] = frames;
        snakehead::gc::set_test_mode(false);
        snakehead::gc::set_clock(nullptr);
        roots.held[0] = nullptr;
        snakehead::gc::remove_root_tracer(&trace_roots, &roots);
    }
    CHECK(frames_of[0] > 10);
    CHECK(frames_of[1] <= 2 * frames_of[0] + 4);
}

/* Stores that log as much between two boxes as a box marks: the trace still
 * has its turns and empties the grey stack; then the log alone would keep the
 * mark open for good. After 8 boxes that end so the log is closed, the stores
 * mark what they store at once, and the mark ends. The next mark logs again. */
TEST(gc_log_is_closed_when_the_stores_keep_it_from_emptying)
{
    Heap heap;
    Heap::Scope here(heap);
    Roots roots;
    CHECK(snakehead::gc::add_root_tracer(&trace_roots, &roots) == Status::ok);
    snakehead::gc::set_test_mode(true);
    Settings cfg;
    cfg.slice_objects = 3;
    cfg.slice_marks = 8;
    snakehead::gc::set_settings(cfg);
    ticks = 0;
    snakehead::gc::set_clock(&tick_clock);
    finalized = 0;
    constexpr int N = 300;
    static Node *nodes[N];
    CHECK(make_chain(roots, nodes, N));
    BoxReport rep;
    bool finished = false;
    int frames = 0;
    int closed_frames = 0;
    int made = 0;
    Status last = Status::ok;
    for (; frames < 2000 && !finished && last == Status::ok; ++frames) {
        if (snakehead::gc::marking()) {
            for (int i = 0; i < 16; ++i) {
                nodes[0]->raw = nodes[i];
                snakehead::gc::shade(nodes[i]);
            }
            if (rep.log_closed) {
                /* a store with the log closed: a new node under the head, which the mark has passed.
                 * (The node itself is logged or marked when made; what it holds is the store's to keep.) */
                const std::uint64_t before = snakehead::gc::log_stats().entries;
                Node *held = make<Node>();
                Node *fresh = make<Node>();
                CHECK(held != nullptr && fresh != nullptr);
                if (held == nullptr || fresh == nullptr)
                    return;
                nodes[1]->raw2 = fresh;
                snakehead::gc::shade(fresh);
                nodes[1]->right = held;
                CHECK_EQ(snakehead::gc::log_stats().entries, before);  /* nothing is logged any more */
                made += 2;
                ++closed_frames;
            }
        }
        /* two slices: the log (8 entries of the frame's 16), then the grey (3 objects) */
        last = snakehead::gc::collect_until(snakehead::gc::now_ns() + 3, &rep);
        finished = rep.finished_mark;
    }
    CHECK(finished);
    CHECK_EQ(static_cast<int>(last), static_cast<int>(Status::ok));  /* (test mode: the mark missed nothing) */
    CHECK(frames < 600);
    CHECK(closed_frames > 0);
    const LogStats log = snakehead::gc::log_stats();
    CHECK_EQ(log.closed, 1);
    CHECK_EQ(log.entries, 0);
    CHECK(log.marked_in_store >= static_cast<std::uint64_t>(16 * closed_frames));
    CHECK_EQ(log.overflows, 0);
    CHECK(nodes[1]->raw2 != nullptr && static_cast<Node *>(nodes[1]->raw2)->magic == MAGIC);
    /* the next mark, with no stores: its log is open again and is not closed */
    finished = false;
    bool logged = false;
    for (int k = 0; k < 2000 && !finished && last == Status::ok; ++k) {
        if (snakehead::gc::marking() && !logged) {
            snakehead::gc::shade(nodes[N - 1]);
            CHECK_EQ(snakehead::gc::log_stats().entries, 1);
            logged = true;
        }
        last = snakehead::gc::collect_until(snakehead::gc::now_ns() + 3, &rep);
        CHECK(!rep.log_closed);
        finished = rep.finished_mark && logged;
    }
    CHECK(finished);
    CHECK_EQ(snakehead::gc::log_stats().closed, 1);
    snakehead::gc::set_test_mode(false);
    snakehead::gc::set_clock(nullptr);
    roots.held[0] = nullptr;
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK_EQ(finalized, N + made);
    snakehead::gc::remove_root_tracer(&trace_roots, &roots);
}

/* The same through collect_step(): a step's budget is shared between the log
 * and the grey objects, and steps that end with only the log left close it. */
TEST(gc_log_is_closed_by_steps_too)
{
    Heap heap;
    Heap::Scope here(heap);
    Roots roots;
    CHECK(snakehead::gc::add_root_tracer(&trace_roots, &roots) == Status::ok);
    snakehead::gc::set_test_mode(true);  /* a step marks or traces one */
    constexpr int N = 300;
    static Node *nodes[N];
    CHECK(make_chain(roots, nodes, N));
    CHECK(snakehead::gc::collect_step() == Status::ok);
    CHECK(snakehead::gc::marking());
    Status last = Status::ok;
    int steps = 0;
    for (; steps < 100000 && snakehead::gc::marking() && last == Status::ok; ++steps) {
        /* three stores a step, of nodes the mark has reached or will */
        for (int i = 0; i < 3; ++i) {
            nodes[0]->raw = nodes[(steps + i) % 8];
            snakehead::gc::shade(nodes[(steps + i) % 8]);
        }
        last = snakehead::gc::collect_step();
    }
    CHECK(!snakehead::gc::marking());
    CHECK_EQ(static_cast<int>(last), static_cast<int>(Status::ok));
    /* the chain traced at every other step (2 N steps, the log growing by 2.5 entries a step), 8 more
     * steps, then the log's entries a step each */
    CHECK(steps > 2 * N && steps < 8 * N + 100);
    const LogStats log = snakehead::gc::log_stats();
    CHECK_EQ(log.closed, 1);
    CHECK(log.marked_in_store > 0);
    CHECK_EQ(log.entries, 0);
    snakehead::gc::set_test_mode(false);
    roots.held[0] = nullptr;
    snakehead::gc::remove_root_tracer(&trace_roots, &roots);
}

/* No memory for a chunk of the log: with no chunk at all the store marks what
 * it stores; with a full one it marks that chunk's entries and uses it again.
 * Nothing is lost either way. */
TEST(gc_log_without_memory_for_a_chunk_marks_inside_the_store)
{
    Heap heap;
    Heap::Scope here(heap);
    Roots roots;
    CHECK(snakehead::gc::add_root_tracer(&trace_roots, &roots) == Status::ok);
    snakehead::gc::set_test_mode(true);
    finalized = 0;
    Table *from = make<Table>();
    Table *to = make<Table>();
    CHECK(from != nullptr && to != nullptr);
    if (from == nullptr || to == nullptr)
        return;
    for (int i = 0; i < SLOTS; ++i) {
        from->slots[i] = make<Node>();
        CHECK(from->slots[i] != nullptr);
        if (from->slots[i] == nullptr)
            return;
    }
    roots.held[0] = from;
    roots.held[1] = to;
    CHECK(snakehead::gc::collect_step() == Status::ok);  /* `to` traced, empty: black; `from` grey */
    CHECK(snakehead::gc::marking());
    auto move = [&](int i) {
        to->slots[i] = from->slots[i];
        snakehead::gc::shade(to->slots[i]);
        from->slots[i] = nullptr;
    };
    /* the log's first chunk cannot be had */
    snakehead::gc::detail::fail_chunks(1);
    move(0);
    LogStats log = snakehead::gc::log_stats();
    CHECK_EQ(log.entries, 0);
    CHECK_EQ(log.marked_in_store, 1);
    CHECK_EQ(log.overflows, 0);
    /* it can now */
    for (int i = 1; i <= 10; ++i)
        move(i);
    CHECK_EQ(snakehead::gc::log_stats().entries, 10);
    /* its second cannot: the store that needs it marks the first one's entries */
    snakehead::gc::detail::fail_chunks(1);
    int moved = 11;
    for (; moved < SLOTS && snakehead::gc::log_stats().overflows == 0; ++moved)
        move(moved);
    snakehead::gc::detail::fail_chunks(0);
    log = snakehead::gc::log_stats();
    CHECK_EQ(log.overflows, 1);
    CHECK_EQ(log.entries, 1);
    CHECK_EQ(log.marked_in_store, static_cast<std::uint64_t>(moved - 1));
    CHECK(moved > 1000 && moved < SLOTS);
    /* the rest, with memory: more chunks */
    for (int i = moved; i < SLOTS; ++i)
        move(i);
    CHECK_EQ(snakehead::gc::log_stats().entries, static_cast<std::uint64_t>(SLOTS - moved + 1));
    CHECK_EQ(static_cast<int>(finish_mark()), static_cast<int>(Status::ok));
    finish_sweep();
    CHECK_EQ(finalized, 0);
    int bad = 0;
    for (int i = 0; i < SLOTS; ++i)
        bad += to->slots[i]->magic == MAGIC ? 0 : 1;
    CHECK_EQ(bad, 0);
    roots.held[0] = roots.held[1] = nullptr;
    snakehead::gc::set_test_mode(false);
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK_EQ(finalized, SLOTS);
    snakehead::gc::remove_root_tracer(&trace_roots, &roots);
}

/* log_entries lowered while a mark is open and the log holds more: the log
 * keeps what it has, grows no further, and the next store that needs a chunk
 * marks the newest one's entries. */
TEST(gc_log_limit_lowered_during_a_mark)
{
    Heap heap;
    Heap::Scope here(heap);
    Roots roots;
    CHECK(snakehead::gc::add_root_tracer(&trace_roots, &roots) == Status::ok);
    snakehead::gc::set_test_mode(true);
    finalized = 0;
    Table *from = make<Table>();
    Table *to = make<Table>();
    CHECK(from != nullptr && to != nullptr);
    if (from == nullptr || to == nullptr)
        return;
    for (int i = 0; i < SLOTS; ++i) {
        from->slots[i] = make<Node>();
        CHECK(from->slots[i] != nullptr);
        if (from->slots[i] == nullptr)
            return;
    }
    roots.held[0] = from;
    roots.held[1] = to;
    CHECK(snakehead::gc::collect_step() == Status::ok);  /* `to` traced, empty: black; `from` grey */
    CHECK(snakehead::gc::marking());
    auto move = [&](int i) {
        to->slots[i] = from->slots[i];
        snakehead::gc::shade(to->slots[i]);
        from->slots[i] = nullptr;
    };
    constexpr int FIRST = 5000;  /* more than one chunk */
    for (int i = 0; i < FIRST; ++i)
        move(i);
    CHECK_EQ(snakehead::gc::log_stats().entries, FIRST);
    CHECK_EQ(snakehead::gc::log_stats().overflows, 0);
    Settings cfg;
    cfg.log_entries = 1;
    snakehead::gc::set_settings(cfg);
    CHECK_EQ(snakehead::gc::log_stats().entries, FIRST);  /* (nothing is marked by the setting itself) */
    for (int i = FIRST; i < SLOTS; ++i)
        move(i);
    const LogStats log = snakehead::gc::log_stats();
    CHECK_EQ(log.overflows, 1);
    CHECK(log.marked_in_store > 0);
    CHECK_EQ(log.entries + log.marked_in_store, SLOTS);
    CHECK(log.entries > static_cast<std::uint64_t>(SLOTS) / 2);  /* the older chunks are the collector's still */
    CHECK_EQ(static_cast<int>(finish_mark()), static_cast<int>(Status::ok));
    finish_sweep();
    CHECK_EQ(finalized, 0);
    int bad = 0;
    for (int i = 0; i < SLOTS; ++i)
        bad += to->slots[i]->magic == MAGIC ? 0 : 1;
    CHECK_EQ(bad, 0);
    roots.held[0] = roots.held[1] = nullptr;
    snakehead::gc::set_test_mode(false);
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK_EQ(finalized, SLOTS);
    snakehead::gc::remove_root_tracer(&trace_roots, &roots);
}

/* Each heap has its log: a store made while another heap is the thread's
 * current one is that heap's entry, and the first heap's entries wait for it. */
TEST(gc_log_is_its_heaps_under_another_scope)
{
    Heap outer;
    Heap::Scope here(outer);
    Roots roots;
    CHECK(snakehead::gc::add_root_tracer(&trace_roots, &roots) == Status::ok);
    snakehead::gc::set_test_mode(true);
    finalized = 0;
    Node *a = make<Node>();
    Node *b = make<Node>();
    Node *c = make<Node>();
    CHECK(a != nullptr && b != nullptr && c != nullptr);
    if (a == nullptr || b == nullptr || c == nullptr)
        return;
    roots.held[0] = a;
    a->left = b;
    b->left = c;
    CHECK(snakehead::gc::collect_step() == Status::ok);  /* a traced, b grey */
    CHECK(snakehead::gc::marking());
    /* c moves under a, and b lets go of it: only the log's entry keeps it */
    a->raw = c;
    snakehead::gc::shade(c);
    b->left = nullptr;
    CHECK_EQ(snakehead::gc::log_stats().entries, 1);
    {
        Heap inner;
        Heap::Scope there(inner);
        Roots inner_roots;
        CHECK(snakehead::gc::add_root_tracer(&trace_roots, &inner_roots) == Status::ok);
        snakehead::gc::set_test_mode(true);
        CHECK(!snakehead::gc::marking());
        CHECK_EQ(snakehead::gc::log_stats().entries, 0);
        Node *x = make<Node>();
        Node *y = make<Node>();
        Node *z = make<Node>();
        CHECK(x != nullptr && y != nullptr && z != nullptr);
        if (x == nullptr || y == nullptr || z == nullptr)
            return;
        inner_roots.held[0] = x;
        x->left = y;
        y->left = z;
        CHECK(snakehead::gc::collect_step() == Status::ok);  /* x traced, y grey */
        CHECK(snakehead::gc::marking());
        x->raw = z;
        snakehead::gc::shade(z);
        y->left = nullptr;
        x->raw2 = y;
        snakehead::gc::shade(y);
        CHECK_EQ(snakehead::gc::log_stats().entries, 2);
        CHECK_EQ(static_cast<int>(finish_mark()), static_cast<int>(Status::ok));
        finish_sweep();
        CHECK_EQ(snakehead::gc::log_stats().marked, 2);
        CHECK(z->magic == MAGIC && y->magic == MAGIC);
        CHECK_EQ(finalized, 0);
        snakehead::gc::remove_root_tracer(&trace_roots, &inner_roots);
    }
    CHECK_EQ(finalized, 3);  /* the inner heap's three, with the heap */
    /* the outer heap's mark is where it was */
    CHECK(snakehead::gc::marking());
    CHECK_EQ(snakehead::gc::log_stats().entries, 1);
    CHECK_EQ(snakehead::gc::log_stats().marked, 0);
    CHECK_EQ(static_cast<int>(finish_mark()), static_cast<int>(Status::ok));
    finish_sweep();
    CHECK_EQ(snakehead::gc::log_stats().marked, 1);
    CHECK_EQ(finalized, 3);
    CHECK(c->magic == MAGIC);
    roots.held[0] = nullptr;
    snakehead::gc::set_test_mode(false);
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK_EQ(finalized, 6);
    snakehead::gc::remove_root_tracer(&trace_roots, &roots);
}

/* Boxes with room for one slice, and stores that log two slices' worth every
 * frame: the turn is kept from one box to the next, so every other box traces;
 * and when nothing is grey any more the log, which those boxes cannot empty, is
 * closed. No size of box keeps a mark open (gc.cpp, log_lap(): with the turns
 * taken out of the code these marks still end, their logs closed early). */
TEST(gc_log_does_not_hold_up_boxes_of_one_slice)
{
    for (int box = 2; box <= 3; ++box) {  /* one slice, two slices */
        Heap heap;
        Heap::Scope here(heap);
        Roots roots;
        CHECK(snakehead::gc::add_root_tracer(&trace_roots, &roots) == Status::ok);
        snakehead::gc::set_test_mode(true);
        Settings cfg;
        cfg.slice_objects = 3;
        cfg.slice_marks = 8;
        snakehead::gc::set_settings(cfg);
        ticks = 0;
        snakehead::gc::set_clock(&tick_clock);
        constexpr int N = 300;
        static Node *nodes[N];
        CHECK(make_chain(roots, nodes, N));
        BoxReport rep;
        bool finished = false;
        int frames = 0;
        int untraced = 0;      /* boxes in a row that traced nothing while the log was open */
        int most_untraced = 0;
        std::uint64_t traced = 0;
        std::uint64_t traced_at_close = 0;
        bool was_closed = false;
        Status last = Status::ok;
        for (; frames < 3000 && !finished && last == Status::ok; ++frames) {
            if (snakehead::gc::marking())
                for (int i = 0; i < 16; ++i) {
                    nodes[0]->raw = nodes[i];
                    snakehead::gc::shade(nodes[i]);
                }
            last = snakehead::gc::collect_until(snakehead::gc::now_ns() + box, &rep);
            traced += rep.objects_traced;
            finished = rep.finished_mark;
            if (rep.log_closed && !was_closed)
                traced_at_close = traced;
            was_closed = was_closed || rep.log_closed;
            if (!rep.started_mark && !was_closed && !finished) {
                untraced = rep.objects_traced == 0 ? untraced + 1 : 0;
                most_untraced = untraced > most_untraced ? untraced : most_untraced;
            }
        }
        CHECK(finished);
        CHECK_EQ(static_cast<int>(last), static_cast<int>(Status::ok));
        CHECK(traced >= static_cast<std::uint64_t>(N));
        /* at 16 entries a frame a box of one or two slices (8 entries) never empties the log: it is closed,
         * after the chain is traced and the laps are counted (two boxes, then 9 more) */
        CHECK(frames < 1500);
        CHECK_EQ(snakehead::gc::log_stats().closed, 1);
        CHECK(most_untraced <= 11);
        /* (the turns: no lap while the chain was being traced, so the log was not closed before it was) */
        CHECK(traced_at_close >= static_cast<std::uint64_t>(N));
        CHECK_EQ(snakehead::gc::log_stats().entries, 0);
        snakehead::gc::set_test_mode(false);
        snakehead::gc::set_clock(nullptr);
        roots.held[0] = nullptr;
        snakehead::gc::remove_root_tracer(&trace_roots, &roots);
    }
}

/* Steps of a budget of one (test mode), three stores between each: while grey
 * objects wait every other step traces one, and no lap is counted; with none
 * left, two steps and 9 more close the log. */
TEST(gc_log_does_not_hold_up_steps_of_one)
{
    Heap heap;
    Heap::Scope here(heap);
    Roots roots;
    CHECK(snakehead::gc::add_root_tracer(&trace_roots, &roots) == Status::ok);
    snakehead::gc::set_test_mode(true);
    constexpr int N = 300;
    static Node *nodes[N];
    CHECK(make_chain(roots, nodes, N));
    CHECK(snakehead::gc::collect_step() == Status::ok);  /* the roots, and the chain's head traced */
    CHECK(snakehead::gc::marking());
    auto store = [&](int k) {
        for (int i = 0; i < 3; ++i) {
            nodes[0]->raw = nodes[(k + i) % 8];
            snakehead::gc::shade(nodes[(k + i) % 8]);
        }
    };
    /* 100 steps: 50 entries marked, 50 objects traced */
    for (int k = 0; k < 100; ++k) {
        store(k);
        CHECK(snakehead::gc::collect_step() == Status::ok);
    }
    CHECK(snakehead::gc::marking());
    CHECK_EQ(snakehead::gc::log_stats().marked, 50);
    /* (a step that marked the newest entry leaves the one under it on top, which is the next store: not logged twice) */
    CHECK_EQ(snakehead::gc::log_stats().entries, 300 - 50 - 50);
    CHECK_EQ(snakehead::gc::log_stats().closed, 0);
    /* to the chain's end: still open, the log longer by 2.5 entries a step */
    int steps = 100;
    Status last = Status::ok;
    for (; steps < 2 * N - 20 && last == Status::ok; ++steps) {
        store(steps);
        last = snakehead::gc::collect_step();
    }
    CHECK(snakehead::gc::marking());
    CHECK_EQ(snakehead::gc::log_stats().closed, 0);
    CHECK_EQ(snakehead::gc::log_stats().marked_in_store, 0);
    /* past it: closed within the laps, and then the mark ends */
    int closed_at = 0;
    for (; steps < 100000 && snakehead::gc::marking() && last == Status::ok; ++steps) {
        store(steps);
        last = snakehead::gc::collect_step();
        if (closed_at == 0 && snakehead::gc::log_stats().closed != 0)
            closed_at = steps;
    }
    CHECK(!snakehead::gc::marking());
    CHECK_EQ(static_cast<int>(last), static_cast<int>(Status::ok));
    CHECK(closed_at > 2 * N - 20 && closed_at < 2 * N + 40);
    CHECK_EQ(snakehead::gc::log_stats().closed, 1);
    CHECK(steps < 8 * N + 100);
    snakehead::gc::set_test_mode(false);
    roots.held[0] = nullptr;
    snakehead::gc::remove_root_tracer(&trace_roots, &roots);
}
