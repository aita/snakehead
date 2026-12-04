/*
 * Adopting a heap (execution model v5, V5-6): a job fills a heap of its own on
 * a worker thread and seals it; the main thread's heap adopts it. The adopted
 * objects stay where they are and become the main heap's: its collector keeps
 * what it reaches of them and frees and finalizes the rest, during a mark or a
 * sweep under way too; the job's heap is left empty.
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
#include <new>
#include <thread>

using snakehead::gc::Heap;
using snakehead::gc::Object;
using snakehead::gc::Ref;
using snakehead::gc::Status;
using snakehead::gc::Tracer;
using snakehead::gc::Type;

namespace {

constexpr std::uint64_t MAGIC = 0xad0b7edULL;

/* finalized objects (of every heap: only one thread finalizes at a time here) */
int finalized = 0;

void count_finalized(Object *) noexcept
{
    ++finalized;
}

struct Node : Object {
    static const Type info;
    Ref<Node> next;
    Ref<Object> payload;  /* a medium or a run-sized object */
    std::uint64_t magic = MAGIC;
    std::uint64_t value = 0;
};

void trace_node(Object *o, Tracer &t) noexcept
{
    auto *n = static_cast<Node *>(o);
    n->next.trace(t);
    n->payload.trace(t);
}

const Type Node::info{sizeof(Node), &trace_node, &count_finalized, false, 1};

/* large objects: one of a medium class, one with a run of pages of its own */
struct Medium : Object {
    std::uint64_t magic = MAGIC;
    char bytes[1000];
};
struct Huge : Object {
    std::uint64_t magic = MAGIC;
    char bytes[100000];
};
const Type medium_info{sizeof(Medium), nullptr, &count_finalized, false, 2};
const Type huge_info{sizeof(Huge), nullptr, &count_finalized, false, 3};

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

/* One root of the current heap, traced by a root tracer. */
struct Holder {
    Object *held = nullptr;
};

void trace_holder(Tracer &t, void *data) noexcept
{
    t.mark(static_cast<Holder *>(data)->held);
}

/* What a job's thread made and saw. */
struct Job {
    Heap heap;
    Node *result = nullptr;
    int failures = 0;
    Status sealed = Status::ok;
    int garbage = 0;  /* objects made and dropped (freed by the seal's collection) */
};

/* A job: a chain of `length` nodes (every 8th with a medium payload, the first
 * with a huge one) kept, and garbage beside it, then the seal. */
void run_job(Job &job, int length, bool seal) noexcept
{
    Heap::Scope scope(job.heap);
    Holder keep;
    if (snakehead::gc::add_root_tracer(&trace_holder, &keep) != Status::ok)
        job.failures += 1;
    Node *head = nullptr;
    for (int i = 0; i < length; ++i) {
        Node *n = make<Node>(&Node::info);
        Node *g = make<Node>(&Node::info);  /* garbage */
        job.garbage += 1;
        if (n == nullptr || g == nullptr) {
            job.failures += 1;
            break;
        }
        n->value = static_cast<std::uint64_t>(length - i);
        n->next = head;
        if (i % 8 == 0)
            n->payload = make<Medium>(&medium_info);
        head = n;
        keep.held = head;
    }
    if (head != nullptr)
        head->payload = make<Huge>(&huge_info);
    job.result = head;
    if (seal)
        job.sealed = snakehead::gc::seal_heap();
    snakehead::gc::remove_root_tracer(&trace_holder, &keep);
}

/* The chain's nodes intact: `length` of them, values 1.. in order, payloads where they belong. */
int check_chain(const Node *head, int length) noexcept
{
    int bad = 0, count = 0;
    for (const Node *n = head; n != nullptr; n = n->next.get()) {
        count += 1;
        if (n->magic != MAGIC || n->value != static_cast<std::uint64_t>(count))
            bad += 1;
        if (count == 1 && (n->payload.get() == nullptr || static_cast<const Huge *>(n->payload.get())->magic != MAGIC))
            bad += 1;
        if (count > 1 && (length - count) % 8 == 0 &&
            (n->payload.get() == nullptr || static_cast<const Medium *>(n->payload.get())->magic != MAGIC))
            bad += 1;
    }
    return bad + (count == length ? 0 : 1);
}

