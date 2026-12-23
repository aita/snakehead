// SPDX-License-Identifier: MIT
// Micro-benchmark of a job's cost (runtime/src/jobs.cpp; COMPILER.md, Jobs): a
// job that adds two ints, so what is timed is the submit (the Job, a heap, the arguments sent), the
// run (a worker taking it, the seal) and the result (the wait, the adoption).
//
//   one by one: submit, then result() at once, N times (the latency of one job)
//   burst:      N submits, then the N results in order (the throughput of the pool)
//   work:       the same with N/10 jobs that each build a list of 2000 ints (tens of microseconds)
//
// Each with the pool (the default size, or SNAKEHEAD_MAX_WORKERS) and, unless built with
// -DJOBS_SLICE1 (the runtime of slice 1, a thread per job, has no set_default_max_workers), with
// threads=0. Built against the runtime's sources and the collector:
//
//   clang++ -std=c++20 -O2 -fno-exceptions -fno-rtti -DSNAKEHEAD_NO_MODULES -pthread \
//       -I runtime/include tools/jobs_bench.cpp runtime/src/*.cpp runtime/src/gc/gc.cpp -o jobs_bench
#include "snakehead/snakehead.hpp"

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <vector>

using namespace snakehead;

namespace {

Int add(Int a, Int b) { return Int(a.value() + b.value()); }

Int work(Int n, Int b)
{
    list<Int> l;
    for (std::int64_t i = 0; i < n.value(); ++i)
        l.append(Int(i % 7));
    std::int64_t sum = 0;
    for (std::int64_t i = 0; i < n.value(); ++i)
        sum += l.unchecked(i).value();
    return Int(sum + b.value());
}

std::vector<Future<Int>*> jobs;
void trace_roots(snakehead::gc::Tracer& t, void*) noexcept
{
    for (Future<Int>* j : jobs)
        t.mark(j);
}

double now_us()
{
    return std::chrono::duration<double, std::micro>(std::chrono::steady_clock::now().time_since_epoch()).count();
}

// microseconds per job, the best of a few rounds
double one_by_one(int n)
{
    double best = 1e30;
    for (int round = 0; round < 5; ++round) {
        const double t0 = now_us();
        std::int64_t sum = 0;
        for (int i = 0; i < n; ++i)
            sum += submit_job(&add, Int(i), Int(1))->result().value();
        best = std::min(best, (now_us() - t0) / n);
        if (sum != static_cast<std::int64_t>(n) * (n + 1) / 2)
            std::printf("wrong sum\n");
        (void)snakehead::gc::collect();
    }
    return best;
}

double burst(int n, Int (*fn)(Int, Int) = &add, std::int64_t a = -1)
{
    double best = 1e30;
    for (int round = 0; round < 5; ++round) {
        const double t0 = now_us();
        for (int i = 0; i < n; ++i)
            jobs.push_back(submit_job(fn, Int(a < 0 ? i : a), Int(1)));
        std::int64_t sum = 0;
        for (Future<Int>* j : jobs)
            sum += j->result().value();
        best = std::min(best, (now_us() - t0) / n);
        if (a < 0 && sum != static_cast<std::int64_t>(n) * (n + 1) / 2)
            std::printf("wrong sum\n");
        jobs.clear();
        (void)snakehead::gc::collect();
    }
    return best;
}

}  // namespace

int main(int argc, char** argv)
{
    const int n = argc > 1 ? std::atoi(argv[1]) : 5000;
    if (snakehead::gc::add_root_tracer(&trace_roots, nullptr) != snakehead::gc::Status::ok)
        return 2;
#if defined(JOBS_SLICE1)
    std::printf("slice 1 (a thread per job), %d jobs\n", n);
#else
    std::printf("slice 2 (a pool of %d), %d jobs\n", default_max_workers(), n);
#endif
    std::printf("  one by one: %8.2f us per job\n", one_by_one(n));
    std::printf("  burst:      %8.2f us per job\n", burst(n));
    std::printf("  work:       %8.2f us per job\n", burst(n / 10, &work, 2000));
#if !defined(JOBS_SLICE1)
    set_default_max_workers(0);
    std::printf("threads=0\n");
    std::printf("  one by one: %8.2f us per job\n", one_by_one(n));
    std::printf("  burst:      %8.2f us per job\n", burst(n));
    std::printf("  work:       %8.2f us per job\n", burst(n / 10, &work, 2000));
#endif
    return 0;
}
