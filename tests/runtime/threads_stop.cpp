// SPDX-License-Identifier: MIT
// runtime_test: threads
// The runtime's threads (threads.hpp; SPEC.md 5.3 T1, T5): start, end and join, a region each and
// its pages handed over, the stop of every thread for a shared cycle, a blocked thread collected
// where it waits, a stop withdrawn by one that holds references in no root. The frames are
// written as generated code writes them.
#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <thread>

#include "snakehead/snakehead.hpp"
#include "snakehead/check.hpp"

using namespace snakehead;

namespace {

#define CHECK(x)                                                              \
    do {                                                                      \
        if (!(x)) {                                                           \
            std::fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #x);         \
            std::exit(1);                                                     \
        }                                                                     \
    } while (0)

struct Node : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Node* next = nullptr;
    std::int64_t value = 0;
    void trace_fields(Tracer& t) const { trace(t, next); }
};
const GcType Node::gc_type = heap_type<Node>();
const Descriptor Node::descriptor = detail::runtime_descriptor<Node>("Node");

struct Lock : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Int _state{};
    void trace_fields(Tracer&) const {}
};
const GcType Lock::gc_type = heap_type<Lock>();
const Descriptor Lock::descriptor = detail::runtime_descriptor<Lock>("Lock");

struct Thread : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Int _started{}, _ident{}, _done{};
    void trace_fields(Tracer&) const {}
};
const GcType Thread::gc_type = heap_type<Thread>();
const Descriptor Thread::descriptor = detail::runtime_descriptor<Thread>("Thread");

// module variables: roots of the shared heap
constexpr int slots = 4;
Node* published[slots];
Lock* mutex_ = nullptr;
Lock* gate = nullptr;
list<Int> tally = list<Int>::of_object(nullptr);
void trace_globals(Tracer& t, void*) noexcept
{
    for (Node* const& n : published)
        trace(t, n);
    trace(t, mutex_);
    trace(t, gate);
    trace(t, tally);
}

constexpr int chain = 20;

Node* make_chain(std::int64_t seed)
{
    Node* head = nullptr;
    SNK_ROOT_SLOTS(ctx(), Node*);
    for (int i = 0; i < chain; ++i) {
        Node* n = make<Node>();
        n->value = seed + i;
        n->next = stored(n, head);
        head = shadow::root<0>(snk_roots_, n);
        shadow::safe_point();
    }
    return head;
}

void check_chain(const Node* n)
{
    std::int64_t v = n->value;
    int length = 0;
    for (; n != nullptr; n = n->next, --v, ++length)
        CHECK(n->value == v);
    CHECK(length == chain);
}

// Publishes chains over the others' under the lock, and reads what they published.
void churn(std::int64_t id, int rounds)
{
    SNK_ROOT_SLOTS(ctx(), Node*, Node*);
    for (int i = 0; i < rounds; ++i) {
        Node* mine = shadow::root<0>(snk_roots_, make_chain(id * 1000000 + i * 100));
        shadow::safe_point();
        CHECK(threading::lock_acquire(mutex_, true, -1));
        Node* theirs = shadow::root<1>(snk_roots_, published[i % slots]);
        published[i % slots] = stored_global<Node*>(mine);
        threading::lock_release(mutex_);
        shadow::safe_point();
        if (theirs != nullptr)
            check_chain(theirs);
        check_chain(mine);
    }
    tally.append(id);
}

struct Churn {
    std::int64_t id;
    int rounds;
    void operator()() const { churn(id, rounds); }
    void trace_fields(Tracer&) const {}
};

// Waits at the gate with an object only it holds.
struct Waits {
    bool rooted;
    void operator()() const
    {
        SNK_ROOT_SLOTS(ctx(), Node*);
        Node* mine = shadow::root<0>(snk_roots_, make_chain(7));
        const Unrooted held(!rooted);
        CHECK(threading::lock_acquire(gate, true, -1));
        threading::lock_release(gate);
        check_chain(mine);
    }
    void trace_fields(Tracer&) const {}
};

Thread* spawn(fn<void()> f)
{
    Thread* t = make<Thread>();
    threading::thread_start(t, str("test"), f);
    CHECK(!raised());
    return t;
}

void run_churn(int n, int rounds)
{
    SNK_ROOT_SLOTS(ctx(), list<Thread*>);
    list<Thread*> ts = shadow::root<0>(snk_roots_, list<Thread*>());
    for (int i = 0; i < n; ++i)
        ts.append(spawn(Churn{i + 1, rounds}));
    for (int i = 0; i < n; ++i)
        CHECK(threading::thread_join(ts[i], -1));
}

