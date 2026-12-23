// SPDX-License-Identifier: MIT
/*
 * What large objects cost in memory (the review): the process's
 * resident memory against the bytes asked for, at the peak, after a mass death
 * and after the mix of sizes shifts; and the count of its memory mappings.
 *
 * - peak: `count` large objects of sizes drawn from mix A (most between 300
 *   bytes and 16 KiB, one in sixteen between 16 and 200 KiB), every byte
 *   written;
 * - after a mass death: all but one in a hundred dropped, three collections;
 * - after the shift: `count` objects of mix B (other sizes: between 700 bytes
 *   and 9 KiB, one in sixteen between 30 and 400 KiB) beside the survivors;
 * - after its death: those dropped too, three collections.
 *
 * Uses the collector's public entries alone, so the same file measures a tree
 * from before the large objects became cells of the heap's pages. Linux only
 * (it reads /proc/self/statm and /proc/self/maps). Not part of the test
 * runners; from snakehead/runtime:
 *
 *     clang++ -std=c++20 -O2 -fno-exceptions -fno-rtti -Iinclude bench/gc/gc_large_memory.cpp src/gc/gc.cpp -o gc_large_memory -pthread
 */
#include "snakehead/gc/gc.hpp"

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

using snakehead::gc::Object;
using snakehead::gc::Status;
using snakehead::gc::Tracer;
using snakehead::gc::Type;

namespace {

const Type blob{0, nullptr};

std::uint64_t rng_state = 0x9e3779b97f4a7c15ULL;
std::uint64_t rng() noexcept
{
    rng_state ^= rng_state << 13;
    rng_state ^= rng_state >> 7;
    rng_state ^= rng_state << 17;
    return rng_state;
}

struct Keep {
    std::vector<Object *> all;
    std::uint64_t bytes = 0;
};

void trace_keep(Tracer &t, void *data) noexcept
{
    for (Object *o : static_cast<Keep *>(data)->all)
        t.mark(o);
}

Object *make(std::size_t bytes) noexcept
{
    void *p = nullptr;
    if (snakehead::gc::allocate(bytes, &p) != Status::ok) {
        std::fprintf(stderr, "gc_large_memory: out of memory\n");
        std::exit(1);
    }
    const Type *type = &blob;
    std::memset(p, 0x5a, bytes);
    std::memcpy(p, &type, sizeof type);
    if (snakehead::gc::adopt(p, static_cast<Object *>(p)) != Status::ok)
        std::exit(1);
    return static_cast<Object *>(p);
}

std::size_t size_a() noexcept
{
    if (rng() % 16 == 0)
        return 16 * 1024 + rng() % (184 * 1024);
    return 300 + rng() % 15700;
}

std::size_t size_b() noexcept
{
    if (rng() % 16 == 0)
        return 30 * 1024 + rng() % (370 * 1024);
    return 700 + rng() % 8300;
}

double resident_mb() noexcept
{
    std::FILE *f = std::fopen("/proc/self/statm", "r");
    if (f == nullptr)
        return -1;
    long total = 0, resident = 0;
    if (std::fscanf(f, "%ld %ld", &total, &resident) != 2)
        resident = -1;
    std::fclose(f);
    return static_cast<double>(resident) * 4096.0 / (1024.0 * 1024.0);
}

int mappings() noexcept
{
    std::FILE *f = std::fopen("/proc/self/maps", "r");
    if (f == nullptr)
        return -1;
    int lines = 0;
    for (int ch = std::fgetc(f); ch != EOF; ch = std::fgetc(f))
        lines += ch == '\n' ? 1 : 0;
    std::fclose(f);
    return lines;
}

void collect3() noexcept
{
    for (int i = 0; i < 3; ++i)
        if (snakehead::gc::collect() != Status::ok)
            std::exit(1);
}

void row(const char *what, const Keep &keep, double base) noexcept
{
    const double asked = static_cast<double>(keep.bytes) / (1024.0 * 1024.0);
    const double held = resident_mb() - base;
    std::printf("  %-22s %8zu objects, %8.1f MB asked for, %8.1f MB resident", what, keep.all.size(), asked, held);
    if (asked > 1.0)
        std::printf(" (x %.2f)", held / asked);
    std::printf(", %d mappings\n", mappings());
}

}  // namespace

int main(int argc, char **argv)
{
    const std::size_t count = argc > 1 ? std::strtoul(argv[1], nullptr, 10) : 40000;
    Keep keep;
    if (snakehead::gc::add_root_tracer(&trace_keep, &keep) != Status::ok)
        return 1;
    keep.all.reserve(2 * count);
    const double base = resident_mb();
    std::printf("gc_large_memory: %zu large objects a mix (resident memory over the %.1f MB at the start)\n", count, base);
    std::vector<std::size_t> sizes;
    for (std::size_t i = 0; i < count; ++i) {
        const std::size_t n = size_a();
        keep.all.push_back(make(n));
        sizes.push_back(n);
        keep.bytes += n;
    }
    row("peak (mix A)", keep, base);
    /* all but one in a hundred die */
    std::size_t kept = 0;
    std::uint64_t kept_bytes = 0;
    for (std::size_t i = 0; i < count; i += 100) {
        keep.all[kept++] = keep.all[i];
        kept_bytes += sizes[i];
    }
    keep.all.resize(kept);
    keep.bytes = kept_bytes;
    collect3();
    row("after a mass death", keep, base);
    for (std::size_t i = 0; i < count; ++i) {
        const std::size_t n = size_b();
        keep.all.push_back(make(n));
        keep.bytes += n;
    }
    row("after the shift (mix B)", keep, base);
    keep.all.resize(kept);
    keep.bytes = kept_bytes;
    collect3();
    row("after its death", keep, base);
    return 0;
}
