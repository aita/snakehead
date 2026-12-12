// SPDX-License-Identifier: MIT
/*
 * The collector's allocation fast path, in ns per object: allocate() and adopt()
 * of a 32-byte object with no finalizer, in batches between whole collections
 * (only the batches are timed, so the cells come from the free lists the sweep
 * rebuilt, or from bumping a page). S1 measured the cost of reaching the
 * heap through the thread's current heap with it: once per call (the forms
 * without a heap), and once per object (the Heap & forms, as Snakehead's make<T>).
 * Not part of the test runners; build it optimized with the collector alone,
 * from snakehead/runtime:
 *
 *     clang++ -std=c++20 -O2 -fno-exceptions -fno-rtti -Iinclude bench/gc/gc_alloc.cpp src/gc/gc.cpp -o gc_alloc
 *     cl /std:c++20 /O2 /GR- /EHs-c- /Iinclude bench\gc\gc_alloc.cpp src\gc\gc.cpp
 */
#include "snakehead/gc/gc.hpp"

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <vector>

namespace {

struct Cell : snakehead::gc::Object {
    std::uint64_t a, b, c;
};
const snakehead::gc::Type cell_type{sizeof(Cell), nullptr, nullptr, false, 1};

constexpr int batch = 100000;
constexpr int rounds = 200;

/* Each object reaches the current heap in each call, or once. */
template <bool Once>
bool measure(const char *what, std::vector<void *> &keep) noexcept
{
    std::vector<double> ns;
    for (int r = 0; r < rounds; ++r) {
        const auto start = std::chrono::steady_clock::now();
        for (int i = 0; i < batch; ++i) {
            void *p = nullptr;
            if constexpr (Once) {
                snakehead::gc::Heap &h = snakehead::gc::current_heap();
                if (snakehead::gc::allocate(h, sizeof(Cell), &p) != snakehead::gc::Status::ok)
                    return false;
                static_cast<Cell *>(p)->type = &cell_type;
                if (snakehead::gc::adopt(h, p, static_cast<Cell *>(p)) != snakehead::gc::Status::ok)
                    return false;
            } else {
                if (snakehead::gc::allocate(sizeof(Cell), &p) != snakehead::gc::Status::ok)
                    return false;
                static_cast<Cell *>(p)->type = &cell_type;
                if (snakehead::gc::adopt(p, static_cast<Cell *>(p)) != snakehead::gc::Status::ok)
                    return false;
            }
            keep[i] = p;
        }
        const auto end = std::chrono::steady_clock::now();
        ns.push_back(std::chrono::duration<double, std::nano>(end - start).count() / batch);
        if (snakehead::gc::collect() != snakehead::gc::Status::ok)  /* no roots: every cell freed */
            return false;
    }
    std::sort(ns.begin(), ns.end());
    std::printf("allocate+adopt, 32 bytes, %s: median %.2f ns, min %.2f ns, p90 %.2f ns (%d batches of %d)\n",
                what, ns[ns.size() / 2], ns.front(), ns[ns.size() * 9 / 10], rounds, batch);
    return true;
}

}  // namespace

int main()
{
    std::vector<void *> keep(batch);
    if (!measure<false>("heap per call  ", keep) || !measure<true>("heap per object", keep))
        return 1;
    return keep[0] == nullptr;
}
