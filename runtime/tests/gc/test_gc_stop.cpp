// SPDX-License-Identifier: MIT
/*
 * Collecting the shared heap while threads run (docs/design/threads-gc.md): the threads stopped at
 * safe points, then the shared cycle and every region's mark run by one of them, with the
 * collector's own entries as they are. The stop itself (World) is the test's: a model of the one
 * the runtime would have, with its three states of a thread (running, stopped, blocked) and its
 * withdrawal when a thread is blocked where its references are in no root.
 */
#include "check.hpp"
#include "shared_test.hpp"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <memory>
#include <mutex>
#include <thread>
#include <vector>

using namespace sharedtest;
namespace gc = snakehead::gc;

namespace {

enum class At : std::uint8_t {
    running,
    stopped,          /* at a safe point, or blocked with every reference in a root */
    blocked_unrooted, /* blocked under a frame of the runtime that holds references in no root */
};

struct World {
    std::mutex lock;
    std::condition_variable changed;
    std::atomic<bool> stop{false};
    std::vector<TestRegion *> regions;
    std::vector<At> at;
    bool collect = true;  /* false: as at the global idle point, never while threads run */
    /* The chains published since the last stop (churn()): so many of them ask for one, whatever the threads' pace. A thread comes
     * to a safe point after each that it publishes, so no more than one of each thread's are added before the world stands. */
    static constexpr std::uint64_t most_between = 500;
    std::atomic<std::uint64_t> published{0};
    /* what the runs report */
    int stops = 0, withdrawn = 0;
    std::vector<double> pauses_us;

    explicit World(std::size_t n) : at(n, At::running)
    {
        for (std::size_t i = 0; i < n; ++i)
            regions.push_back(new TestRegion(static_cast<std::uint32_t>(i + 1)));
    }
    ~World()
    {
        for (TestRegion *r : regions)
            delete r;
    }
    World(const World &) = delete;
    World &operator=(const World &) = delete;

    /* The calling thread i waits for ready() in state s; it goes on only once no stop is under way. */
    template <class Ready>
    void wait_as(std::size_t i, At s, Ready &&ready)
    {
        std::unique_lock<std::mutex> g(lock);
        at[i] = s;
        changed.notify_all();
        changed.wait(g, [&] { return ready() && !stop.load(std::memory_order_relaxed); });
        at[i] = At::running;
    }
    void safe_point(std::size_t i)
    {
        if (stop.load(std::memory_order_relaxed))
            wait_as(i, At::stopped, [] { return true; });
        else if (collect && (published.load(std::memory_order_relaxed) >= most_between || (gc::shared_pressure() > 1.0 / 3.0 && gc::shared_work())))
            collect_shared(i);
    }
    /* A shared cycle with every other thread stopped; false if the stop was withdrawn. */
    bool collect_shared(std::size_t self)
    {
        const auto start = std::chrono::steady_clock::now();
        std::unique_lock<std::mutex> g(lock);
        if (stop.load(std::memory_order_relaxed))
            return false;  /* another thread is stopping the world: the next safe point waits for it */
        stop.store(true, std::memory_order_relaxed);
        const auto all = [&](At s) {
            for (std::size_t i = 0; i < at.size(); ++i)
                if (i != self && at[i] != s)
                    return false;
            return true;
        };
        const auto any_unrooted = [&] {
            return std::find(at.begin(), at.end(), At::blocked_unrooted) != at.end();
        };
        changed.wait(g, [&] { return all(At::stopped) || any_unrooted(); });
        const bool ok = !any_unrooted();
        if (ok) {
            finish_shared_sweep();
            gc::shared_boundary_begin(true);
            for (int round = 0; round < 8 && gc::shared_marking(); ++round) {
                for (TestRegion *r : regions)
                    if (r->in([] { return gc::owes_shared_mark(); }))
                        CHECK(r->collect() == Status::ok);
                {
                    Heap::Scope scope(gc::default_heap());
                    if (gc::owes_shared_mark())
                        CHECK(gc::collect() == Status::ok);
                }
                gc::shared_collect_until(INT64_MAX);
                gc::shared_boundary_end();
            }
            CHECK(!gc::shared_marking());
            finish_shared_sweep();
            published.store(0, std::memory_order_relaxed);
            stops += 1;
            pauses_us.push_back(std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now() - start).count());
        } else {
            withdrawn += 1;
        }
        stop.store(false, std::memory_order_relaxed);
        changed.notify_all();
        return ok;
    }
};

