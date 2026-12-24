// SPDX-License-Identifier: MIT
// The mini collector's arenas past the first, of a port whose `more` gives only so much at once: asked for
// twice the room and refusing, it is asked for less, down to what the allocation needs, before the
// allocation fails (mini.cpp, grow). Built and run by tests/gc_mini_test.py (a 64 KiB first arena).
// gc_mini_test: grows

#include <snakehead/gc/gc.hpp>
#include <snakehead/gc/mini.hpp>

#include <cstdio>
#include <cstdlib>
#include <new>

namespace gc = snakehead::gc;

namespace {

constexpr std::size_t most = 24 << 10;   // (of the first arena's size and up it has nothing)
alignas(16) unsigned char given[4 * most];
std::size_t used = 0;
int refused = 0;
void *more(std::size_t at_least, bool, std::size_t *got) noexcept
{
    if (at_least > most || used + at_least > sizeof given) {
        refused += 1;
        return nullptr;
    }
    void *const m = given + used;
    used += (at_least + 15) & ~std::size_t{15};
    *got = at_least;
    return m;
}

struct Node : gc::Object {
    Node *next = nullptr;
    std::uint64_t pad[4];
};
void trace_node(gc::Object *o, gc::Tracer &t) noexcept { t.edge(static_cast<Node *>(o)->next); }
const gc::Type node_type{sizeof(Node), trace_node};

struct Chain : gc::Root {
    Node *first = nullptr;
};
Chain root;
void trace_root(const gc::Root *r, gc::Tracer &t) noexcept { t.edge(static_cast<const Chain *>(r)->first); }

bool add()
{
    void *cell = nullptr;
    if (gc::allocate(sizeof(Node), &cell) != gc::Status::ok)
        return false;
    gc::set_constructing(&node_type);
    Node *const n = new (cell) Node();
    gc::set_constructing(nullptr);
    if (gc::adopt(cell, n) != gc::Status::ok)
        std::abort();
    n->next = root.first;
    root.first = n;
    return true;
}

}  // namespace

int main()
{
    gc::mini::Port port;
    port.more = more;
    gc::mini::set_port(port);
    root.trace_root = trace_root;
    if (gc::link_root(&root) != gc::Status::ok)
        return 1;
    int made = 0;
    while (made < 100000 && add())
        made += 1;
    int held = 0;
    for (const Node *n = root.first; n != nullptr; n = n->next)
        held += 1;
    const gc::mini::Figures f = gc::mini::figures();
    std::printf("%d objects, %d held, %lu arenas, %d refusals\n", made, held, static_cast<unsigned long>(f.arenas), refused);
    // the first arena alone, and then the port's memory, nearly all of it
    const bool ok = held == made && f.arenas > 2 && f.arena_bytes > (64u << 10) + 3 * most / 2 && refused > 0 && made < 100000;
    std::printf(ok ? "gc_mini more refuses: ok\n" : "gc_mini more refuses: FAILED\n");
    return ok ? 0 : 1;
}
