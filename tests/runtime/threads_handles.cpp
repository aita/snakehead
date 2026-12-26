// SPDX-License-Identifier: MIT
// runtime_test: threads
// A handle let go of on any thread (SPEC.md 5.3 T6): one of its own thread's, one of another's while
// that one runs, collects or is blocked, one of a thread that has ended, and from a thread the
// program did not start. What a handle holds lives as long as it does, and is freed after.
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <thread>
#include <vector>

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

std::atomic<int> freed{0};

struct Node : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Node* next = nullptr;
    std::int64_t value = 0;
    void trace_fields(Tracer& t) const { trace(t, next); }
};
void count_freed(Object* o) noexcept
{
    static_cast<Node*>(o)->value = -1;
    freed.fetch_add(1, std::memory_order_relaxed);
}
const GcType Node::gc_type = heap_type<Node, &count_freed>();
const Descriptor Node::descriptor = detail::runtime_descriptor<Node>("Node");

struct Thread : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    Int _started{}, _ident{}, _done{};
    void trace_fields(Tracer&) const {}
};
const GcType Thread::gc_type = heap_type<Thread>();
const Descriptor Thread::descriptor = detail::runtime_descriptor<Thread>("Thread");

using Held = Handle<Node*>;

// Two nodes, the second reached through the first, in a handle of the calling thread's.
Held* hold(std::int64_t v)
{
    SNK_ROOT_SLOTS(ctx(), Node*);
    Node* a = shadow::root<0>(snk_roots_, make<Node>());
    a->value = v;
    Node* b = make<Node>();
    b->value = v + 1;
    a->next = stored(a, b);
    return new Held(a);
}
void check(const Held* h, std::int64_t v)
{
    CHECK(h->get()->value == v && h->get()->next->value == v + 1);
}

// The host's own queue between threads: handles, as words nothing of the collector's sees.
constexpr int lanes = 4;
std::atomic<Held*> lane[lanes][64];
std::atomic<int> made{0}, let_go{0};

void put(int l, Held* h)
{
    for (int i = 0;; i = (i + 1) % 64) {
        Held* none = nullptr;
        if (lane[l][i].compare_exchange_strong(none, h, std::memory_order_acq_rel))
            return;
        if (i == 63) {   // (full: this thread lets go of one itself)
            if (Held* const old = lane[l][0].exchange(nullptr, std::memory_order_acq_rel)) {
                delete old;
                let_go.fetch_add(1);
            }
        }
    }
}
void drop_all(int l)
{
    for (auto& at : lane[l])
        if (Held* const h = at.exchange(nullptr, std::memory_order_acq_rel)) {
            delete h;
            let_go.fetch_add(1);
        }
}

std::atomic<Held*> kept[lanes];

struct Work {
    int id, rounds;
    void operator()() const
    {
        for (int i = 0; i < rounds; ++i) {
            Held* const h = hold(id * 1000000 + i * 2);
            made.fetch_add(1);
            shadow::safe_point();
            check(h, id * 1000000 + i * 2);
            put((id + 1) % lanes, h);   // the next thread's to let go of
            drop_all(id);
            shadow::safe_point();
        }
        // one that outlives this thread
        kept[id].store(hold(id * 7), std::memory_order_release);
        made.fetch_add(1);
    }
    void trace_fields(Tracer&) const {}
};

Thread* spawn(fn<void()> run)
{
    Thread* t = make<Thread>();
    threading::thread_start(t, str("handles"), run);
    return t;
}

// h read, copied and replaced on another thread: refused unless it was shared, and the program's
// thread goes on.
std::atomic<int> refused{0}, used{0};
struct Use {
    Held* h;
    void operator()() const
    {
        const auto tries = [](auto&& f) {
            if (guarded_call([&f] { f(); })) {
                CHECK(descriptor_of(fault_exception()) == &RuntimeError::descriptor);
                CHECK(exception_str(fault_exception()).view().find("share()") != std::string_view::npos);
                ctx().fault_object = nullptr;
                refused.fetch_add(1);
            } else {
                used.fetch_add(1);
            }
        };
        tries([this] {
            if (h->get() == nullptr) {
                CHECK(raised());   // (an empty value, the RuntimeError pending)
                return;
            }
            check(h, 78);
        });
        tries([this] {
            Held copy(*h);   // (a handle of this thread's own)
            if (raised())
                return;
            check(&copy, 78);
        });
        tries([this] {
            Node* n = h->get();
            if (raised())
                return;
            *h = nullptr;
            *h = n;
        });
    }
    void trace_fields(Tracer&) const {}
};
void use_elsewhere(Held* h, bool shared)
{
    refused = used = 0;
    CHECK(threading::thread_join(spawn(Use{h}), -1));
    CHECK(refused.load() == (shared ? 0 : 3) && used.load() == (shared ? 3 : 0));
}

void settle()
{
    for (int i = 0; i < 6; ++i) {
        CHECK(threading::collect_shared());
        CHECK(snakehead::gc::collect() == snakehead::gc::Status::ok);
        while (!snakehead::gc::shared_sweep(~std::uint32_t{0})) {
        }
    }
}

void body()
{
    snakehead::gc::SharedSettings s = snakehead::gc::shared_settings();
    s.floor_bytes = 32 * 1024;
    snakehead::gc::set_shared_settings(s);
    SNK_ROOT_SLOTS(ctx(), list<Thread*>);
    list<Thread*> ts = shadow::root<0>(snk_roots_, list<Thread*>());
    for (int i = 0; i < lanes; ++i) {
        ts.append(spawn(Work{i, 1500}));
        shadow::safe_point();
    }
    for (int i = 0; i < lanes; ++i)
        CHECK(threading::thread_join(ts[i], -1));
    // the ended threads' handles hold what they held, across collections
    snakehead::gc::set_unrooted_frames(0);
    settle();
    for (int i = 0; i < lanes; ++i)
        check(kept[i].load(std::memory_order_acquire), i * 7);
    const int alive = made.load() - let_go.load();
    CHECK(freed.load() == 2 * let_go.load());
    // the rest let go of by a thread the program did not start
    Held* const mine = hold(77);
    made.fetch_add(1);
    // the main thread's handle: another thread reads it only once it was shared
    Held* const lent = hold(78);
    made.fetch_add(1);
    use_elsewhere(lent, false);
    lent->share();
    CHECK(snakehead::gc::is_shared(lent->get()) && snakehead::gc::is_shared(lent->get()->next));
    use_elsewhere(lent, true);
    std::thread other([mine, lent] {
        check(lent, 78);   // (by a thread the program did not start, too)
        delete lent;
        let_go.fetch_add(1);
        for (int i = 0; i < lanes; ++i) {
            drop_all(i);
            delete kept[i].exchange(nullptr);
            let_go.fetch_add(1);
        }
        delete mine;   // the main thread's
        let_go.fetch_add(1);
    });
    other.join();
    settle();
    CHECK(alive >= lanes && let_go.load() == made.load());
    CHECK(freed.load() == 2 * made.load());
    CHECK(snakehead::gc::shared_stats().violations == 0);
}

}  // namespace

int main(int argc, char** argv)
{
    const int status = run_main(&body, argc, argv);
    std::printf("threads_handles: %d handles, %llu stops\n", made.load(), static_cast<unsigned long long>(threading::pause_stats().stops));
    return status;
}
