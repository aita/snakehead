// SPDX-License-Identifier: MIT
// The mini collector's arenas past the first (runtime/include/snakehead/gc/mini.hpp, "More
// arenas"): a large object goes to the large-object arena, never moves, and its fields are
// updated when the small objects they reach move; when the arenas are full of live objects,
// allocation goes on in arenas the host's malloc gives (small ones, and large ones once the
// large arena is full), every object reachable and intact after collections that compact; what
// is let go is freed in every arena. Built and run by tests/gc_mini_test.py (a 64 KiB first
// arena), with SNAKEHEAD_GC_MINI_MOVE=1 (every collection compacts, and a moved block's old
// place is poisoned).
// gc_mini_test: grows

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

// a small object: a serial, and the next of a chain (a precise edge)
struct Small : gc::Object {
    Small *next = nullptr;
    std::uint64_t serial = 0;
    std::uint64_t pad[3];
};
void trace_small(gc::Object *o, gc::Tracer &t) noexcept { t.edge(static_cast<Small *>(o)->next); }
const gc::Type small_type{sizeof(Small), trace_small};

// a large object (8 KiB): a serial, a small object it reaches, its data, the next large one
struct Large : gc::Object {
    Large *next = nullptr;
    Small *small = nullptr;
    std::uint64_t serial = 0;
    std::uint64_t data[1020];
};
static_assert(sizeof(Large) >= 8192);
void trace_large(gc::Object *o, gc::Tracer &t) noexcept
{
    t.edge(static_cast<Large *>(o)->next);
    t.edge(static_cast<Large *>(o)->small);
}
const gc::Type large_type{sizeof(Large), trace_large};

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

struct Chains : gc::Root {
    Small *smalls = nullptr;
    Large *larges = nullptr;
};
Chains root;
void trace_root(const gc::Root *r, gc::Tracer &t) noexcept
{
    t.edge(static_cast<const Chains *>(r)->smalls);
    t.edge(static_cast<const Chains *>(r)->larges);
}

// the large-object arena, given before the first allocation
alignas(16) unsigned char large_arena[64 << 10];
bool in_large_arena(const void *p)
{
    return p >= static_cast<const void *>(large_arena) && p < static_cast<const void *>(large_arena + sizeof large_arena);
}

// the first large object's address, complemented (a plain copy would pin it)
std::uintptr_t first_large = 0;
std::uintptr_t first_small_of_large = 0;

// Everything made here, out of the caller's frame: no stale copy of an address is left on the
// stack for the conservative scan to pin a block by.
__attribute__((noinline)) bool add_smalls(int n, std::uint64_t from)
{
    for (int i = 0; i < n; i++) {
        Small *s = make<Small>(small_type);
        if (s == nullptr)
            return false;
        s->serial = from + static_cast<std::uint64_t>(i);
        s->next = root.smalls;
        root.smalls = s;
    }
    return true;
}

__attribute__((noinline)) bool add_larges(int n, std::uint64_t from)
{
    for (int i = 0; i < n; i++) {
        Small *s = make<Small>(small_type);
        if (s == nullptr)
            return false;
        s->serial = 7000 + from + static_cast<std::uint64_t>(i);
        Large *l = make<Large>(large_type);
        if (l == nullptr)
            return false;
        l->serial = from + static_cast<std::uint64_t>(i);
        l->small = s;
        for (std::uint64_t k = 0; k < 1020; k++)
            l->data[k] = l->serial * 1000 + k;
        l->next = root.larges;
        root.larges = l;
        if (first_large == 0) {
            first_large = ~reinterpret_cast<std::uintptr_t>(l);
            first_small_of_large = ~reinterpret_cast<std::uintptr_t>(s);
        }
    }
    return true;
}

