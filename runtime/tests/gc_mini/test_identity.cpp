// SPDX-License-Identifier: MIT
// The mini collector's identity numbers (gc::identity; Snakehead's id() and object.__hash__): an
// object asked its number is not pinned, so a compaction still moves it, and the number stays the
// same at its new address; numbers of objects alive together differ; an object made in a dead
// one's place is given a new one; memory outside the arena gives its address. Built and run by
// tests/gc_mini_test.py, with SNAKEHEAD_GC_MINI_MOVE=1 (every collection compacts, and a moved
// block's old place is poisoned).

#include <snakehead/gc/gc.hpp>
#include <snakehead/gc/mini.hpp>

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <new>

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

constexpr int count = 8;

struct Payload : gc::Object {
    std::uint64_t serial;
    std::uint64_t pad[5];
};
const gc::Type payload_type{sizeof(Payload)};

// the payloads' holder, reached from a root: precise edges only, so a payload is not pinned
struct Holder : gc::Object {
    Payload *p[count];
};
void trace_holder(gc::Object *o, gc::Tracer &t) noexcept
{
    for (Payload *&p : static_cast<Holder *>(o)->p)
        t.edge(p);
}
const gc::Type holder_type{sizeof(Holder), trace_holder};

struct Filler : gc::Object {
    std::uint64_t pad[7];
};
const gc::Type filler_type{sizeof(Filler)};

template <class T>
T *make(const gc::Type &ty)
{
    void *cell = nullptr;
    if (gc::allocate(sizeof(T), &cell) != gc::Status::ok)
        std::abort();
    gc::set_constructing(&ty);
    T *o = new (cell) T();
    gc::set_constructing(nullptr);
    if (gc::adopt(cell, o) != gc::Status::ok)
        std::abort();
    return o;
}

struct HolderRoot : gc::Root {
    Holder *h = nullptr;
};
HolderRoot root;
void trace_root(const gc::Root *r, gc::Tracer &t) noexcept
{
    t.edge(static_cast<const HolderRoot *>(r)->h);
}

// the numbers asked, and the payloads' addresses complemented (a plain copy would pin them)
std::uint64_t numbers[count];
std::uintptr_t hidden_before[count];

std::uint64_t number_of(const gc::Object *o)
{
    std::uint64_t n = 0;
    CHECK(gc::identity(o, &n) == gc::Status::ok);
    return n;
}

// Everything made here, out of the caller's frame: no stale copy of a payload's address is left
// on the stack for the conservative scan to pin it by.
__attribute__((noinline)) void build(int fillers)
{
    Holder *h = make<Holder>(holder_type);
    root.h = h;
    for (int i = 0; i < count; i++) {
        for (int k = 0; k < fillers; k++)
            (void)make<Filler>(filler_type);
        Payload *p = make<Payload>(payload_type);
        p->serial = 100 + static_cast<std::uint64_t>(i);
        h->p[i] = p;
        numbers[i] = number_of(p);
        hidden_before[i] = ~reinterpret_cast<std::uintptr_t>(p);
        std::memset(&p, 0, sizeof p);
    }
}

__attribute__((noinline)) void scrub()
{
    volatile char below[16384];
    for (char &c : const_cast<char (&)[16384]>(below))
        c = 0;
}

gc::Status collect()
{
    scrub();
    return gc::collect();
}

// the payloads intact and their numbers the same; how many moved
__attribute__((noinline)) int check(const char *when)
{
    int moved = 0;
    const int before = failures;
    for (int i = 0; i < count; i++) {
        const Payload *p = root.h->p[i];
        CHECK(p->type == &payload_type);
        CHECK(p->serial == 100 + static_cast<std::uint64_t>(i));
        CHECK(number_of(p) == numbers[i]);
        if (~reinterpret_cast<std::uintptr_t>(p) != hidden_before[i])
            moved += 1;
    }
    if (failures != before)
        std::fprintf(stderr, "  (%s)\n", when);
    return moved;
}

}  // namespace

int main()
{
    setenv("SNAKEHEAD_GC_MINI_MOVE", "1", 1);
    root.trace_root = trace_root;
    if (gc::link_root(&root) != gc::Status::ok)
        return 1;
    build(10);
    for (int i = 0; i < count; i++) {
        CHECK(numbers[i] % 2 == 1);
        for (int k = 0; k < i; k++)
            CHECK(numbers[i] != numbers[k]);
    }
    (void)check("before");
    if (collect() != gc::Status::ok)
        return 1;
    const int moved = check("after the first collection");
    std::printf("%d of %d payloads moved\n", moved, count);
    CHECK(moved > 0);   // asked their numbers, they are not pinned: the fillers' space is slid over
    for (int round = 0; round < 5; round++) {
        for (int k = 0; k < 40; k++)
            (void)make<Filler>(filler_type);
        if (collect() != gc::Status::ok)
            return 1;
        (void)check("after a later collection");
    }
    // a payload let go: its number is not given to what is made after it
    root.h->p[0] = nullptr;
    if (collect() != gc::Status::ok)
        return 1;
    for (int k = 0; k < 64; k++) {
        const std::uint64_t n = number_of(make<Payload>(payload_type));
        for (int i = 0; i < count; i++)
            CHECK(n != numbers[i]);
    }
    // outside the arena: the address
    alignas(16) unsigned char frame[sizeof(Payload)] = {};
    std::uint64_t n = 1;
    CHECK(gc::identity(reinterpret_cast<const gc::Object *>(frame), &n) == gc::Status::ok);
    CHECK(n == static_cast<std::uint64_t>(reinterpret_cast<std::uintptr_t>(frame)));
    std::printf(failures == 0 ? "gc_mini identity: ok\n" : "gc_mini identity: %d failure(s)\n", failures);
    return failures == 0 ? 0 : 1;
}
