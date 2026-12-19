// SPDX-License-Identifier: MIT
// The mini collector's free block one granule larger than the request: take() gives it whole
// (its spare granule cannot be a block of its own, which needs two). The block's size is what the
// start bits say, so the allocation zeroes and counts the spare granule too, the sweep frees it
// with the block, and a compaction moves the block with it. Built and run by
// tests/gc_mini_test.py (no SNAKEHEAD_GC_MINI_MOVE: the collections here compact only when an
// allocation finds the free space in pieces), also with SNAKEHEAD_GC_MINI_NO_HOST_MALLOC, where
// glibc's heap is not scanned and so nothing moves.
// gc_mini_test: also -DSNAKEHEAD_GC_MINI_NO_HOST_MALLOC

#include <snakehead/gc/gc.hpp>
#include <snakehead/gc/mini.hpp>

#include <cstdio>
#include <cstdlib>
#include <cstring>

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

constexpr std::size_t gran = 8;

// a keeper: two granules, pinned by the global that holds it
struct Keeper : gc::Object {
    unsigned char pad[2 * gran - sizeof(gc::Object)];
};
// a hole: five granules, dropped to leave a free block of five between two keepers
struct Hole : gc::Object {
    unsigned char pad[5 * gran - sizeof(gc::Object)];
};
// the object asked for: four granules, so a hole is one granule too big for it
struct Asked : gc::Object {
    std::uint64_t data[2];
    unsigned char pad[4 * gran - sizeof(gc::Object) - 2 * sizeof(std::uint64_t)];
};
static_assert(sizeof(Keeper) == 2 * gran);
static_assert(sizeof(Hole) == 5 * gran);
static_assert(sizeof(Asked) == 4 * gran);

const gc::Type keeper_type{sizeof(Keeper)};
const gc::Type hole_type{sizeof(Hole)};
const gc::Type asked_type{sizeof(Asked)};

template <class T>
T *make(const gc::Type &ty)
{
    void *cell = nullptr;
    if (gc::allocate(sizeof(T), &cell) != gc::Status::ok)
        return nullptr;
    gc::set_constructing(&ty);
    T *o = new (cell) T();
    gc::set_constructing(nullptr);
    if (gc::adopt(cell, o) != gc::Status::ok)
        std::abort();
    return o;
}

// The arena filled: keepers and holes in turn, then keepers in what is left. Globals, which the
// conservative scan of the data reads: each pins its block.
constexpr int cap = 4096;
Keeper *keepers[cap];
Hole *holes[cap];
std::uintptr_t hole_at[cap];   // the holes' addresses, complemented (not a pin)
int nkeepers = 0, nholes = 0;

// the asked-for object, reached from a holder's field (a precise edge, which a compaction
// updates); the holder is pinned by the global that holds it, as a root would pin the object
struct Holder : gc::Object {
    Asked *a = nullptr;
};
void trace_holder(gc::Object *o, gc::Tracer &t) noexcept { t.edge(static_cast<Holder *>(o)->a); }
const gc::Type holder_type{sizeof(Holder), trace_holder};
Holder *holder = nullptr;

__attribute__((noinline)) void fill()
{
    for (;;) {
        Hole *h = make<Hole>(hole_type);
        if (h == nullptr)
            break;
        hole_at[nholes] = ~reinterpret_cast<std::uintptr_t>(h);
        holes[nholes++] = h;
        Keeper *k = make<Keeper>(keeper_type);
        if (k == nullptr)
            break;
        keepers[nkeepers++] = k;
        if (nholes == cap)
            std::abort();
    }
    // the rest in keepers: nothing of four granules or of six and more is left free
    while (Keeper *k = make<Keeper>(keeper_type)) {
        keepers[nkeepers++] = k;
        if (nkeepers == cap)
            std::abort();
    }
}

// The stack below here cleared: the frames above left copies of the holes' addresses, which the
// conservative scan would take for pins.
__attribute__((noinline)) void scrub()
{
    volatile char below[16384];
    for (char &c : const_cast<char (&)[16384]>(below))
        c = 0;
}

int hole_index(std::uintptr_t p)
{
    for (int i = 0; i < nholes; i++)
        if (~hole_at[i] == p)
            return i;
    return -1;
}