int count_chain(const Node *head) noexcept
{
    int count = 0;
    for (const Node *n = head; n != nullptr; n = n->next.get())
        count += n->magic == MAGIC ? 1 : 1000000;
    return count;
}

/* How the main heap stands when it adopts. */
enum class When { idle, marking, sweeping };

void adopt_into_main(When when, bool seal) noexcept
{
    constexpr int length = 3000;
    Heap main;
    Heap::Scope scope(main);
    snakehead::gc::set_test_mode(true);
    Holder root;
    CHECK(snakehead::gc::add_root_tracer(&trace_holder, &root) == Status::ok);
    /* the main heap's own objects: a chain it keeps, and garbage */
    Node *own = nullptr;
    for (int i = 0; i < 200; ++i) {
        Node *n = make<Node>(&Node::info);
        CHECK(make<Node>(&Node::info) != nullptr);
        n->next = own;
        own = n;
    }
    Holder mine;
    mine.held = own;
    CHECK(snakehead::gc::add_root_tracer(&trace_holder, &mine) == Status::ok);
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK(snakehead::gc::collect() == Status::ok);
    if (when == When::marking) {
        CHECK(snakehead::gc::collect_step() == Status::ok);  /* test mode: a mark starts at the first step */
        while (!snakehead::gc::marking())
            CHECK(snakehead::gc::collect_step() == Status::ok);
    } else if (when == When::sweeping) {
        while (!snakehead::gc::sweeping())
            CHECK(snakehead::gc::collect_step() == Status::ok);
    }
    finalized = 0;
    Job job;
    std::thread worker([&job, seal] { run_job(job, length, seal); });
    worker.join();
    CHECK_EQ(job.failures, 0);
    CHECK(job.sealed == Status::ok);
    if (seal)
        CHECK_EQ(finalized, job.garbage);  /* the seal's collection, on the worker */
    const std::uint64_t pages_before = snakehead::gc::stats().pages;
    CHECK(snakehead::gc::marking() == (when == When::marking));
    CHECK(snakehead::gc::adopt_heap(job.heap) == Status::ok);
    CHECK(snakehead::gc::contains(snakehead::gc::current_heap(), job.result));
    CHECK(snakehead::gc::contains(snakehead::gc::current_heap(), job.result->payload.get()));
    root.held = job.result;
    CHECK(snakehead::gc::stats().pages >= pages_before);
    /* the job's heap is empty: destroying it frees nothing that was adopted */
    job.heap.~Heap();
    ::new (&job.heap) Heap();
    CHECK_EQ(check_chain(job.result, length), 0);
    /* collections of the main heap keep the chain, in test mode (every mark checked) */
    const int finalized_before = finalized;
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK_EQ(check_chain(job.result, length), 0);
    CHECK_EQ(count_chain(own), 200);
    if (!seal)
        CHECK_EQ(finalized - finalized_before, job.garbage);  /* the job's garbage, freed by the main heap */
    else
        CHECK_EQ(finalized, finalized_before);
    /* allocation reuses the adopted heap's free cells, and goes on working */
    for (int i = 0; i < 10000; ++i)
        CHECK(make<Node>(&Node::info) != nullptr);
    /* dropped, the adopted objects are freed and finalized by the main heap */
    finalized = 0;
    root.held = nullptr;
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK(snakehead::gc::collect() == Status::ok);
    /* the chain, its payloads (length / 8 rounded up, plus the huge one) and the 10000 */
    CHECK_EQ(finalized, length + (length + 7) / 8 + 1 + 10000);
    CHECK_EQ(snakehead::gc::stats().live_objects, 200);
    snakehead::gc::remove_root_tracer(&trace_holder, &root);
    snakehead::gc::remove_root_tracer(&trace_holder, &mine);
    snakehead::gc::set_test_mode(false);
}

}  // namespace

