// SPDX-License-Identifier: MIT
/*
 * The collector (snakehead/gc/gc.hpp): allocation, marking through types, incremental
 * steps with the write barrier, finalizers, roots and root tracers, the idle
 * point, and a churn of garbage. They run on the default heap, so each test
 * leaves it as it found it: its roots gone and a collection run. (Several
 * heaps: test_gc_heaps.cpp.)
 */
#include "check.hpp"

#include "snakehead/gc/gc.hpp"
#include "snakehead/gc/ref.hpp"

#include <cstddef>
#include <cstdint>
#include <cstring>
#include <new>
#include <type_traits>
#include <utility>

#if defined(__SANITIZE_ADDRESS__)
#define GC_TEST_ASAN 1
#elif defined(__has_feature)
#if __has_feature(address_sanitizer)
#define GC_TEST_ASAN 1
#endif
#endif
#if defined(GC_TEST_ASAN)
#include <sanitizer/asan_interface.h>
#endif

using snakehead::gc::Object;
using snakehead::gc::Ref;
using snakehead::gc::Root;
using snakehead::gc::Status;
using snakehead::gc::Tracer;
using snakehead::gc::Type;

namespace {

constexpr std::uint64_t MAGIC = 0x5ca1ab1e5eedULL;

int finalized = 0;

/* A node: two traced references, a raw pointer to any object that is traced
 * but stored without the barrier (to show what test mode catches), and a magic
 * number a reused cell would have lost. */
struct Node : Object {
    static const Type info;
    Ref<Node> left;
    Ref<Node> right;
    Object *raw = nullptr;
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

void count_finalized(Object *) noexcept
{
    ++finalized;
}

const Type Node::info{sizeof(Node), &trace_node, &count_finalized, false, 1};

/* A large object (calloc'd, recorded apart). */
struct Big : Object {
    static const Type info;
    Ref<Node> child;
    std::uint64_t magic = MAGIC;
    unsigned char bytes[1000] = {};
};

void trace_big(Object *o, Tracer &t) noexcept
{
    static_cast<Big *>(o)->child.trace(t);
}

const Type Big::info{sizeof(Big), &trace_big, &count_finalized, false, 2};

/* A type with virtual functions: its header follows the vtable pointer. */
struct Virt : Object {
    static const Type info;
    Ref<Node> child;
    std::uint64_t magic = MAGIC;
    virtual ~Virt() = default;
    virtual std::uint64_t check() const noexcept { return magic; }
};

void trace_virt(Object *o, Tracer &t) noexcept
{
    static_cast<Virt *>(o)->child.trace(t);
}

const Type Virt::info{sizeof(Virt), &trace_virt, &count_finalized, false, 3};

/* A type whose reference changes without the barrier (as a generator's frame):
 * rescanned at each mark's end. */
struct Frame : Object {
    static const Type info;
    Node *held = nullptr;
};

void trace_frame(Object *o, Tracer &t) noexcept
{
    t.mark(static_cast<Frame *>(o)->held);
}

const Type Frame::info{sizeof(Frame), &trace_frame, &count_finalized, true, 4};

/* T(args...) on the heap, as a binding's make<T> does it: the type in the zeroed
 * cell first, the object adopted, then constructed. */
template <class T, class... A>
T *make(A &&...args) noexcept
{
    void *p = nullptr;
    const Status st = snakehead::gc::allocate(sizeof(T), &p);
    CHECK(st == Status::ok);
    if (st != Status::ok)
        return nullptr;
    constexpr std::size_t offset = std::is_polymorphic_v<T> ? snakehead::gc::header_after_vtable : 0;
    const Type *type = &T::info;
    auto *header = reinterpret_cast<Object *>(static_cast<char *>(p) + offset);
    std::memcpy(static_cast<void *>(header), &type, sizeof type);
    CHECK(snakehead::gc::adopt(p, header) == Status::ok);
    const Type *outer = snakehead::gc::constructing();
    snakehead::gc::set_constructing(type);
    T *o = ::new (p) T(std::forward<A>(args)...);
    snakehead::gc::set_constructing(outer);
    CHECK(static_cast<Object *>(o) == header);
    CHECK(o->type == type);
    return o;
}

/* A root holding one node. */
struct Holder : Root {
    Node *node = nullptr;

    Holder() noexcept
    {
        trace_root = &trace_holder;
        CHECK(snakehead::gc::link_root(this) == Status::ok);
    }
    Holder(const Holder &) = delete;
    Holder &operator=(const Holder &) = delete;
    ~Holder() { snakehead::gc::unlink_root(this); }

