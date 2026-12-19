// SPDX-License-Identifier: MIT
// The mini collector's tagged edges (Tracer::tagged_edge): a 64-bit field holding an object's
// address plus a tag (snakehead's int word: a Big at its address + 1) keeps the object alive and
// is rewritten when a compaction moves it; a field without the tag (a small integer) is left
// alone. Built and run by tests/gc_mini_test.py, with SNAKEHEAD_GC_MINI_MOVE=1 (every
// collection compacts, and a moved block's old place is poisoned).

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

constexpr std::uint64_t tag = 1, mask = 3;

// a payload: no references, a pattern to check after moving
struct Payload : gc::Object {
    std::uint32_t n;
    std::uint32_t digits[13];
};
const gc::Type payload_type{sizeof(Payload)};

// a holder of tagged words: one may hold a Payload (address + 1), the others small integers
// (value * 2), bools (3, 7) or a payload in the high 32 bits' position of nothing
struct Holder : gc::Object {
    std::int64_t words[4];
};
void trace_holder(gc::Object *o, gc::Tracer &t) noexcept
{
    for (std::int64_t &w : static_cast<Holder *>(o)->words)
        t.tagged_edge(w, mask, tag);
}
const gc::Type holder_type{sizeof(Holder), trace_holder};

// a filler, dropped before the collection: the space the others slide down over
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

// the holder, reached from a root that updates it (its edge), so only the tagged words reach
// the payloads
struct HolderRoot : gc::Root {
    Holder *h = nullptr;
};
HolderRoot root;
void trace_root(const gc::Root *r, gc::Tracer &t) noexcept
{
    t.edge(static_cast<const HolderRoot *>(r)->h);
}

std::uintptr_t big_address(std::int64_t w) { return static_cast<std::uintptr_t>(static_cast<std::uint64_t>(w) - tag); }

// Everything made here, out of the caller's frame: no stale copy of a payload's address is left
// on the stack for the conservative scan to pin it by.
__attribute__((noinline)) void build(int fillers)
{
    // fillers on both sides of each, so that whichever way the arena fills, freed space lies
    // below the payload (the holder, which a global holds, may be pinned by the data's scan)
    for (int i = 0; i < fillers; i++)
        (void)make<Filler>(filler_type);
    Payload *p = make<Payload>(payload_type);
    for (int i = 0; i < fillers; i++)
        (void)make<Filler>(filler_type);
    Holder *h = make<Holder>(holder_type);
    root.h = h;
    for (int i = 0; i < fillers; i++)
        (void)make<Filler>(filler_type);
    p->n = 13;
    for (std::uint32_t i = 0; i < 13; i++)
        p->digits[i] = 0x1000u + i;
    h->words[0] = static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(p)) + static_cast<std::int64_t>(tag);
    h->words[1] = 42 * 2;   // a small integer
    h->words[2] = 7;        // True
    h->words[3] = -(std::int64_t{1} << 40) * 2;   // a negative small integer
    std::memset(&p, 0, sizeof p);
}

__attribute__((noinline)) void check_payload(const char *when)
{
    const Holder *h = root.h;
    const std::int64_t w = h->words[0];
    CHECK((static_cast<std::uint64_t>(w) & mask) == tag);
    const auto *p = reinterpret_cast<const Payload *>(big_address(w));
    CHECK(gc::mini::is_reference(p));
    CHECK(p->type == &payload_type);
    CHECK(p->n == 13);
    for (std::uint32_t i = 0; i < 13; i++)
        CHECK(p->digits[i] == 0x1000u + i);
    CHECK(h->words[1] == 84);
    CHECK(h->words[2] == 7);
    CHECK(h->words[3] == -(std::int64_t{1} << 40) * 2);
    if (failures != 0)
        std::fprintf(stderr, "  (%s)\n", when);
}

// The stack below here cleared: the frames of build() and check_payload() left copies of the
// payload's word there, which the conservative scan would take for a pin.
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

}  // namespace

int main()
{
    setenv("SNAKEHEAD_GC_MINI_MOVE", "1", 1);
    root.trace_root = trace_root;
    if (gc::link_root(&root) != gc::Status::ok)
        return 1;
    build(40);
    // the addresses complemented: a copy on the stack would pin the blocks for the scan
    const std::uintptr_t holder_before = ~reinterpret_cast<std::uintptr_t>(root.h);
    const std::uintptr_t payload_before = ~big_address(root.h->words[0]);
    check_payload("before");
    if (collect() != gc::Status::ok)
        return 1;
    check_payload("after the first collection");
    const bool moved = ~big_address(root.h->words[0]) != payload_before;
    std::printf("holder %s, payload %s\n", ~reinterpret_cast<std::uintptr_t>(root.h) != holder_before ? "moved" : "stayed",
                moved ? "moved" : "stayed");
    CHECK(moved);   // the fillers below it were freed: it slides down unless something pinned it
    // more collections, and garbage between them
    for (int round = 0; round < 5; round++) {
        for (int i = 0; i < 30; i++)
            (void)make<Filler>(filler_type);
        if (collect() != gc::Status::ok)
            return 1;
        check_payload("after a later collection");
    }
    // unreached once the holder lets go: freed
    root.h->words[0] = 2;
    if (collect() != gc::Status::ok)
        return 1;
    std::printf(failures == 0 ? "gc_mini tagged: ok\n" : "gc_mini tagged: %d failure(s)\n", failures);
    return failures == 0 ? 0 : 1;
}