TEST(gc_adopt_a_sealed_heap)
{
    adopt_into_main(When::idle, true);
}

TEST(gc_adopt_an_unsealed_heap)
{
    adopt_into_main(When::idle, false);
}

TEST(gc_adopt_during_a_mark)
{
    adopt_into_main(When::marking, true);
}

TEST(gc_adopt_during_a_sweep)
{
    adopt_into_main(When::sweeping, true);
}

TEST(gc_adopt_refuses_a_heap_that_is_not_idle)
{
    Heap main, other;
    Heap::Scope scope(main);
    Holder h;
    {
        Heap::Scope in_other(other);
        h.held = make<Node>(&Node::info);
        CHECK(snakehead::gc::add_root_tracer(&trace_holder, &h) == Status::ok);
    }
    CHECK(snakehead::gc::adopt_heap(other) == Status::not_idle);  /* a root tracer left */
    CHECK(snakehead::gc::adopt_heap(main) == Status::not_idle);   /* itself */
    {
        Heap::Scope in_other(other);
        snakehead::gc::remove_root_tracer(&trace_holder, &h);
    }
    CHECK(snakehead::gc::adopt_heap(other) == Status::ok);
    CHECK(snakehead::gc::contains(main, h.held));
    Heap empty;
    CHECK(snakehead::gc::adopt_heap(empty) == Status::ok);  /* nothing ever allocated in it */
}

/* A job's freed run-sized objects are spares of its heap; adopted, they are the
 * main heap's spares, and a large object made from one is the main heap's: its
 * run's pages name the main heap, so a mark reaches it and the sweep keeps it.
 * Past the main heap's cap, the job's spares go back to the system. */
TEST(gc_adopt_moves_the_spares)
{
    constexpr int dropped = 40;  /* 4 MB of spares: past the 1 MiB cap */
    Heap main;
    Heap::Scope scope(main);
    snakehead::gc::set_test_mode(true);
    Job job;
    std::thread worker([&job] {
        Heap::Scope in_job(job.heap);
        for (int i = 0; i < dropped; ++i)
            if (make<Huge>(&huge_info) == nullptr)
                job.failures += 1;
        job.sealed = snakehead::gc::seal_heap();
    });
    worker.join();
    CHECK_EQ(job.failures, 0);
    CHECK(job.sealed == Status::ok);
    CHECK(snakehead::gc::adopt_heap(job.heap) == Status::ok);
    job.heap.~Heap();
    ::new (&job.heap) Heap();
    /* the spares under the cap, the rest on their way back */
    CHECK(snakehead::gc::stats().spare_bytes >= sizeof(Huge));
    Holder root;
    CHECK(snakehead::gc::add_root_tracer(&trace_holder, &root) == Status::ok);
    Huge *kept = make<Huge>(&huge_info);
    CHECK(kept != nullptr);
    CHECK(snakehead::gc::contains(main, kept));
    std::memset(kept->bytes, 7, sizeof kept->bytes);
    root.held = kept;
    finalized = 0;
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK_EQ(finalized, 0);
    CHECK(snakehead::gc::contains(main, kept));
    CHECK(kept->magic == MAGIC);
    CHECK(kept->bytes[0] == 7 && kept->bytes[sizeof kept->bytes - 1] == 7);
    CHECK_EQ(snakehead::gc::stats().live_objects, 1);
    /* the stale spares went back while the main heap swept */
    CHECK(snakehead::gc::stats().spare_bytes <= (std::uint64_t{1} << 20) + sizeof(Huge));
    snakehead::gc::remove_root_tracer(&trace_holder, &root);
    snakehead::gc::set_test_mode(false);
}
