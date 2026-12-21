// Exit with jobs still queued (runtime/src/jobs.cpp; COMPILER.md, Jobs):
// 80 jobs on a pool of one worker, none of their results taken, half of the Futures dropped (and
// collected) while their jobs are still queued. main returns at once; the program must still run
// every job before it exits, as CPython waits for its threads. An exit handler registered before
// the first submit runs after the pool's own one (they run last registered first) and checks that
// every job ran. Built and run by tests/runtime_test.py (also under ASan/UBSan and TSan).
// runtime_test: not gc-mini (worker threads and a heap a job: the mini collector has one heap and runs every job at its submit)
#include "snakehead/snakehead.hpp"

#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <thread>
#include <vector>

using namespace snakehead;
using snakehead::gc::Status;

namespace {

constexpr int count = 80;
std::atomic<int> ran{0};

Int slow(Int k)
{
    std::this_thread::sleep_for(std::chrono::microseconds(500));
    list<Int> l;
    for (std::int64_t i = 0; i < 100; ++i)
        l.append(Int(i * k.value()));
    ran.fetch_add(1);
    return Int(l.size().value());
}

std::vector<Future<Int>*> jobs;

void check_at_exit()
{
    // (the Futures kept let go of now, so that their states are freed: no leak for LeakSanitizer)
    jobs.clear();
    (void)snakehead::gc::collect();
    const int n = ran.load();
    std::printf("%s jobs_shutdown: %d of %d jobs ran before the exit\n", n == count ? "ok" : "FAIL", n, count);
    std::fflush(stdout);
    if (n != count)
        std::_Exit(1);
}

void trace_roots(snakehead::gc::Tracer& t, void*) noexcept
{
    for (Future<Int>* j : jobs)
        t.mark(j);
}

}  // namespace

int main()
{
    std::atexit(&check_at_exit);
    set_default_max_workers(1);
    if (snakehead::gc::add_root_tracer(&trace_roots, nullptr) != Status::ok)
        return 2;
    for (int k = 0; k < count; ++k)
        jobs.push_back(submit_job(&slow, Int(k)));
    if (ran.load() == count) {
        std::printf("FAIL every job ended before main returned: nothing was left queued\n");
        return 1;
    }
    // half the Futures dropped while queued: the pool still holds their states
    for (int k = 0; k < count; k += 2)
        jobs[static_cast<std::size_t>(k)] = nullptr;
    std::vector<Future<Int>*> kept;
    for (Future<Int>* j : jobs)
        if (j != nullptr)
            kept.push_back(j);
    jobs = kept;
    (void)snakehead::gc::collect();
    return 0;
}
