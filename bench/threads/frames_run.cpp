// SPDX-License-Identifier: MIT
// The host of frames.py: its frame() under a host entry, then the collector for what a frame leaves over
// (2 ms), then a wait for the next one, 60 a second.
//     frames THREADS LIVE FRAMES
#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <thread>
#include <vector>

import snakehead;
import frames;

namespace {

int threads = 3, live = 1000000, frame_count = 600;

double ms(std::chrono::steady_clock::duration d)
{
    return std::chrono::duration<double, std::milli>(d).count();
}

void print(const char* what, std::vector<double> v)
{
    std::sort(v.begin(), v.end());
    std::printf("%-22s p50 %.3f  p99 %.3f  longest %.3f ms\n", what, v[v.size() / 2], v[v.size() * 99 / 100], v.back());
}

void run()
{
    snakehead::Handle<snk::frames::World*> world;
    if (snakehead::guarded_call([] { snk::frames::snk_h_start(); }))
        std::exit(3);
    if (snakehead::guarded_call([&] { world = snk::frames::setup(snakehead::Int(threads), snakehead::Int(live)); }))
        std::exit(3);
    std::vector<double> script, collector;
    auto next = std::chrono::steady_clock::now();
    for (int i = 0; i < frame_count; ++i) {
        const auto a = std::chrono::steady_clock::now();
        if (snakehead::guarded_call([&] { snk::frames::frame(world.get()); }))
            std::exit(3);
        const auto b = std::chrono::steady_clock::now();
        snakehead::collect_within(2'000'000);
        const auto c = std::chrono::steady_clock::now();
        script.push_back(ms(b - a));
        collector.push_back(ms(c - b));
        next = std::max(next + std::chrono::microseconds(16667), c);
        std::this_thread::sleep_until(next);
    }
    std::int64_t left = 0;
    if (snakehead::guarded_call([&] { left = snk::frames::finish(world.get()).value(); }))
        std::exit(3);
    std::printf("%lld nodes\n", static_cast<long long>(left));
    print("frame()", script);
    print("collect_within(2 ms)", collector);
}

}  // namespace

int main(int argc, char** argv)
{
    if (argc > 3) {
        threads = std::atoi(argv[1]);
        live = std::atoi(argv[2]);
        frame_count = std::atoi(argv[3]);
    }
    return snakehead::run_host(run, argc, argv);
}