// garbage: small objects made and dropped
__attribute__((noinline)) void churn(int n)
{
    for (int i = 0; i < n; i++)
        (void)make<Small>(small_type);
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

// the chains intact: n smalls with serials n-1 .. 0 (newest first), m larges likewise
__attribute__((noinline)) void check(int n, int m, const char *when)
{
    const int before = failures;
    int i = n;
    for (const Small *s = root.smalls; s != nullptr; s = s->next) {
        i -= 1;
        CHECK(s->type == &small_type);
        CHECK(s->serial == static_cast<std::uint64_t>(i));
    }
    CHECK(i == 0);
    int j = m;
    for (const Large *l = root.larges; l != nullptr; l = l->next) {
        j -= 1;
        CHECK(l->type == &large_type);
        CHECK(l->serial == static_cast<std::uint64_t>(j));
        CHECK(l->small != nullptr && l->small->type == &small_type && l->small->serial == 7000 + l->serial);
        bool data_ok = true;
        for (std::uint64_t k = 0; k < 1020; k++)
            data_ok = data_ok && l->data[k] == l->serial * 1000 + k;
        CHECK(data_ok);
    }
    CHECK(j == 0);
    if (failures != before)
        std::fprintf(stderr, "  (%s)\n", when);
}

const Large *oldest_large()
{
    const Large *l = root.larges;
    while (l != nullptr && l->next != nullptr)
        l = l->next;
    return l;
}

}  // namespace

int main()
{
    setenv("SNAKEHEAD_GC_MINI_MOVE", "1", 1);
    CHECK(gc::mini::set_large_arena(large_arena, sizeof large_arena));
    root.trace_root = trace_root;
    if (gc::link_root(&root) != gc::Status::ok)
        return 1;

    // a large object goes to the large arena, a small one does not (garbage first, below it,
    // for its small object to slide over)
    churn(200);
    CHECK(add_larges(1, 0));
    CHECK(in_large_arena(root.larges));
    CHECK(!in_large_arena(root.larges->small));
    CHECK(gc::mini::figures().arenas == 2);

    // small objects moved by compactions; the large one stays, and its field follows its small one
    churn(200);
    CHECK(add_smalls(100, 0));
    churn(200);
    CHECK(collect() == gc::Status::ok);
    CHECK(collect() == gc::Status::ok);
    check(100, 1, "after compactions");
    CHECK(~reinterpret_cast<std::uintptr_t>(oldest_large()) == first_large);
    const bool small_moved = ~reinterpret_cast<std::uintptr_t>(oldest_large()->small) != first_small_of_large;
    std::printf("the large object stayed; its small object %s\n", small_moved ? "moved" : "did not move");
    CHECK(small_moved);

    // live data past the first arena (64 KiB) and the large one: more arenas, all reachable
    CHECK(add_smalls(2900, 100));                 // 2,900 more of 48 bytes: about 136 KiB
    CHECK(add_larges(19, 1));                      // 19 more of 8 KiB: 152 KiB
    const gc::mini::Figures grown = gc::mini::figures();
    std::printf("arenas %lu, %lu bytes\n", static_cast<unsigned long>(grown.arenas),
                static_cast<unsigned long>(grown.arena_bytes));
    CHECK(grown.arenas > 2);
    CHECK(collect() == gc::Status::ok);
    check(3000, 20, "after growing");
    CHECK(~reinterpret_cast<std::uintptr_t>(oldest_large()) == first_large);

    // garbage in every arena freed: the chains let go, all but the first large object
    root.smalls = nullptr;
    root.larges = const_cast<Large *>(oldest_large());
    CHECK(collect() == gc::Status::ok);
    check(0, 1, "after letting go");
    const gc::mini::Figures after = gc::mini::figures();
    std::printf("live %lu bytes after letting go\n", static_cast<unsigned long>(after.live_bytes));
    CHECK(after.live_bytes < 16 << 10);
    CHECK(after.arenas == grown.arenas);   // (an arena once given is kept)

    // and the freed space used again before growing more
    CHECK(add_smalls(2000, 0));
    CHECK(gc::mini::figures().arenas == grown.arenas);
    check(2000, 1, "after reuse");

    std::printf(failures == 0 ? "gc_mini arenas: ok\n" : "gc_mini arenas: %d failure(s)\n", failures);
    return failures == 0 ? 0 : 1;
}