constexpr int chain = 20;

/* One thread's work: builds a chain in its own region, publishes it over what a module slot held
 * (which is then garbage, but for a thread that still holds it), and reads what the others
 * published. What it holds across a safe point is in its region's roots, as in its shadow stack. */
void churn(World &w, Globals &globals, std::mutex &slots, std::size_t i, int rounds)
{
    TestRegion &r = *w.regions[i];
    Heap::Scope scope(r.heap);
    for (int n = 0; n < rounds; ++n) {
        Thing *head = nullptr;
        for (int k = 0; k < chain; ++k) {
            Thing *t = make();
            CHECK(set(t, 0, head) == Access::ok);
            head = t;
        }
        r.locals = {head};
        w.safe_point(i);
        (void)gc::collect_step();
        Thing *seen = nullptr;
        {
            /* (T7's lock of the holder: no safe point under it) */
            std::lock_guard<std::mutex> g(slots);
            CHECK(gc::promote_graph(head) == Access::ok);
            CHECK(globals.set(static_cast<int>(i % 4), head) == Access::ok);
            seen = static_cast<Thing *>(globals.raw(static_cast<int>((i + n) % 4)));
        }
        w.published.fetch_add(1, std::memory_order_relaxed);
        r.locals = {seen};
        w.safe_point(i);
        int length = 0;
        for (Thing *t = seen; t != nullptr; t = static_cast<Thing *>(gc::detail::read_slot(
                                                reinterpret_cast<Object *const *>(&t->f[0]), std::memory_order_acquire))) {
            CHECK(t->magic == MAGIC);  /* (a freed cell is poisoned; its page's bitmap is its owner's to read) */
            length += 1;
        }
        CHECK(seen == nullptr || length == chain);
        r.locals.clear();
    }
    /* a thread that ends stays stopped (its region would be handed over: T1) */
    std::lock_guard<std::mutex> g(w.lock);
    w.at[i] = At::stopped;
    w.changed.notify_all();
}

struct Result {
    std::uint64_t pages;  /* of the regions, at the end */
    std::uint64_t live;   /* the shared objects that the last cycle found alive */
    int stops;
    std::vector<double> pauses_us;
};

/* `threads` threads churning, beside one that is blocked all the while holding one shared object. */
Result run(std::size_t threads, int rounds, bool collect)
{
    Settle settle;
    Globals globals;
    std::mutex slots;
    World w(threads + 1);
    w.collect = collect;
    const gc::SharedStats before = gc::shared_stats();
    Thing *held = nullptr;
    w.regions[threads]->in([&] {
        held = make();
        CHECK(gc::promote_graph(held) == Access::ok);
        w.regions[threads]->locals = {held};
        return 0;
    });
    bool done = false;
    std::thread blocked([&] { w.wait_as(threads, At::stopped, [&] { return done; }); });
    std::vector<std::thread> all;
    for (std::size_t i = 0; i < threads; ++i)
        all.emplace_back([&, i] { churn(w, globals, slots, i, rounds); });
    for (std::thread &t : all)
        t.join();
    /* (one cycle more, of all that the threads published since their last stop: how many stops they had time for is
     * the machine's load) */
    if (collect) {
        CHECK(w.collect_shared(0));
        for (TestRegion *r : w.regions)
            CHECK(r->collect() == Status::ok);
    }
    CHECK(intact(held));
    {
        std::lock_guard<std::mutex> g(w.lock);
        done = true;
        w.changed.notify_all();
    }
    blocked.join();
    const gc::SharedStats after = gc::shared_stats();
    CHECK_EQ(after.violations - before.violations, 0);
    Result out{0, after.live_objects, w.stops, w.pauses_us};
    for (TestRegion *r : w.regions)
        out.pages += r->in([] { return gc::stats().pages; });
    for (int k = 0; k < 4; ++k)
        CHECK(globals.set(k, nullptr) == Access::ok);
    for (TestRegion *r : w.regions)
        r->locals.clear();
    return out;
}

}  // namespace