__attribute__((noinline)) void make_asked()
{
    holder->a = make<Asked>(asked_type);
}

__attribute__((noinline)) bool spare_zeroed()
{
    const auto *spare = reinterpret_cast<const unsigned char *>(holder->a) + 4 * gran;
    for (std::size_t i = 0; i < gran; i++)
        if (spare[i] != 0)
            return false;
    return true;
}

}  // namespace

int main()
{
    holder = make<Holder>(holder_type);
    if (holder == nullptr)
        return 1;
    fill();
    CHECK(nholes > 10);
    // the holes dropped: each a free block of five granules between two pinned keepers
    for (int i = 0; i < nholes; i++)
        holes[i] = nullptr;
    scrub();
    if (gc::collect() != gc::Status::ok)
        return 1;
    const gc::mini::Figures before = gc::mini::figures();
    CHECK(before.live_bytes + before.free_bytes == before.arena_bytes);
    CHECK(before.largest_free == 5 * gran);   // no block of four, nor of six and more

    // asked for four granules: a hole, whole, with its spare granule
    // (the hole is poisoned by a debug build's sweep, so the zeroed spare is the allocation's)
    make_asked();
    CHECK(holder->a != nullptr);
    if (holder->a == nullptr)
        return 1;
    const int at = hole_index(reinterpret_cast<std::uintptr_t>(holder->a));
    CHECK(at >= 0);
    CHECK(gc::mini::figures().free_bytes == before.free_bytes - 5 * gran);
    CHECK(spare_zeroed());
    holder->a->data[0] = 0x5a5a5a5a5a5a5a5aull;
    holder->a->data[1] = 0xa5a5a5a5a5a5a5a5ull;

    // a collection keeps the block whole: live and free still add up to the arena
    scrub();
    if (gc::collect() != gc::Status::ok)
        return 1;
    gc::mini::Figures f = gc::mini::figures();
    CHECK(f.live_bytes + f.free_bytes == f.arena_bytes);
    CHECK(f.free_bytes == before.free_bytes - 5 * gran);

    // the keeper below it let go, and a request larger than any free block: a compaction, which
    // slides the asked-for block (spare granule and all) down over that hole and that keeper
    const std::uintptr_t was = ~reinterpret_cast<std::uintptr_t>(holder->a);
    for (int i = 0; i < nkeepers; i++)
        if (reinterpret_cast<std::uintptr_t>(keepers[i]) + 2 * gran == ~hole_at[at])
            keepers[i] = nullptr;
    scrub();
    void *big = nullptr;
    CHECK(gc::allocate(1024, &big) == gc::Status::out_of_memory);
#if defined(SNAKEHEAD_GC_MINI_NO_HOST_MALLOC)
    constexpr bool moves = false;   // (glibc's heap unscanned: compaction refused)
#else
    constexpr bool moves = true;
#endif
    CHECK((gc::mini::figures().compactions >= 1) == moves);
    // (complemented, as `was` is: a copy on the stack would pin the block)
    const std::uintptr_t now = ~reinterpret_cast<std::uintptr_t>(holder->a);
    std::printf("asked-for block %s by %ld bytes\n", now != was ? "moved" : "stayed",
                static_cast<long>(now - was));
    CHECK((now != was) == moves);
    CHECK(holder->a->type == &asked_type);
    CHECK(holder->a->data[0] == 0x5a5a5a5a5a5a5a5aull);
    CHECK(holder->a->data[1] == 0xa5a5a5a5a5a5a5a5ull);
    f = gc::mini::figures();
    CHECK(f.live_bytes + f.free_bytes == f.arena_bytes);

    // dropped: its five granules come back with it
    const std::size_t free_held = f.free_bytes;
    holder->a = nullptr;
    scrub();
    if (gc::collect() != gc::Status::ok)
        return 1;
    f = gc::mini::figures();
    CHECK(f.free_bytes == free_held + 5 * gran);
    CHECK(f.live_bytes + f.free_bytes == f.arena_bytes);

    std::printf(failures == 0 ? "gc_mini spare granule: ok\n" : "gc_mini spare granule: %d failure(s)\n", failures);
    return failures == 0 ? 0 : 1;
}
