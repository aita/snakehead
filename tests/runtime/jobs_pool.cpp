// The jobs' pool (runtime/src/jobs.cpp; COMPILER.md, Jobs): 600 jobs on
// a pool of 3 workers. At most 3 jobs run at once, on at most 3 threads besides the main one; every
// job runs exactly once and its result is right. The results are taken last job first, so most of
// the jobs still queued then are run by result() on the main thread. A third of the jobs are
// dropped untaken while still queued (their states let go of by the Future's finalizer and then by
// the pool). Then a burst of 6 slow jobs with room for 6 workers runs (nearly) all at once.
// Built and run by tests/runtime_test.py (also under ASan/UBSan and TSan).
// runtime_test: not gc-mini (worker threads and a heap a job: the mini collector has one heap and runs every job at its submit)
#include "snakehead/snakehead.hpp"

#include <atomic>
#include <chrono>
#include <cstdio>
#include <mutex>
#include <set>
#include <string>
#include <thread>
#include <vector>

using namespace snakehead;
using snakehead::gc::Status;

namespace {

constexpr std::int32_t pool_size = 3;
constexpr std::int64_t count = 600;

std::atomic<int> active{0};
std::atomic<int> most_active{0};
std::atomic<int> runs[count + 1];
std::mutex ids_lock;
std::set<std::thread::id> ids;   // the threads jobs ran on
std::thread::id main_id;

std::string expected(std::int64_t seed, std::int64_t i) { return std::to_string(seed) + ":" + std::to_string(i * seed % 977); }

// a job: a list of strs, with garbage; it notes how many jobs run beside it, and where it runs
list<str> build(Int seed, Int n)
{
    const int now = active.fetch_add(1) + 1;
    for (int m = most_active.load(); now > m && !most_active.compare_exchange_weak(m, now);) {
    }
    runs[seed.value()].fetch_add(1);
    {
        std::lock_guard<std::mutex> hold(ids_lock);
        ids.insert(std::this_thread::get_id());
    }
    list<str> out;
    for (std::int64_t i = 0; i < n.value(); ++i) {
        list<str> garbage;
        garbage.append(str(std::string(static_cast<std::size_t>(i % 40), 'g')));
        out.append(str(expected(seed.value(), i)));
    }
    active.fetch_sub(1);
    return out;
}

// a slow job, for the burst below: how many run at once
std::atomic<int> slow_active{0};
std::atomic<int> slow_most{0};
std::atomic<int> slow_done{0};
Int slow(Int k)
{
    const int now = slow_active.fetch_add(1) + 1;
    for (int m = slow_most.load(); now > m && !slow_most.compare_exchange_weak(m, now);) {
    }
    std::this_thread::sleep_for(std::chrono::milliseconds(60));
    slow_active.fetch_sub(1);
    slow_done.fetch_add(1);
    return k;
}

std::vector<Future<Int>*> slow_jobs;
std::vector<Future<list<str>>*> jobs;
void trace_roots(snakehead::gc::Tracer& t, void*) noexcept
{
    for (Future<list<str>>* j : jobs)
        t.mark(j);
    for (Future<Int>* j : slow_jobs)
        t.mark(j);
}

int failures = 0;

}  // namespace

int main()
{
    main_id = std::this_thread::get_id();
    set_default_max_workers(pool_size);
    if (default_max_workers() != pool_size) {
        std::printf("FAIL default_max_workers() is %d, not %d\n", default_max_workers(), pool_size);
        return 1;
    }
    if (snakehead::gc::add_root_tracer(&trace_roots, nullptr) != Status::ok)
        return 2;
    (void)snakehead::gc::collect();
    const std::uint64_t before = snakehead::gc::stats().live_objects;

    for (std::int64_t s = 1; s <= count; ++s)
        jobs.push_back(submit_job(&build, Int(s), Int(20 + s % 50)));
    // last first: the jobs no worker took yet run here
    std::int64_t taken = 0;
    for (std::int64_t s = count; s >= 1; --s) {
        if (s % 3 == 0)
            continue;
        const list<str> l = jobs[static_cast<std::size_t>(s - 1)]->result();
        ++taken;
        const std::int64_t n = 20 + s % 50;
        bool ok = l.size().value() == n;
        for (std::int64_t i = 0; ok && i < n; ++i)
            ok = std::string(l.unchecked(i).view()) == expected(s, i);
        if (!ok) {
            std::printf("FAIL job %lld: wrong result\n", static_cast<long long>(s));
            ++failures;
        }
    }
    // the untaken ones dropped, maybe still queued
    jobs.clear();
    for (int k = 0; k < 3; ++k)
        (void)snakehead::gc::collect();
    // wait for the dropped ones to run (they still do)
    for (std::int64_t s = 1; s <= count; ++s)
        while (runs[s].load() == 0)
            std::this_thread::yield();
    for (std::int64_t s = 1; s <= count; ++s) {
        if (runs[s].load() != 1) {
            std::printf("FAIL job %lld ran %d times\n", static_cast<long long>(s), runs[s].load());
            ++failures;
        }
    }
    if (most_active.load() > pool_size + 1) {   // (the pool's workers, and the main thread running one)
        std::printf("FAIL %d jobs ran at once on a pool of %d\n", most_active.load(), pool_size);
        ++failures;
    }
    std::size_t workers = ids.size() - (ids.count(main_id) != 0 ? 1 : 0);
    if (workers > static_cast<std::size_t>(pool_size) || workers == 0) {
        std::printf("FAIL jobs ran on %zu worker threads, the pool has %d\n", workers, pool_size);
        ++failures;
    }
    // a burst while the 3 workers wait, with room for 6: 3 notified, 3 more started (a waiting
    // worker already notified is not counted as free for the next job)
    set_default_max_workers(6);
    for (std::int64_t k = 0; k < 6; ++k)
        slow_jobs.push_back(submit_job(&slow, Int(k)));
    while (slow_done.load() < 6)   // (not result(): it would run a queued job here)
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    if (slow_most.load() < 5) {
        std::printf("FAIL a burst of 6 slow jobs ran at most %d at once on a pool of 6\n", slow_most.load());
        ++failures;
    }
    slow_jobs.clear();
    for (int k = 0; k < 3; ++k)
        (void)snakehead::gc::collect();
    if (snakehead::gc::stats().live_objects != before) {
        std::printf("FAIL %lld objects left after dropping everything\n",
                    static_cast<long long>(snakehead::gc::stats().live_objects));
        ++failures;
    }
    std::printf("%s jobs_pool: %lld jobs on %zu workers (%s on the main thread), %lld taken\n",
                failures == 0 ? "ok" : "FAIL", static_cast<long long>(count), workers,
                ids.count(main_id) != 0 ? "some" : "none", static_cast<long long>(taken));
    return failures == 0 ? 0 : 1;
}