list<str> words(Int n)
{
    list<str> out;
    for (std::int64_t i = 0; i < n.value(); ++i) {
        char text[32];
        std::snprintf(text, sizeof text, "w%lld", static_cast<long long>(i));
        out.append(str(text));
    }
    return out;
}
std::atomic<bool> go{false};
Int waits_for_go(Int n)
{
    while (!go.load())
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    return n;
}

void body()
{
    snakehead::add_module_roots(&trace_globals, nullptr);
    mutex_ = stored_global<Lock*>(make<Lock>());
    gate = stored_global<Lock*>(make<Lock>());
    tally = stored_global<list<Int>>(list<Int>());
    snakehead::gc::SharedSettings s = snakehead::gc::shared_settings();
    s.floor_bytes = 64 * 1024;
    snakehead::gc::set_shared_settings(s);
    // threads that allocate and publish, over the stops
    for (int round = 0; round < 6; ++round)
        run_churn(4, 1500);
    CHECK(len(tally) == 24);
    const threading::PauseStats after = threading::pause_stats();
    CHECK(after.stops > 5);
    CHECK(snakehead::gc::shared_stats().violations == 0);
    for (Node* n : published)
        check_chain(n);
    // a thread blocked with its references in roots: collected where it waits
    CHECK(threading::lock_acquire(gate, true, -1));
    {
        SNK_ROOT_SLOTS(ctx(), Thread*);
        Thread* t = shadow::root<0>(snk_roots_, spawn(Waits{true}));
        run_churn(3, 1500);
        const std::uint64_t before = threading::pause_stats().stops;
        while (!threading::collect_shared()) {
        }
        CHECK(threading::pause_stats().stops > before);
        CHECK(!threading::thread_done(t));
        CHECK(!threading::thread_join(t, 0.01));
        threading::lock_release(gate);
        CHECK(threading::thread_join(t, -1));
    }
    // one that waits under a frame of the runtime's: every stop is withdrawn while it does
    CHECK(threading::lock_acquire(gate, true, -1));
    {
        SNK_ROOT_SLOTS(ctx(), Thread*);
        Thread* t = shadow::root<0>(snk_roots_, spawn(Waits{false}));
        while ((Int::of_word(threading::word_of(gate->_state).load()).value() & 2) == 0)   // (until it waits)
            time::sleep_seconds(0.001);
        const threading::PauseStats before = threading::pause_stats();
        CHECK(!threading::collect_shared());
        CHECK(threading::pause_stats().withdrawn == before.withdrawn + 1);
        CHECK(threading::pause_stats().stops == before.stops);
        threading::lock_release(gate);
        CHECK(threading::thread_join(t, -1));
        CHECK(threading::collect_shared());
    }
    // a job's heap (its result not taken yet, or the job running) holds up no cycle: it refers to
    // nothing of the shared heap that could go
    {
        SNK_ROOT_SLOTS(ctx(), Future<list<str>>*, Future<Int>*);
        Future<list<str>>* const f = shadow::root<0>(snk_roots_, submit_job(&words, Int(1000)));
        Future<Int>* const slow = shadow::root<1>(snk_roots_, submit_job(&waits_for_go, Int(1)));
        while (!f->done())
            time::sleep_seconds(0.001);
        const std::int64_t done = snakehead::gc::shared_stats().cycles;
        for (int i = 0; i < 3; ++i)
            CHECK(threading::collect_shared());
        CHECK(snakehead::gc::shared_stats().cycles >= done + 2);
        run_churn(3, 1500);
        go.store(true);
        CHECK(len(f->result()) == 1000 && f->result()[999].view() == "w999");
        CHECK(slow->result() == 1);
        run_churn(3, 500);
    }
    // the lock's own errors and time limit
    CHECK(threading::lock_acquire(gate, true, -1));
    CHECK(!threading::lock_acquire(gate, false, -1));
    CHECK(!threading::lock_acquire(gate, true, 0.005));
    threading::lock_release(gate);
    threading::lock_release(gate);
    CHECK(raised() && raised_is<RuntimeError>());
    (void)take_raised();
    // what ended threads made is alive, their regions are not
    CHECK(threading::collect_shared());
    CHECK(snakehead::gc::shared_stats().ended_regions == 0);
    CHECK(snakehead::gc::shared_stats().released_regions >= 29);
    for (Node* n : published)
        check_chain(n);
}

}  // namespace

int main(int argc, char** argv)
{
    const int status = run_main(&body, argc, argv);
    const threading::PauseStats p = threading::pause_stats();
    std::printf("threads_stop: %llu stops (%llu withdrawn), longest %.3f ms, mean %.3f ms\n",
                static_cast<unsigned long long>(p.stops), static_cast<unsigned long long>(p.withdrawn),
                static_cast<double>(p.longest_ns) / 1e6,
                static_cast<double>(p.total_ns) / 1e6 / static_cast<double>(p.stops != 0 ? p.stops : 1));
    return status;
}
