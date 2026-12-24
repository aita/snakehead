// SPDX-License-Identifier: MIT
// The heap's figures and a step of a given time, as a host has them (snakehead_heap_info,
// snakehead_collect_within) and as a script does (heap_info, collect_for), whose collect_for does
// nothing under a host's entry.
#include "snakehead/snakehead.hpp"
#include "snakehead/check.hpp"
#include "snakehead/host.h"

#include <cstdio>

using namespace snakehead;

namespace {

int failures = 0;

void expect(bool ok, const char* what)
{
    if (!ok) {
        std::printf("FAIL: %s\n", what);
        failures++;
    }
}

struct snakehead_heap_info info()
{
    struct snakehead_heap_info i;
    snakehead_heap_info(&i);
    return i;
}

void garbage(int n)
{
    for (int i = 0; i < n; ++i) {
        list<Int> xs;
        for (int k = 0; k < 64; ++k)
            xs.append(k);
    }
}

}  // namespace

int main()
{
    const auto start = info();
    expect(start.collections == 0 && start.last_pause_ns == 0 && start.longest_pause_ns == 0, "nothing at the start");
    expect(snakehead_collect_within(1000000) == 1, "a step with nothing to do");
    expect(info().last_pause_ns == 0, "... is no pause");

    bool did = true;
    int inside = 1;
    garbage(20000);
    const auto full = info();
#if defined(SNAKEHEAD_GC_MINI)
    // (it collects inside an allocation, where its arena is full, so most of the garbage is gone again; and
    // it scans the stack, so a step is safe, and is done, while script code runs)
    constexpr bool mini = true;
    expect(full.used_bytes > 0 && full.collections > 0, "what was allocated is in used_bytes");
#else
    constexpr bool mini = false;
    expect(full.used_bytes > (std::uint64_t{4} << 20), "what was allocated is in used_bytes");
#endif
    (void)enter([&] {
        did = collect_for(1000);
        inside = snakehead_collect_within(1000000);
    });
    expect(!did, "collect_for() under a host's entry does nothing");
    expect((inside == 0) == !mini, "nor does the host's step while script code runs");
    expect(mini || (info().collections == full.collections && info().last_pause_ns == full.last_pause_ns), "... and counts nothing");

    for (int i = 0; i < 1000 && (info().collections == full.collections || detail::collecting()); ++i)
        (void)snakehead_collect_within(200000);
    const auto after = info();
    expect(after.collections == full.collections + 1, "a collection in steps");
    expect(after.used_bytes < full.used_bytes, "it freed the garbage");
    expect(after.last_pause_ns > 0 && after.longest_pause_ns >= after.last_pause_ns, "the steps are pauses");
    const MemoryFigures f = memory_figures();
    expect(f.collections == after.collections && f.longest_pause_ns == after.longest_pause_ns, "memory_figures() has the same");
    expect(after.shared_collections == 0 && f.shared_collections == 0, "no shared heap's cycle with one thread");
    expect(heap::longest_pause() == static_cast<double>(after.longest_pause_ns) / 1000.0, "a script's are microseconds");
    if (failures == 0)
        std::printf("ok\n");
    return failures == 0 ? 0 : 1;
}