    static void trace_holder(const Root *r, Tracer &t) noexcept { t.mark(static_cast<const Holder *>(r)->node); }
};

/* Run a whole collection, which must succeed. */
void full_collection() noexcept
{
    CHECK(snakehead::gc::collect() == Status::ok);
}

/* Steps until the mark under way and its sweep are done. */
void finish_cycle() noexcept
{
    for (int i = 0; i < 1000000 && (snakehead::gc::marking() || snakehead::gc::sweeping()); ++i)
        CHECK(snakehead::gc::collect_step() == Status::ok);
    CHECK(!snakehead::gc::marking());
    CHECK(!snakehead::gc::sweeping());
}

}  // namespace

TEST(gc_allocates_zeroed_aligned_cells)
{
    full_collection();
    const std::size_t sizes[] = {1, 15, 16, 17, 100, 255, 256, 257, 4096, 70000};
    void *cells[sizeof sizes / sizeof sizes[0]] = {};
    const std::uint64_t before = snakehead::gc::allocated_bytes();
    std::uint64_t total = 0;
    for (std::size_t i = 0; i < sizeof sizes / sizeof sizes[0]; ++i) {
        CHECK(snakehead::gc::allocate(sizes[i], &cells[i]) == Status::ok);
        CHECK(cells[i] != nullptr);
        CHECK_EQ(reinterpret_cast<std::uintptr_t>(cells[i]) % snakehead::gc::alignment, 0);
        bool zero = true;
        for (std::size_t k = 0; k < sizes[i]; ++k)
            zero = zero && static_cast<unsigned char *>(cells[i])[k] == 0;
        CHECK(zero);
        std::memset(cells[i], 0xab, sizes[i]);  /* dirty it: a reused cell must come back zeroed */
        /* (a small one counts as the cell it is given) */
        total += sizes[i] > snakehead::gc::small_max ? sizes[i] : (sizes[i] + 15) / 16 * 16;
    }
    CHECK_EQ(snakehead::gc::allocated_bytes() - before, total);
    for (std::size_t i = 0; i < sizeof sizes / sizeof sizes[0]; ++i)
        for (std::size_t j = i + 1; j < sizeof sizes / sizeof sizes[0]; ++j)
            CHECK(cells[i] != cells[j]);
    /* No object and no root: the next collection frees them all, and their cells come back zeroed. */
    full_collection();
    for (int round = 0; round < 3; ++round) {
        void *p = nullptr;
        CHECK(snakehead::gc::allocate(100, &p) == Status::ok);
        bool zero = true;
        for (std::size_t k = 0; k < 100; ++k)
            zero = zero && static_cast<unsigned char *>(p)[k] == 0;
        CHECK(zero);
        std::memset(p, 0xcd, 100);
    }
    full_collection();
    CHECK(snakehead::gc::status_text(Status::out_of_memory) != nullptr);
}

#if defined(SNAKEHEAD_GC_DEBUG)
namespace {

/* Under AddressSanitizer a spare large object is poisoned while it waits (gc.cpp):
 * reading it is reported, so its pattern is not read there. */
#if defined(__SANITIZE_ADDRESS__)
constexpr bool asan = true;
#elif defined(__has_feature)
#if __has_feature(address_sanitizer)
constexpr bool asan = true;
#else
constexpr bool asan = false;
#endif
#else
constexpr bool asan = false;
#endif

/* gc.cpp's freed_byte: what a freed cell is filled with in a debug build. */
constexpr unsigned char freed_byte = 0xdb;

/* Whether bytes [from, to) of p all hold the pattern. */
bool filled(const void *p, std::size_t from, std::size_t to) noexcept
{
    for (std::size_t k = from; k < to; ++k)
        if (static_cast<const unsigned char *>(p)[k] != freed_byte)
            return false;
    return true;
}

}  // namespace

/* The contract's rule 5 (gc.hpp): a debug build fills a freed cell past
 * its free-list link, so that a pointer kept across an idle point reads the
 * pattern, not the dead object. */
TEST(gc_debug_build_poisons_freed_cells)
{
    full_collection();
    /* a small cell, a medium one and a run, unreached: freed by the next collection */
    const std::size_t sizes[] = {48, 4096, 70000};
    void *cells[3] = {};
    for (std::size_t i = 0; i < 3; ++i) {
        CHECK(snakehead::gc::allocate(sizes[i], &cells[i]) == Status::ok);
        std::memset(cells[i], 0x5a, sizes[i]);
    }
    Node *stale = make<Node>();
    CHECK(stale != nullptr);
    full_collection();
    /* a small cell holds its free-list link in its first word, the rest the pattern */
    CHECK(filled(cells[0], sizeof(void *), sizes[0]));
    CHECK(filled(stale, sizeof(void *), sizeof(Node)));
    /* a stale header read through it names no type: the free list, or the pattern */
    CHECK(stale->type != &Node::info);
    CHECK(stale->magic != MAGIC);
    /* the large ones wait as spares, all pattern (and poisoned under ASan) */
    if (!asan) {
        CHECK(filled(cells[1], 0, sizes[1]));
        CHECK(filled(cells[2], 0, sizes[2]));
    }
    /* allocation zeroes a freed cell again */
    for (int round = 0; round < 2; ++round) {
        void *p = nullptr;
        CHECK(snakehead::gc::allocate(48, &p) == Status::ok);
        bool zero = true;
        for (std::size_t k = 0; k < 48; ++k)
            zero = zero && static_cast<unsigned char *>(p)[k] == 0;
        CHECK(zero);
    }
    for (std::size_t n : {std::size_t{4096}, std::size_t{70000}}) {
        void *p = nullptr;
        CHECK(snakehead::gc::allocate(n, &p) == Status::ok);
        bool zero = true;
        for (std::size_t k = 0; k < n; ++k)
            zero = zero && static_cast<unsigned char *>(p)[k] == 0;
        CHECK(zero);
    }
    full_collection();
}
#endif

/* A freed cell is the collector's again, whatever its user poisoned in it while
 * the object died (gc.hpp, rule 5): the core's test runtime poisons a
 * finalized object's payload until the collection frees it. The sweep's link,
 * its fill and a later allocation's zeroing write there, which under
 * AddressSanitizer would be reported if the poison stayed. (Without ASan the
 * poisoning is nothing and the test only frees and reallocates.) */
TEST(gc_frees_cells_their_user_left_poisoned)
{
    full_collection();
    const std::size_t sizes[] = {48, 400, 4096, 70000};  /* small, medium (two), run */
    for (std::size_t n : sizes) {
        void *p = nullptr;
        CHECK(snakehead::gc::allocate(n, &p) == Status::ok);
#if defined(GC_TEST_ASAN)
        ASAN_POISON_MEMORY_REGION(p, n);
#endif
    }
    full_collection();
    for (int round = 0; round < 2; ++round)
        for (std::size_t n : sizes) {
            void *p = nullptr;
            CHECK(snakehead::gc::allocate(n, &p) == Status::ok);
            bool zero = true;
            for (std::size_t k = 0; k < n; ++k)
                zero = zero && static_cast<unsigned char *>(p)[k] == 0;
            CHECK(zero);
        }
    full_collection();
}

TEST(gc_marks_through_types)
{
    full_collection();
    finalized = 0;
    const std::uint64_t base = snakehead::gc::stats().live_objects;
    {
        Holder h;
        /* a chain of 10 nodes, a large object and a polymorphic one on it, and 5 nodes of garbage */
        Node *head = make<Node>();
        h.node = head;
        Node *n = head;
        for (int i = 1; i < 10; ++i) {
            Node *next = make<Node>();
            n->left = next;
            n = next;
        }
        Big *big = make<Big>();
        Virt *virt = make<Virt>();
        Node *under_big = make<Node>();
        Node *under_virt = make<Node>();
        big->child = under_big;
        virt->child = under_virt;
        n->right = make<Node>();
        n->right->raw = big;
        head->right = make<Node>();
        head->right->raw = virt;
        for (int i = 0; i < 5; ++i)
            make<Node>()->left = head;  /* garbage pointing into the live graph */
        full_collection();
        CHECK_EQ(finalized, 5);
        /* 10 + the two holders of raw links + big, virt and their children */
        CHECK_EQ(snakehead::gc::stats().live_objects - base, 16);
        CHECK(under_big->magic == MAGIC && under_virt->magic == MAGIC && virt->check() == MAGIC);
        /* cut the chain after its fourth node: the rest goes */
        Node *fourth = head->left->left->left;
        fourth->left = nullptr;
        full_collection();
        CHECK_EQ(snakehead::gc::stats().live_objects - base, 7);  /* 4 nodes, head->right and virt with its child */
        CHECK_EQ(finalized, 5 + 9);
    }
    full_collection();
    CHECK_EQ(finalized, 5 + 16);
    CHECK_EQ(snakehead::gc::stats().live_objects, base);
}

namespace {

/* What a binding keeps about a type behind its Type's extension pointer (snakehead: a
 * Descriptor). The collector never reads it. */
struct Binding {
    const char *name;
};
const Binding seen_binding{"Seen"};

/* A type a binding's code sees: its Type's extension pointer is set. */
struct Seen : Object {
    static const Type info;
    std::uint64_t magic = MAGIC;
};

const Type Seen::info{sizeof(Seen), nullptr, nullptr, false, 6, &seen_binding};

}  // namespace

TEST(gc_keeps_the_extension_pointer_unread)
{
    full_collection();
    {
        Holder h;
        h.node = make<Node>();
        Seen *seen = make<Seen>();
        h.node->raw = seen;
        CHECK(h.node->type->extension == nullptr);  /* a type no binding sees: null by default */
        full_collection();
        /* the binding reaches its own information through the object's type */
        const auto *b = static_cast<const Binding *>(seen->type->extension);
        CHECK(b == &seen_binding);
        CHECK(std::strcmp(b->name, "Seen") == 0);
        CHECK(seen->magic == MAGIC);
    }
    full_collection();
}

TEST(gc_steps_keep_what_the_barrier_shades)
{
    full_collection();
    snakehead::gc::set_test_mode(true);
    finalized = 0;
    {
        Holder h;
        Node *a = make<Node>();
        Node *b = make<Node>();
        Node *c = make<Node>();
        Node *d = make<Node>();
        h.node = a;
        a->left = b;
        a->right = d;
        b->left = c;
        /* The first step starts the mark (the roots: a grey) and traces one object: a. */
        CHECK(snakehead::gc::collect_step() == Status::ok);
        CHECK(snakehead::gc::marking());
        /* c moves behind a, which the mark has passed: only the barrier keeps it. */
        a->right = c;
        b->left = nullptr;
        Node *young = make<Node>();  /* made during the mark: grey */
        c->left = young;
        finish_cycle();
        /* d, which a let go of after the mark passed it, floats until the next mark */
        CHECK_EQ(finalized, 0);
        CHECK(c->magic == MAGIC && young->magic == MAGIC);
        CHECK(snakehead::gc::collect_step() == Status::ok);  /* the next mark */
        finish_cycle();
        CHECK_EQ(finalized, 1);
        CHECK(c->magic == MAGIC && young->magic == MAGIC);
        h.node = nullptr;
    }
    finish_cycle();
    full_collection();
    CHECK_EQ(finalized, 5);
    snakehead::gc::set_test_mode(false);
}

TEST(gc_test_mode_catches_a_store_without_the_barrier)
{
    full_collection();
    snakehead::gc::set_test_mode(true);
    finalized = 0;
    {
        Holder h;
        Node *a = make<Node>();
        Node *b = make<Node>();
        Node *c = make<Node>();
        h.node = a;
        a->left = b;
        b->left = c;
        CHECK(snakehead::gc::collect_step() == Status::ok);  /* a traced */
        a->raw = c;      /* no barrier */
        b->left = nullptr;
        Status last = Status::ok;
        for (int i = 0; i < 1000 && snakehead::gc::marking(); ++i)
            last = snakehead::gc::collect_step();
        CHECK(last == Status::mark_missed);
        /* the check's own mark kept it: nothing live was freed */
        finish_cycle();
        CHECK_EQ(finalized, 0);
        CHECK(c->magic == MAGIC);
        a->raw = nullptr;
    }
    snakehead::gc::set_test_mode(false);
    full_collection();
    CHECK_EQ(finalized, 3);
}

TEST(gc_rescans_what_changes_without_the_barrier)
{
    full_collection();
    snakehead::gc::set_test_mode(true);
    finalized = 0;
    {
        Holder h;
        Node *a = make<Node>();
        Frame *frame = make<Frame>();
        Node *b = make<Node>();
        Node *kept = make<Node>();
        h.node = a;
        a->left = b;
        a->raw = frame;
        b->left = kept;
        CHECK(snakehead::gc::collect_step() == Status::ok);  /* a traced: b and frame grey */
        CHECK(snakehead::gc::collect_step() == Status::ok);  /* frame traced (it holds nothing yet) */
        frame->held = kept;   /* no barrier: the rescan at the mark's end finds it */
        b->left = nullptr;
        finish_cycle();
        CHECK_EQ(finalized, 0);
        CHECK(kept->magic == MAGIC);
        h.node = nullptr;
    }
    full_collection();
    CHECK_EQ(finalized, 4);
    snakehead::gc::set_test_mode(false);
}

namespace {

/* A type the collector keeps while `pending` (Type::keep), as a generator
 * suspended where a cleanup waits: rescanned, its reference stored without the
 * barrier. */
struct Pending : Object {
    static const Type info;
    Object *held = nullptr;
    bool pending = true;
    std::uint64_t magic = MAGIC;
};

void trace_pending(Object *o, Tracer &t) noexcept
{
    t.mark(static_cast<Pending *>(o)->held);
}

bool keep_pending(const Object *o) noexcept
{
    return static_cast<const Pending *>(o)->pending;
}

const Type Pending::info{sizeof(Pending), &trace_pending, &count_finalized, true, 6, nullptr, nullptr, false, nullptr,
                         &keep_pending};

std::size_t take_all_kept(Pending **out, std::size_t max) noexcept
{
    std::size_t n = 0;
    while (Object *o = snakehead::gc::take_kept()) {
        CHECK(n < max);
        if (n < max)
            out[n++] = static_cast<Pending *>(o);
    }
    return n;
}

}  // namespace

TEST(gc_hands_over_what_its_type_keeps)
{
    full_collection();
    snakehead::gc::set_test_mode(true);
    finalized = 0;
    {
        Pending *p1 = make<Pending>();
        Node *n1 = make<Node>();
        p1->held = n1;
        Pending *p2 = make<Pending>();
        Pending *p3 = make<Pending>();
        p2->held = p3;  /* p3 waits for p2 */
        Pending *p4 = make<Pending>();
        p4->pending = false;  /* freed at once */
        std::size_t cursor = 0;
        CHECK(snakehead::gc::next_keeper(cursor) == p1);
        CHECK(snakehead::gc::next_keeper(cursor) == p2);
        CHECK(snakehead::gc::next_keeper(cursor) == p3);
        CHECK(snakehead::gc::next_keeper(cursor) == nullptr);
        full_collection();
        CHECK_EQ(finalized, 1);  /* p4 */
        CHECK_EQ(snakehead::gc::kept_count(), 2);
        full_collection();  /* handed over and not taken: roots, not handed over again */
        CHECK_EQ(snakehead::gc::kept_count(), 2);
        CHECK_EQ(finalized, 1);
        CHECK(n1->magic == MAGIC && p3->magic == MAGIC);
        Pending *got[4] = {};
        CHECK_EQ(take_all_kept(got, 4), 2);
        CHECK(got[0] == p2 && got[1] == p1);  /* the last recorded first */
        CHECK_EQ(snakehead::gc::kept_count(), 0);
        p1->pending = false;
        p2->pending = false;
        /* p1, p2 and n1 freed, p3 handed over now */
        full_collection();
        CHECK_EQ(finalized, 4);
        CHECK_EQ(take_all_kept(got, 4), 1);
        CHECK(got[0] == p3);
        p3->pending = false;
        full_collection();
        CHECK_EQ(finalized, 5);
        /* a cycle of kept objects: the first recorded is handed over, the other waits */
        Pending *a = make<Pending>();
        Pending *b = make<Pending>();
        a->held = b;
        b->held = a;
        full_collection();
        CHECK_EQ(take_all_kept(got, 4), 1);
        CHECK(got[0] == a);
        a->pending = false;
        full_collection();
        CHECK_EQ(take_all_kept(got, 4), 1);
        CHECK(got[0] == b);
        b->pending = false;
        full_collection();
        CHECK_EQ(finalized, 7);
    }
    snakehead::gc::set_test_mode(false);
}

/* : a finish that hands a kept object over marks it grey and leaves the mark open; what it
 * reaches is traced by the collector's steps, not drained in the pause. In test mode a step
 * traces one object, so the chain below takes a step a node between the hand-over and the
 * sweep. (Before the finish drained the chain and the sweep started at once.) */
TEST(gc_marks_what_a_kept_object_reaches_in_steps)
{
    full_collection();
    snakehead::gc::set_test_mode(true);
    {
        constexpr std::size_t length = 64;
        Pending *p = make<Pending>();
        Node *first = nullptr;
        for (std::size_t i = 0; i < length; ++i) {
            Node *n = make<Node>();
            n->raw = first;  /* traced without the barrier, as a generator frame's field is */
            first = n;
        }
        p->held = first;
        /* Steps until the finish hands the kept object over. */
        std::size_t steps = 0;
        while (snakehead::gc::kept_count() == 0 && steps < 100000) {
            CHECK(!snakehead::gc::sweeping());
            CHECK(snakehead::gc::collect_step() == Status::ok);
            ++steps;
        }
        CHECK_EQ(snakehead::gc::kept_count(), 1);
        /* Still marking: the kept object's graph waits for the steps. */
        CHECK(snakehead::gc::marking());
        CHECK(!snakehead::gc::sweeping());
        std::size_t after = 0;
        while (!snakehead::gc::sweeping() && after < 100000) {
            CHECK(snakehead::gc::collect_step() == Status::ok);
            ++after;
        }
        CHECK(snakehead::gc::sweeping());
        CHECK(after >= length);  /* one object a step: the chain was traced step by step */
        Node *n = first;
        std::size_t seen = 0;
        while (n != nullptr) {
            CHECK(n->magic == MAGIC);  /* the sweep kept the whole chain */
            n = static_cast<Node *>(n->raw);
            ++seen;
        }
        CHECK_EQ(seen, length);
        Pending *got[1] = {};
        CHECK_EQ(take_all_kept(got, 1), 1);
        CHECK(got[0] == p);
        p->pending = false;
        full_collection();
    }
    snakehead::gc::set_test_mode(false);
}

namespace {

/* A dropped generator, with a finalizer of its own, so that a test can count its
 * finalizers apart from the garbage's. */
int dropped_finalized = 0;

void count_dropped(Object *) noexcept
{
    ++dropped_finalized;
}

struct Dropped : Object {
    static const Type info;
    Object *held = nullptr;
    bool pending = true;
};

void trace_dropped(Object *o, Tracer &t) noexcept
{
    t.mark(static_cast<Dropped *>(o)->held);
}

bool keep_dropped(const Object *o) noexcept
{
    return static_cast<const Dropped *>(o)->pending;
}

const Type Dropped::info{sizeof(Dropped), &trace_dropped, &count_dropped, true, 7, nullptr, nullptr, false, nullptr,
                         &keep_dropped};

constexpr std::size_t many_dropped = 10000;

/* many_dropped dropped generators, each holding a node, then garbage enough for a mark to be
 * due (at least 4 MiB allocated). */
void drop_many() noexcept
{
    for (std::size_t i = 0; i < many_dropped; ++i) {
        Dropped *d = make<Dropped>();
        d->held = make<Node>();
    }
    for (std::size_t i = 0; i < 140000; ++i)
        (void)make<Node>();
}

/* What the runtime does with them: closes every one handed over (pending no more); whole
 * collections then free them. How many were taken. */
std::size_t close_all_dropped() noexcept
{
    std::size_t n = 0;
    while (Object *o = snakehead::gc::take_kept()) {
        static_cast<Dropped *>(o)->pending = false;
        ++n;
    }
    return n;
}

}  // namespace

/* : a finish hands over every kept object whose graph fits its budget, not one: 10k dropped
 * generators (a scene unload) are handed over in one mark in far fewer steps than 10k (before,
 * one a finish and one finish a step: 10k+1 steps), and all their finalizers run once they are
 * closed (SPEC 8.1: at the collection after the one that found them). */
TEST(gc_hands_over_many_kept_objects_in_few_steps)
{
    full_collection();
    dropped_finalized = 0;
    drop_many();
    /* a box already over resets what the steps pace by: the steps below get their least budget
     * (256 objects), not one for all that was just allocated */
    (void)snakehead::gc::collect_until(0);
    std::size_t steps = 0;
    while (!snakehead::gc::sweeping() && steps < 100000) {
        CHECK(snakehead::gc::collect_step() == Status::ok);
        ++steps;
    }
    CHECK(snakehead::gc::sweeping());
    /* (256 objects a step: 20k objects to trace for them, about 80 steps) */
    CHECK(steps < many_dropped / 16);
    CHECK_EQ(snakehead::gc::kept_count(), many_dropped);
    CHECK_EQ(dropped_finalized, 0);
    finish_cycle();
    CHECK_EQ(close_all_dropped(), many_dropped);
    full_collection();
    full_collection();
    CHECK_EQ(dropped_finalized, static_cast<int>(many_dropped));
    CHECK_EQ(snakehead::gc::kept_count(), 0);
}

/* : the same in a time box: every finish counts in the report, not only the last. */
TEST(gc_box_reports_every_finish)
{
    full_collection();
    dropped_finalized = 0;
    drop_many();
    snakehead::gc::BoxReport rep;
    for (int k = 0; k < 16 && !rep.finished_mark; ++k)
        CHECK(snakehead::gc::collect_until(snakehead::gc::now_ns() + 10'000'000'000LL, &rep) == Status::ok);
    CHECK(rep.finished_mark);
    CHECK_EQ(rep.objects_handed_over, many_dropped);
    CHECK_EQ(snakehead::gc::kept_count(), many_dropped);
    /* the first finish, the ones that went on handing over, and the final pass */
    CHECK(rep.finishes >= 2);
    CHECK(rep.finishes < many_dropped / 16);
    CHECK(rep.finish_mark_ns >= rep.longest_finish_ns);
    CHECK(rep.longest_finish_ns >= 0);
    CHECK(rep.used_ns >= rep.finish_mark_ns);
    finish_cycle();
    CHECK_EQ(close_all_dropped(), many_dropped);
    full_collection();
    full_collection();
    CHECK_EQ(dropped_finalized, static_cast<int>(many_dropped));
}

namespace {

int finalizer_checks = 0;

void finalizer_tries_what_it_may_not(Object *) noexcept
{
    ++finalized;
    CHECK(snakehead::gc::in_finalizer());
    Root r;
    CHECK(snakehead::gc::link_root(&r) == Status::in_finalizer);
#if defined(SNAKEHEAD_GC_DEBUG)
    void *p = nullptr;
    CHECK(snakehead::gc::allocate(32, &p) == Status::in_finalizer);
#endif
    ++finalizer_checks;
}

struct Strict : Object {
    static const Type info;
    std::uint64_t magic = MAGIC;
};

const Type Strict::info{sizeof(Strict), nullptr, &finalizer_tries_what_it_may_not, false, 5};

}  // namespace

TEST(gc_finalizes_the_unreached_once)
{
    full_collection();
    finalized = 0;
    finalizer_checks = 0;
    {
        Holder h;
        Node *kept = make<Node>();
        h.node = kept;
        for (int i = 0; i < 4; ++i)
            make<Strict>();
        CHECK(!snakehead::gc::in_finalizer());
        full_collection();
        CHECK_EQ(finalizer_checks, 4);
        CHECK_EQ(finalized, 4);
        CHECK(!snakehead::gc::in_finalizer());
        full_collection();  /* not again */
        CHECK_EQ(finalized, 4);
        CHECK(kept->magic == MAGIC);
    }
    full_collection();
    CHECK_EQ(finalized, 5);
}

namespace {

constexpr int TABLE = 64;

struct Table {
    Node *slots[TABLE] = {};
};

void trace_table(Tracer &t, void *data) noexcept
{
    for (Node *n : static_cast<Table *>(data)->slots)
        t.mark(n);
}

}  // namespace

TEST(gc_root_tracers_keep_their_objects)
{
    full_collection();
    finalized = 0;
    Table table;
    CHECK(snakehead::gc::add_root_tracer(&trace_table, &table) == Status::ok);
    for (Node *&slot : table.slots) {
        slot = make<Node>();
        slot->left = make<Node>();
    }
    full_collection();
    CHECK_EQ(finalized, 0);
    for (int i = 0; i < TABLE; i += 2)
        table.slots[i] = nullptr;
    full_collection();
    CHECK_EQ(finalized, TABLE);
    snakehead::gc::remove_root_tracer(&trace_table, &table);
    snakehead::gc::remove_root_tracer(&trace_table, &table);  /* none left: nothing happens */
    full_collection();
    CHECK_EQ(finalized, 2 * TABLE);
}

TEST(gc_runs_only_at_an_idle_point)
{
    full_collection();
    const std::uint64_t collections = snakehead::gc::stats().collections;
    snakehead::gc::set_unrooted_frames(1);
    CHECK(snakehead::gc::collect() == Status::not_idle);
    CHECK(snakehead::gc::collect_step() == Status::not_idle);
    CHECK_EQ(snakehead::gc::stats().collections, collections);
    snakehead::gc::set_unrooted_frames(0);
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK_EQ(snakehead::gc::stats().collections, collections + 1);
}

TEST(gc_reports_a_header_out_of_place)
{
    void *p = nullptr;
    CHECK(snakehead::gc::allocate(64, &p) == Status::ok);
    auto *header = reinterpret_cast<Object *>(static_cast<char *>(p) + 16);
    const Type *type = &Node::info;
    std::memcpy(static_cast<void *>(header), &type, sizeof type);
    CHECK(snakehead::gc::adopt(p, header) == Status::bad_layout);
    std::memset(p, 0, 64);
    full_collection();
}

TEST(gc_churn)
{
    full_collection();
    finalized = 0;
    const std::uint64_t base = snakehead::gc::stats().live_objects;
    const std::uint64_t collections = snakehead::gc::stats().collections;
    Table table;
    CHECK(snakehead::gc::add_root_tracer(&trace_table, &table) == Status::ok);
    int made = 0;
    std::uint64_t serial = 0;
    for (int step = 0; step < 14000; ++step) {
        /* the last 1500 steps in test mode: every mark checked */
        snakehead::gc::set_test_mode(step >= 12500);
        /* garbage: a chain, a large object and a polymorphic one */
        Node *g = make<Node>();
        for (int i = 0; i < 6; ++i) {
            Node *n = make<Node>();
            n->left = g;
            g = n;
        }
        Big *big = make<Big>();
        big->child = g;
        Virt *virt = make<Virt>();
        virt->child = g;
        made += 9;
        /* A kept node replaces the oldest slot. Its right links go only to newer
         * nodes, so what the table reaches is among the last TABLE kept nodes and
         * their left nodes, which move between them (never copied). */
        Node *keep = make<Node>();
        keep->value = ++serial;
        ++made;
        if (step % 3 == 0) {
            keep->left = make<Node>();
            ++made;
        }
        const int i = step % TABLE;
        Node *other = table.slots[(i * 7 + 3) % TABLE];
        Node *third = table.slots[(i * 13 + 5) % TABLE];
        if (other != nullptr) {
            if (keep->left.get() == nullptr) {
                keep->left = other->left;  /* moved to the new node */
                other->left = nullptr;
            }
            other->right = keep;  /* a store into an old node: the barrier */
            if (third != nullptr && third != other && other->left.get() == nullptr) {
                other->left = third->left;  /* moved between two old nodes */
                third->left = nullptr;
            }
        }
        table.slots[i] = keep;
        /* every kept node is intact */
        bool intact = true;
        for (Node *n : table.slots)
            for (Node *m = n; m != nullptr && intact; m = m->right.get())
                intact = m->magic == MAGIC && (m->left.get() == nullptr || m->left->magic == MAGIC);
        CHECK(intact);
        if (!intact)
            break;
        const Status st = snakehead::gc::collect_step();
        CHECK(st == Status::ok);
        if (st != Status::ok)
            break;
    }
    snakehead::gc::set_test_mode(false);
    CHECK(snakehead::gc::stats().collections - collections >= 3);
    full_collection();
    full_collection();
    /* bounded: what the table reaches, not what was made */
    CHECK(snakehead::gc::stats().live_objects - base < 1000);
    for (Node *&slot : table.slots)
        slot = nullptr;
    snakehead::gc::remove_root_tracer(&trace_table, &table);
    full_collection();
    CHECK_EQ(snakehead::gc::stats().live_objects, base);
    CHECK_EQ(finalized, made);
}

/* step_wanted() (a safe point's question, Snakehead SPEC.md 10, 0.2): true before the first
 * step; after a step with nothing to do, false until as much was allocated as makes a mark due
 * (at least 1 MiB); while a cycle is under way (here its sweep: the mark of so small a heap ends
 * in the step that starts it), true again 64 KiB on. */
TEST(gc_step_wanted_paces_safe_points)
{
    snakehead::gc::Heap heap;
    snakehead::gc::Heap::Scope here(heap);
    Holder keep;
    CHECK(snakehead::gc::step_wanted());
    CHECK(snakehead::gc::collect_step() == Status::ok);
    finish_cycle();
    CHECK(snakehead::gc::collect_step() == Status::ok);
    CHECK(!snakehead::gc::step_wanted());
    const std::uint64_t start = snakehead::gc::allocated_bytes();
    while (!snakehead::gc::step_wanted())
        keep.node = make<Node>();
    const std::uint64_t until_due = snakehead::gc::allocated_bytes() - start;
    /* (to a few cells: a run of them is counted as it is taken) */
    CHECK(until_due >= (std::uint64_t{1} << 20) - 8 * sizeof(Node) && until_due <= (std::uint64_t{1} << 20) + 8 * sizeof(Node));
    CHECK(snakehead::gc::collect_step() == Status::ok);
    CHECK(snakehead::gc::marking() || snakehead::gc::sweeping());
    CHECK(!snakehead::gc::step_wanted());
    const std::uint64_t marked_at = snakehead::gc::allocated_bytes();
    while (!snakehead::gc::step_wanted())
        keep.node = make<Node>();
    const std::uint64_t until_step = snakehead::gc::allocated_bytes() - marked_at;
    CHECK(until_step >= 64 * 1024 - 8 * sizeof(Node) && until_step <= 64 * 1024 + 8 * sizeof(Node));
    finish_cycle();
}

/* A safe point that may take no step (a frame under way is not rooted) lowers the flag alone
 * (decline_step()): the step stays due, and one of the next few allocations and the end of an unrooted frame ask for it
 * again; request_mark() asks at once; the flag follows a switch of heaps. */
TEST(gc_a_step_put_off_is_asked_for_again)
{
    snakehead::gc::Heap heap;
    snakehead::gc::Heap::Scope here(heap);
    Holder keep;
    CHECK(snakehead::gc::step_due());
    for (int i = 0; i < 3; ++i) {
        snakehead::gc::decline_step();
        CHECK(!snakehead::gc::step_wanted() && snakehead::gc::step_due());
        for (int n = 0; n < 8; ++n)
            keep.node = make<Node>();
        CHECK(snakehead::gc::step_wanted());
        /* with no allocation between: as the unrooted frame ends */
        snakehead::gc::set_unrooted_frames(1);
        snakehead::gc::decline_step();
        CHECK(!snakehead::gc::step_wanted());
        snakehead::gc::set_unrooted_frames(0);
        CHECK(snakehead::gc::step_wanted());
        /* where nothing is rooted, not for 16 KiB more */
        const std::uint64_t before = snakehead::gc::allocated_bytes();
        snakehead::gc::postpone_step();
        CHECK_EQ(snakehead::gc::allocated_bytes(), before);
        while (!snakehead::gc::step_wanted())
            keep.node = make<Node>();
        const std::uint64_t n = snakehead::gc::allocated_bytes() - before;
        CHECK(n >= 16 * 1024 - 8 * sizeof(Node) && n <= 16 * 1024 + 8 * sizeof(Node));
    }
    CHECK(snakehead::gc::collect_step() == Status::ok);
    finish_cycle();
    CHECK(snakehead::gc::collect_step() == Status::ok);
    CHECK(!snakehead::gc::step_wanted());
    {
        /* a new heap's first step is due; back here none is, which the first safe point finds */
        snakehead::gc::Heap other;
        snakehead::gc::Heap::Scope there(other);
        CHECK(snakehead::gc::step_wanted() && snakehead::gc::step_due());
    }
    CHECK(!snakehead::gc::step_due());
    snakehead::gc::decline_step();
    CHECK(!snakehead::gc::step_wanted());
    const std::uint64_t before = snakehead::gc::allocated_bytes();
    snakehead::gc::request_mark();
    CHECK(snakehead::gc::step_wanted() && snakehead::gc::step_due());
    CHECK_EQ(snakehead::gc::allocated_bytes(), before);
    snakehead::gc::set_test_mode(true);
    snakehead::gc::postpone_step();
    CHECK(snakehead::gc::step_due());
    snakehead::gc::set_test_mode(false);
    finish_cycle();
}

/* A mark ends while the program allocates, between its steps, more than a step traces: each new
 * object is grey and each link of it logged. Every object here stays reached (a chain a root
 * holds), as in a program that builds a tree; the budget's doubling ends the mark. */
TEST(gc_a_mark_ends_while_allocation_outruns_its_steps)
{
    snakehead::gc::Heap heap;
    snakehead::gc::Heap::Scope here(heap);
    Holder keep;
    /* a chain first, of a little over 1 MiB, with a step every 1000 links: the one that starts
     * the mark has a small budget, and the mark goes on */
    for (int i = 0; i < 40000 && !snakehead::gc::marking(); ++i) {
        Node *n = make<Node>();
        n->left = keep.node;
        keep.node = n;
        if (i % 1000 == 999)
            CHECK(snakehead::gc::collect_step() == Status::ok);
    }
    CHECK(snakehead::gc::marking());
    int steps = 0;
    while (snakehead::gc::marking() && steps < 4000) {
        /* 128 KiB of new links between two steps: more than a step's budget (one object per 16
         * bytes) traces of them and of what they log */
        const std::uint64_t until = snakehead::gc::allocated_bytes() + 128 * 1024;
        while (snakehead::gc::allocated_bytes() < until) {
            Node *n = make<Node>();
            n->left = keep.node;
            n->right = keep.node;
            keep.node = n;
        }
        CHECK(snakehead::gc::collect_step() == Status::ok);
        ++steps;
    }
    CHECK(!snakehead::gc::marking());
    CHECK(steps < 400);
    finish_cycle();
}

/* A page the sweep found with nothing left in it is taken whole, not cell by cell (vacate_page()
 * in gc.cpp), and may still wait to be taken when a later sweep starts: what is made in it before
 * that sweep comes to it, its first cell too, is kept by the sweep. */
TEST(gc_a_vacant_page_taken_before_the_next_sweep_reaches_it)
{
    snakehead::gc::Heap heap;
    snakehead::gc::Heap::Scope here(heap);
    static const Type plain{0, nullptr};
    Holder keep, held;
    /* (as much stays live as is dropped: no more vacant pages than that are kept) */
    constexpr std::uint64_t live = 80000;
    for (std::uint64_t i = 0; i < live; ++i) {
        Node *n = make<Node>();
        n->left = held.node;
        held.node = n;
    }
    for (std::uint64_t i = 0; i < live; ++i)
        make<Node>();
    full_collection();
    CHECK_EQ(snakehead::gc::stats().live_objects, live);
    const auto pages = snakehead::gc::stats().pages;
    CHECK(pages > 20);
    /* a mark made due by objects of another size, and its end: a sweep with every page to come */
    for (int i = 0; i < 200000 && !snakehead::gc::sweeping(); ++i) {
        void *cell = nullptr;  /* (over small_max: it takes no vacant page) */
        CHECK(snakehead::gc::allocate(3000, &cell) == Status::ok);
        const Type *type = &plain;
        std::memcpy(cell, &type, sizeof type);
        CHECK(snakehead::gc::adopt(cell, static_cast<Object *>(cell)) == Status::ok);
        if (i % 100 == 99)
            CHECK(snakehead::gc::collect_step() == Status::ok);
    }
    CHECK(snakehead::gc::sweeping());
    constexpr std::uint64_t links = 20000;
    for (std::uint64_t i = 0; i < links; ++i) {
        Node *n = make<Node>();
        n->value = i;
        n->left = keep.node;
        keep.node = n;
    }
    while (snakehead::gc::sweeping())
        CHECK(snakehead::gc::collect_step() == Status::ok);
    /* (what a sweep freed under the chain would be made again here) */
    for (int i = 0; i < 40000; ++i)
        make<Node>()->value = ~std::uint64_t{0};
    std::uint64_t at = links;
    for (const Node *n = keep.node; n != nullptr; n = n->left) {
        --at;
        if (n->magic != MAGIC || n->value != at)
            break;
    }
    CHECK_EQ(at, 0u);
    keep.node = nullptr;
    held.node = nullptr;
    full_collection();
    CHECK_EQ(snakehead::gc::stats().live_objects, 0u);
}

/* The pages of lists of one size, all dropped, serve the next size, and those past what is live go back: a program whose
 * phases each have a size of their own does not keep the pages of every phase. */
TEST(gc_vacant_pages_serve_another_size)
{
    snakehead::gc::Heap heap;
    snakehead::gc::Heap::Scope here(heap);
    static const Type plain{0, nullptr};
    std::size_t most = 0;
    for (std::size_t bytes = 272; bytes <= snakehead::gc::small_max; bytes += 16) {
        for (std::size_t made = 0; made < std::size_t{8} << 20; made += bytes) {
            void *cell = nullptr;
            CHECK(snakehead::gc::allocate(bytes, &cell) == Status::ok);
            bool zero = true;
            for (std::size_t i = 0; i < bytes; ++i)
                zero = zero && static_cast<unsigned char *>(cell)[i] == 0;
            CHECK(zero);
            std::memset(static_cast<char *>(cell) + sizeof(Object), 0xff, bytes - sizeof(Object));
            const Type *type = &plain;
            std::memcpy(cell, &type, sizeof type);
            CHECK(snakehead::gc::adopt(cell, static_cast<snakehead::gc::Object *>(cell)) == Status::ok);
        }
        full_collection();
        CHECK_EQ(snakehead::gc::stats().live_objects, 0u);
        most = std::max(most, static_cast<std::size_t>(snakehead::gc::stats().pages));
    }
    CHECK(most * snakehead::gc::page_size <= std::size_t{12} << 20);
}

/* The same where one object in many outlives its phase: its page is not free as a whole at the phase's end, and is once
 * that object dies too. (It then stayed with its class for good: 1.6 GB of pages with nothing in them.) */
TEST(gc_pages_that_die_in_two_steps_are_vacant)
{
    static const Type plain{0, nullptr};
    for (const std::size_t each : {std::size_t{1000}, std::size_t{50}}) {
        snakehead::gc::Heap heap;
        snakehead::gc::Heap::Scope here(heap);
        struct Kept : Root {
            std::vector<snakehead::gc::Object *> now, before;
        } kept;
        kept.trace_root = [](const Root *r, Tracer &t) noexcept {
            for (const auto *v : {&static_cast<const Kept *>(r)->now, &static_cast<const Kept *>(r)->before})
                for (snakehead::gc::Object *o : *v)
                    t.mark(o);
        };
        CHECK(snakehead::gc::link_root(&kept) == Status::ok);
        std::size_t most = 0;
        for (std::size_t bytes = 16; bytes <= snakehead::gc::small_max; bytes += bytes < 256 ? 48 : 16) {
            kept.before.swap(kept.now);
            kept.now.clear();
            std::size_t n = 0;
            for (std::size_t made = 0; made < std::size_t{8} << 20; made += bytes, ++n) {
                void *cell = nullptr;
                CHECK(snakehead::gc::allocate(bytes, &cell) == Status::ok);
                const Type *type = &plain;
                std::memcpy(cell, &type, sizeof type);
                CHECK(snakehead::gc::adopt(cell, static_cast<snakehead::gc::Object *>(cell)) == Status::ok);
                if (n % each == 0)
                    kept.now.push_back(static_cast<snakehead::gc::Object *>(cell));
            }
            full_collection();
            most = std::max(most, static_cast<std::size_t>(snakehead::gc::stats().pages));
        }
        kept.now.clear();
        kept.before.clear();
        full_collection();
        CHECK_EQ(snakehead::gc::stats().live_objects, 0u);
        CHECK(snakehead::gc::stats().pages * snakehead::gc::page_size <= std::size_t{1} << 20);
        /* (a phase's pages, those of the one before that hold an object, and what goes back at a sweep's end) */
        CHECK(most * snakehead::gc::page_size <= std::size_t{28} << 20);
        CHECK(!snakehead::gc::over_heap_limit());
        snakehead::gc::unlink_root(&kept);
    }
}

/* The last word of a page's bitmap has bits past its last cell: the cells a class holds there are no reason to pass by an
 * object at the start of the page behind it. (One was freed while in use, where the pages of a class lie side by side.) */
TEST(gc_held_cells_at_a_page_end_hide_no_object_of_the_next)
{
    for (const std::size_t bytes : {std::size_t{48}, std::size_t{80}, std::size_t{112}, std::size_t{208}, std::size_t{400}}) {
        snakehead::gc::Heap heap;
        snakehead::gc::Heap::Scope here(heap);
        static const Type plain{0, nullptr};
        struct Kept : Root {
            std::vector<snakehead::gc::Object *> all;
        } kept;
        kept.trace_root = [](const Root *r, Tracer &t) noexcept {
            for (snakehead::gc::Object *o : static_cast<const Kept *>(r)->all)
                t.mark(o);
        };
        CHECK(snakehead::gc::link_root(&kept) == Status::ok);
        const std::size_t pages = 4 * snakehead::gc::page_size / bytes;
        for (std::size_t n = 0; n < pages; ++n) {
            void *cell = nullptr;
            CHECK(snakehead::gc::allocate(bytes, &cell) == Status::ok);
            const Type *type = &plain;
            std::memcpy(cell, &type, sizeof type);
            CHECK(snakehead::gc::adopt(cell, static_cast<snakehead::gc::Object *>(cell)) == Status::ok);
            kept.all.push_back(static_cast<snakehead::gc::Object *>(cell));
            if (n % 7 == 0 || n * bytes % snakehead::gc::page_size > snakehead::gc::page_size - 70 * bytes) {
                full_collection();
                CHECK_EQ(snakehead::gc::stats().live_objects, kept.all.size());
            }
        }
        snakehead::gc::unlink_root(&kept);
    }
}

/* A step without a time box doubles its budget as a sweep goes on, which is for the pages it looks at: of the pages with
 * nothing left it gives back a few, each a call of the system's. */
TEST(gc_vacant_pages_go_back_a_few_a_step)
{
    snakehead::gc::Heap heap;
    snakehead::gc::Heap::Scope here(heap);
    static const Type plain{0, nullptr};
    for (std::size_t made = 0; made < std::size_t{96} << 20; made += 512) {
        void *cell = nullptr;
        CHECK(snakehead::gc::allocate(512, &cell) == Status::ok);
        const Type *type = &plain;
        std::memcpy(cell, &type, sizeof type);
        CHECK(snakehead::gc::adopt(cell, static_cast<snakehead::gc::Object *>(cell)) == Status::ok);
    }
    /* (the vacant pages are among the spare bytes, as they are now) */
    std::uint64_t most = 0, highest = 0, before = 0;
    for (int k = 0; k < 100000; ++k) {
        CHECK(snakehead::gc::collect_step() == Status::ok);
        const std::uint64_t now = snakehead::gc::stats().spare_bytes / snakehead::gc::page_size;
        if (now < before)
            most = std::max(most, before - now);
        highest = std::max(highest, now);
        if (now <= 16 && highest > 1000)
            break;
        before = now;
    }
    CHECK(highest > 1000);
    CHECK(before <= 100);
    CHECK(most > 0 && most <= 32);
}

/* A root may name an object that release() gave back, until its slot is written again (a shadow frame's): no mark takes
 * it for an object, neither while its class holds the cell nor after the cell is taken again with others; and the
 * object made in it since is marked and traced as any. */
struct Link : Object {  /* (no finalizer: release() takes none with one) */
    static const Type info;
    Link *left = nullptr;
};
void trace_link(Object *o, Tracer &t) noexcept { t.mark(static_cast<Link *>(o)->left); }
const Type Link::info{sizeof(Link), trace_link};
struct LinkHolder : Root {
    Link *node = nullptr;
    LinkHolder() noexcept
    {
        trace_root = [](const Root *r, Tracer &t) noexcept { t.mark(static_cast<const LinkHolder *>(r)->node); };
        CHECK(snakehead::gc::link_root(this) == Status::ok);
    }
    ~LinkHolder() { snakehead::gc::unlink_root(this); }
};

TEST(gc_a_released_cell_that_a_root_names)
{
    snakehead::gc::Heap heap;
    snakehead::gc::Heap::Scope here(heap);
    LinkHolder stale, keep, found;
    for (int round = 0; round < 3; ++round) {
        /* (0: in the cells its class has now; 1: in a word it left; 2: the same, taken again while a mark is under way) */
        stale.node = make<Link>();
        void *const cell = stale.node;
        for (int i = 0; i < (round == 0 ? 3 : 5000); ++i) {
            Link *n = make<Link>();
            n->left = keep.node;
            keep.node = n;
        }
        const std::uint64_t live = [&] { std::uint64_t n = 0; for (Link *x = keep.node; x != nullptr; x = x->left) ++n; return n; }();
        std::memset(static_cast<void *>(stale.node), 0xee, sizeof(Link));
        snakehead::gc::release(stale.node);
        if (round < 2) {
            full_collection();
            CHECK_EQ(snakehead::gc::stats().live_objects, live);
            make<Link>();
            full_collection();  /* (its class holds the cell, or others of its page) */
            CHECK(snakehead::gc::stats().live_objects <= live + 1);
        } else {
            snakehead::gc::request_mark();
            CHECK(snakehead::gc::collect_step() == Status::ok);
            for (int i = 0; i < 20000 && found.node == nullptr; ++i) {
                Link *child = make<Link>(), *n = make<Link>();
                n->left = child;
                if (static_cast<void *>(n) == cell)
                    found.node = n;
                if (i % 16 == 0)
                    CHECK(snakehead::gc::collect_step() == Status::ok);
            }
            full_collection();
            full_collection();
            if (found.node != nullptr) {
                Link *const child = found.node->left;
                for (int i = 0; i < 5000; ++i)
                    CHECK(static_cast<void *>(make<Link>()) != static_cast<void *>(child));
            }
        }
        stale.node = nullptr;
    }
}

/* The same cell, marked through that root and then handed out while the mark is still under way: the object made in it is
 * white as any new one, so that what its constructor stored, which no barrier saw, is traced. */
TEST(gc_a_released_cell_marked_and_handed_out_again)
{
    snakehead::gc::Heap heap;
    snakehead::gc::Heap::Scope here(heap);
    LinkHolder stale, keep, found;  /* (the last linked is asked first: the stale one is on top of the grey objects) */
    for (int i = 0; i < 100000; ++i) {
        Link *n = make<Link>();
        n->left = keep.node;
        keep.node = n;
    }
    int again = 0;
    for (int round = 0; round < 8; ++round) {
        full_collection();
        Link *const child = make<Link>();  /* (in no root: a local that is put into the new object) */
        stale.node = make<Link>();
        void *const cell = stale.node;
        snakehead::gc::release(stale.node);
        snakehead::gc::request_mark();
        (void)snakehead::gc::collect_until(0);  /* (the next step's budget is its least) */
        CHECK(snakehead::gc::collect_step() == Status::ok);
        CHECK(snakehead::gc::marking());  /* (the long list is still to trace) */
        found.node = nullptr;
        for (int i = 0; i < 64 && found.node == nullptr; ++i) {
            void *p = nullptr;
            CHECK(snakehead::gc::allocate(sizeof(Link), &p) == Status::ok);
            Link *const n = new (p) Link;
            n->type = &Link::info;
            n->left = child;
            CHECK(snakehead::gc::adopt(p, n) == Status::ok);
            if (p == cell) {
                found.node = n;
                again += 1;
            }
        }
        stale.node = nullptr;
        for (int i = 0; i < 1000 && snakehead::gc::marking(); ++i)
            CHECK(snakehead::gc::collect_step() == Status::ok);
        if (found.node != nullptr) {
            finish_cycle();
            for (int i = 0; i < 300; ++i)
                CHECK(static_cast<void *>(make<Link>()) != static_cast<void *>(child));
        }
    }
    CHECK(again > 0);
}

/* Runs of pages of many lengths go back to the range and are taken again: each object's memory is
 * zero when it is made and is no other live object's. */
TEST(gc_runs_taken_again_are_zero_and_apart)
{
    constexpr std::size_t held = 40;
    unsigned seed = 1;
    for (int round = 0; round < 12; ++round) {
        snakehead::gc::Heap heap;  /* (its end gives every run back) */
        snakehead::gc::Heap::Scope here(heap);
        unsigned char *at[held];
        std::size_t size[held];
        for (std::size_t i = 0; i < held; ++i) {
            seed = seed * 1103515245u + 12345u;
            size[i] = 20000 + (seed >> 8) % 600000;
            void *p = nullptr;
            CHECK(snakehead::gc::allocate(size[i], &p) == Status::ok);
            at[i] = static_cast<unsigned char *>(p);
            bool zero = true;
            for (std::size_t k = 0; k < size[i]; ++k)
                zero = zero && at[i][k] == 0;
            CHECK(zero);
            std::memset(p, static_cast<int>(i + 1), size[i]);
        }
        bool own = true;
        for (std::size_t i = 0; i < held; ++i)
            for (std::size_t k = 0; k < size[i]; ++k)
                own = own && at[i][k] == i + 1;
        CHECK(own);
    }
}
