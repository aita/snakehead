// SPDX-License-Identifier: MIT
// What a machine itself adds to the pauses that pauses.py measures: threads that only read the clock, for
// a tenth of a millisecond at a time. Any time past that is the system's, not a program's.
//
//     clang++ -O2 -pthread bench/threads/noise.cpp -o noise && ./noise THREADS
#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <ctime>
#include <thread>
#include <vector>

static long long ns(clockid_t which)
{
    timespec t;
    clock_gettime(which, &t);
    return t.tv_sec * 1000000000LL + t.tv_nsec;
}

static void measure()
{
    std::vector<double> wall, cpu;
    const long long end = ns(CLOCK_MONOTONIC) + 5000000000LL;
    for (long long from = ns(CLOCK_MONOTONIC); from < end; from = ns(CLOCK_MONOTONIC)) {
        const long long cpu_from = ns(CLOCK_THREAD_CPUTIME_ID);
        long long now = from;
        while (now < from + 100000)
            now = ns(CLOCK_MONOTONIC);
        cpu.push_back(static_cast<double>(ns(CLOCK_THREAD_CPUTIME_ID) - cpu_from) / 1e6);
        wall.push_back(static_cast<double>(now - from) / 1e6);
    }
    std::printf("ms, p99, p99.9, longest:");
    for (std::vector<double>* v : {&wall, &cpu}) {
        std::sort(v->begin(), v->end());
        const std::size_t n = v->size();
        std::printf(" %s %.3f %.3f %.3f", v == &wall ? "clock" : "| CPU", (*v)[n * 99 / 100], (*v)[n * 999 / 1000], (*v)[n - 1]);
    }
    std::printf("\n");
}

int main(int argc, char** argv)
{
    std::vector<std::thread> threads;
    for (int i = 0; i < (argc > 1 ? std::atoi(argv[1]) : 1); ++i)
        threads.emplace_back(&measure);
    for (std::thread& t : threads)
        t.join();
}
