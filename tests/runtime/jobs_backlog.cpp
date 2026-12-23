// A backlog of queued jobs (runtime/src/jobs.cpp, max_queued): 20000
// jobs with a str argument, each dropped at its submit, on a pool of 1 worker kept busy by the
// first job until the loop ends. Each queued job's heap has an id of its own (the argument is
// copied into it), and there are about 16k ids, so without a bound the loop ran out of them. A
// submit that finds more than max_queued jobs waiting runs the oldest one itself, so the states
// alive stay near max_queued; every job runs exactly once.
// Built and run by tests/runtime_test.py (also under ASan/UBSan and TSan).
// runtime_test: not gc-mini (worker threads and a heap a job: the mini collector has one heap and runs every job at its submit)
#include "snakehead/snakehead.hpp"

#include <atomic>
#include <cstdio>
#include <thread>

using namespace snakehead;

namespace {

constexpr std::int64_t count = 20000;
std::atomic<bool> holding{false};
std::atomic<bool> release{false};
std::atomic<std::int64_t> ran{0};
std::atomic<std::int64_t> length_sum{0};

Int hold(Int)
{
    holding.store(true);
    while (!release.load())
        std::this_thread::yield();
    ran.fetch_add(1);
    return Int(0);
}

Int measure(str s)
{
    length_sum.fetch_add(s.size().value());
    ran.fetch_add(1);
    return Int(0);
}

}  // namespace

int main()
{
    int failures = 0;
    set_default_max_workers(1);
    drop_job(submit_job(&hold, Int(0)));
    while (!holding.load())   // (the worker has it: the submits below never run it themselves)
        std::this_thread::yield();
    std::int64_t most = 0;
    std::int64_t expected_sum = 0;
    for (std::int64_t i = 0; i < count; ++i) {
        const std::string key = "key" + std::to_string(i);
        expected_sum += static_cast<std::int64_t>(key.size());
        drop_job(submit_job(&measure, str(key)));
        const std::int64_t live = live_job_states();
        if (live > most)
            most = live;
    }
    release.store(true);
    while (ran.load() < count + 1)
        std::this_thread::yield();
    if (most > 4096 + 8) {
        std::printf("FAIL %lld job states alive at once (the bound is about 4096)\n", static_cast<long long>(most));
        ++failures;
    }
    if (length_sum.load() != expected_sum) {
        std::printf("FAIL the jobs saw %lld characters, not %lld\n", static_cast<long long>(length_sum.load()),
                    static_cast<long long>(expected_sum));
        ++failures;
    }
    std::printf("%s jobs_backlog: %lld jobs, at most %lld states alive\n", failures == 0 ? "ok" : "FAIL",
                static_cast<long long>(count), static_cast<long long>(most));
    return failures == 0 ? 0 : 1;
}