TEST(shared_heap_collected_with_threads_stopped_at_safe_points)
{
    constexpr std::uint64_t threads = 4, rounds = 6000, between = World::most_between + threads;
    const Result with = run(threads, rounds, true);
    CHECK(static_cast<std::uint64_t>(with.stops) >= threads * rounds / between);
    /* what is live at the end: a chain in each module slot and in each thread's hand at most, of 24000 published */
    CHECK(with.live <= (4 + 4) * chain + 1);
    const Result without = run(threads, rounds, false);
    CHECK_EQ(without.stops, 0);
    /* What a stop freed is used again: a region holds no more than what it published between two stops, twice (the cells that the
     * one before found dead are free once it ends), where without stops it holds all. At the worst each region was at some time the
     * only one to run: 4 * 2 * 504 chains of the 24000, a sixth, however the threads were scheduled. */
    CHECK(with.pages < without.pages);
}

/* A thread blocked where its references are in no root (a sort's key that waits for a lock) can
 * not be stopped, and may wait for what a stopped thread holds: the stop is withdrawn. */
TEST(shared_stop_is_withdrawn_for_a_thread_blocked_unrooted)
{
    Settle settle;
    World w(2);
    std::mutex state;
    bool held = true;  /* a threading.Lock the first thread holds */
    std::thread waiter([&] {
        w.wait_as(1, At::blocked_unrooted, [&] {
            std::lock_guard<std::mutex> g(state);
            return !held;
        });
        std::lock_guard<std::mutex> g(w.lock);
        w.at[1] = At::stopped;
        w.changed.notify_all();
    });
    {
        std::unique_lock<std::mutex> g(w.lock);
        w.changed.wait(g, [&] { return w.at[1] == At::blocked_unrooted; });
    }
    {
        Heap::Scope scope(w.regions[0]->heap);
        CHECK(!w.collect_shared(0));
    }
    CHECK_EQ(w.withdrawn, 1);
    {
        std::lock_guard<std::mutex> g(state);
        held = false;
    }
    {
        std::lock_guard<std::mutex> g(w.lock);
        w.changed.notify_all();
    }
    waiter.join();
    Heap::Scope scope(w.regions[0]->heap);
    CHECK(w.collect_shared(0));
}

/* The free cells of a page with a promoted object are found again by each sweep, those that the
 * last one freed and nobody took too: a region that collects more often than it allocates does not grow. */
TEST(free_cells_beside_a_promoted_object_are_used_after_every_sweep)
{
    Settle settle;
    Globals globals;
    World w(1);
    TestRegion &r = *w.regions[0];
    const std::uint64_t pages = r.in([&] {
        std::uint64_t first = 0;
        for (int round = 0; round < 40; ++round) {
            for (int k = 0; k < 6000; ++k) {
                Thing *t = make();
                if (k % 600 == 0) {
                    CHECK(gc::promote_graph(t) == Access::ok);
                    r.locals.push_back(t);
                }
            }
            CHECK(gc::collect() == Status::ok);
            CHECK(gc::collect() == Status::ok);
            if (round == 0)
                first = gc::stats().pages;
        }
        CHECK(gc::stats().pages <= 3 * first);
        return gc::stats().pages;
    });
    CHECK(pages > 0);
    r.locals.clear();
}
