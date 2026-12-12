// SPDX-License-Identifier: MIT
// binary-trees with the collector running (hand-written driver; run.py is its CPython twin).
// The same work and output as tools/bench_drafts/langs: a stretch tree, a long-lived tree held
// in a Handle, then 2^(max-d+4) trees of each even depth d. Each tree is one call of the script's
// `one`, and the driver takes snakehead::collect_step() after every call, at script depth 0, as
// an engine does between frames; so the time includes the collector's marking and sweeping.
// The collector's statistics go to stderr after the time, to show that it ran.
#include <cstdint>
#include <cstdio>
#include <cstdlib>

import snakehead;
import bintrees;

namespace {

std::int64_t max_depth_arg = 10;
std::uint64_t steps = 0;

std::int64_t one_tree(std::int64_t d)
{
    const std::int64_t r = snk::bintrees::one(d).value();
    snakehead::collect_step();
    steps++;
    return r;
}

void run()
{
    const std::int64_t min_depth = 4;
    const std::int64_t max_depth = max_depth_arg > min_depth + 2 ? max_depth_arg : min_depth + 2;
    const double start = snakehead::time::perf_counter();
    const std::int64_t stretch = max_depth + 1;
    snakehead::print(snakehead::format("stretch tree of depth ", stretch, "\t check: ", one_tree(stretch)));
    snakehead::Handle<snk::bintrees::Node*> long_lived(snk::bintrees::make(max_depth));
    for (std::int64_t d = min_depth; d <= max_depth; d += 2) {
        const std::int64_t iters = std::int64_t{1} << (max_depth - d + min_depth);
        std::int64_t total = 0;
        for (std::int64_t i = 0; i < iters; i++)
            total += one_tree(d);
        snakehead::print(snakehead::format(iters, "\t trees of depth ", d, "\t check: ", total));
    }
    snakehead::print(snakehead::format("long lived tree of depth ", max_depth, "\t check: ",
                                       snk::bintrees::check(long_lived.get()).value()));
    const double elapsed = snakehead::time::perf_counter() - start;
    const snakehead::HeapStats s = snakehead::heap_stats();
    std::fprintf(stderr, "time: %.4f s\n", elapsed);
    std::fprintf(stderr, "collector: %llu steps, %llu collections, %llu live objects, %llu live bytes, %llu pages\n",
                 static_cast<unsigned long long>(steps), static_cast<unsigned long long>(s.collections),
                 static_cast<unsigned long long>(s.live_objects), static_cast<unsigned long long>(s.live_bytes),
                 static_cast<unsigned long long>(s.pages));
}

}  // namespace

int main(int argc, char** argv)
{
    if (argc > 1)
        max_depth_arg = std::atoll(argv[1]);
    return snakehead::run_host(run, argc, argv);
}
