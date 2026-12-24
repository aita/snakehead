// SPDX-License-Identifier: MIT
// The mini collector scans the C++ heap (runtime/src/gc/mini_host_malloc.inc): an object that only
// a std::vector holds, and one that only a global holds, are kept and one that nothing holds is freed; blocks of every kind of
// new are usable, aligned and given back. Built twice: with malloc replaced, as on Linux, and
// with operator new replaced, as on Windows and macOS.
// gc_mini_test: also -DSNAKEHEAD_GC_MINI_OPERATOR_NEW

#include <snakehead/gc/gc.hpp>
#include <snakehead/gc/mini.hpp>

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <new>
#include <vector>

namespace gc = snakehead::gc;

namespace {

int failures = 0;
#define CHECK(c)                                                              \
    do {                                                                      \
        if (!(c)) {                                                           \
            std::fprintf(stderr, "%s:%d: CHECK failed: %s\n", __FILE__, __LINE__, #c); \
            failures += 1;                                                    \
        }                                                                     \
    } while (0)

struct Small : gc::Object {
    std::uint64_t serial = 0;
};
const gc::Type small_type{sizeof(Small), [](gc::Object *, gc::Tracer &) noexcept {}};

Small *make(std::uint64_t serial)
{
    void *cell = nullptr;
    if (gc::allocate(sizeof(Small), &cell) != gc::Status::ok)
        std::abort();
    gc::set_constructing(&small_type);
    Small *o = new (cell) Small();
    gc::set_constructing(nullptr);
    if (gc::adopt(cell, o) != gc::Status::ok)
        std::abort();
    o->serial = serial;
    return o;
}

std::vector<Small *> *held;
Small *in_data = nullptr;

__attribute__((noinline)) void fill()
{
    held = new std::vector<Small *>;
    for (std::uint64_t i = 0; i < 100; i++) {
        held->push_back(make(i));
        (void)make(1000 + i);   // (held by nothing)
    }
    in_data = make(7777);
}

__attribute__((noinline)) void clear_stack()
{
    volatile char room[4096];
    std::memset(const_cast<char *>(room), 0, sizeof room);
}

struct alignas(256) Aligned {
    char c[256];
};

}  // namespace

int main()
{
    fill();
    clear_stack();
    CHECK(gc::collect() == gc::Status::ok);
    const auto live = gc::mini::figures().live_bytes;
    CHECK(live >= 101 * sizeof(Small));
    CHECK(live < 150 * (sizeof(Small) + 16));   // (the hundred that nothing holds are gone)
    for (int i = 0; i < 200; i++)
        (void)make(5000);   // (what was freed wrongly would be written over)
    for (std::uint64_t i = 0; i < 100; i++)
        CHECK((*held)[i]->serial == i);
    CHECK(in_data->serial == 7777);

    // let go of, a vector's block holds nothing: its objects go too
    delete held;
    held = nullptr;
    clear_stack();
    CHECK(gc::collect() == gc::Status::ok);
    CHECK(gc::mini::figures().live_bytes < 30 * (sizeof(Small) + 16));

    std::vector<Aligned *> aligned;
    for (int i = 0; i < 50; i++) {
        aligned.push_back(new Aligned);
        CHECK(reinterpret_cast<std::uintptr_t>(aligned.back()) % 256 == 0);
        std::memset(aligned.back()->c, i, sizeof(Aligned));
    }
    for (int i = 0; i < 50; i++) {
        CHECK(aligned[static_cast<std::size_t>(i)]->c[255] == i);
        delete aligned[static_cast<std::size_t>(i)];
    }
    char *big = new char[20u << 20];   // (more than the region is grown by at a time)
    big[(20u << 20) - 1] = 1;
    delete[] big;
    char *none = new (std::nothrow) char[std::size_t{1} << 40];
    CHECK(none == nullptr);

    std::printf("%s\n", failures == 0 ? "ok" : "FAILED");
    return failures == 0 ? 0 : 1;
}
