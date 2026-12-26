// SPDX-License-Identifier: MIT
/*
 * The marking against a plain walk of a model of the heap: random objects of sizes around every class's border,
 * stores, roots let go, release(), steps and whole collections; after each of these every object the walk
 * reaches must have its contents, and after two whole collections the heap must hold as many as the walk finds.
 *
 * The seeds are fixed, a few seconds of them. More: build.py --seeds N [--steps N] [--first N] (the walk runs
 * at every step, so a seed takes the square of its steps). Not covered: threads and promotion, a second heap, objects
 * with a vtable, finalizers, time boxes, conservative roots.
 */
#include "check.hpp"

#include "snakehead/gc/gc.hpp"
#include "snakehead/gc/ref.hpp"

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <new>
#include <vector>

using snakehead::gc::Object;
using snakehead::gc::Ref;
using snakehead::gc::Root;
using snakehead::gc::Status;
using snakehead::gc::Tracer;
using snakehead::gc::Type;

namespace {

constexpr std::uint64_t MAGIC = 0x5ca1ab1e5eedULL;

struct Rnd : Object {
    Ref<Rnd> kids[3];
    std::uint64_t magic = MAGIC;
    std::uint64_t number = 0;
};

void trace_rnd(Object *o, Tracer &t) noexcept
{
    auto *n = static_cast<Rnd *>(o);
    for (auto &k : n->kids)
        k.trace(t);
}

// sizes around every class border and every count of cells in a page's last bitmap word
constexpr std::size_t sizes[] = {48, 56, 64, 80, 96, 112, 128, 144, 208, 256, 272, 400, 512, 528, 768, 1024, 1040, 1500, 3000, 5000, 70000};
constexpr std::size_t kinds = sizeof sizes / sizeof sizes[0];
Type types[kinds];

struct Model {
    Rnd *at = nullptr;
    int kids[3] = {-1, -1, -1};
    bool root = false;
    bool gone = false;      // released or collected
};

struct Roots : Root {
    std::vector<Model> *all = nullptr;
};

std::uint64_t state = 1;
std::uint64_t rnd() noexcept
{
    state ^= state << 13;
    state ^= state >> 7;
    state ^= state << 17;
    return state;
}

std::vector<char> reach(const std::vector<Model> &m)
{
    std::vector<char> seen(m.size(), 0);
    std::vector<int> todo;
    for (std::size_t i = 0; i < m.size(); ++i)
        if (m[i].root && !m[i].gone) {
            seen[i] = 1;
            todo.push_back(static_cast<int>(i));
        }
    while (!todo.empty()) {
        const int i = todo.back();
        todo.pop_back();
        for (int k : m[static_cast<std::size_t>(i)].kids)
            if (k >= 0 && !seen[static_cast<std::size_t>(k)]) {
                seen[static_cast<std::size_t>(k)] = 1;
                todo.push_back(k);
            }
    }
    return seen;
}

void run(std::uint64_t seed, int steps, bool test_mode, bool releases) noexcept
{
    state = seed * 2654435761u + 1;
    snakehead::gc::Heap heap;
    snakehead::gc::Heap::Scope here(heap);
    snakehead::gc::set_test_mode(test_mode);
    for (std::size_t k = 0; k < kinds; ++k)
        types[k] = Type{sizes[k], &trace_rnd, nullptr, false, static_cast<std::uint32_t>(100 + k)};
    std::vector<Model> m;
    Roots roots;
    roots.all = &m;
    roots.trace_root = [](const Root *r, Tracer &t) noexcept {
        for (const Model &x : *static_cast<const Roots *>(r)->all)
            if (x.root && !x.gone)
                t.mark(x.at);
    };
    CHECK(snakehead::gc::link_root(&roots) == Status::ok);
    const std::size_t bias = rnd() % kinds;   // most objects of one size: pages of a class side by side
    auto verify = [&](bool exact) noexcept {
        const std::vector<char> seen = reach(m);
        std::size_t live = 0;
        for (std::size_t i = 0; i < m.size(); ++i) {
            if (!seen[i]) {
                m[i].gone = true;   // (never read again)
                for (int &k : m[i].kids)
                    k = -1;
                continue;
            }
            ++live;
            const Rnd *o = m[i].at;
            if (o->magic != MAGIC || o->number != i + 1) {
                std::printf("  seed %llu: object %zu (%zu bytes) at %p lost its contents\n", static_cast<unsigned long long>(seed), i,
                            o->type == nullptr ? std::size_t{0} : std::size_t{o->type->size}, static_cast<const void *>(o));
                CHECK(false);
                return false;
            }
            for (int k = 0; k < 3; ++k) {
                const Rnd *kid = o->kids[k].get();
                const int want = m[i].kids[k];
                if (kid != (want < 0 ? nullptr : m[static_cast<std::size_t>(want)].at)) {
                    CHECK(false);
                    return false;
                }
            }
        }
        if (exact && snakehead::gc::stats().live_objects != live) {
            std::printf("  seed %llu: %llu live objects, the walk finds %zu\n", static_cast<unsigned long long>(seed),
                        static_cast<unsigned long long>(snakehead::gc::stats().live_objects), live);
            CHECK(false);
            return false;
        }
        return true;
    };
    for (int step = 0; step < steps; ++step) {
        const std::uint64_t r = rnd();
        const unsigned op = static_cast<unsigned>(r % 100);
        if (op < 55 || m.empty()) {
            // a new object, held by a root or by a reachable object
            const std::size_t k = rnd() % 4 != 0 ? bias : rnd() % kinds;
            void *p = nullptr;
            if (snakehead::gc::allocate(sizes[k], &p) != Status::ok) {
                CHECK(false);
                return;
            }
            const Type *type = &types[k];
            std::memcpy(p, &type, sizeof type);
            CHECK(snakehead::gc::adopt(p, static_cast<Object *>(p)) == Status::ok);
            const Type *outer = snakehead::gc::constructing();
            snakehead::gc::set_constructing(type);
            Rnd *o = ::new (p) Rnd();
            snakehead::gc::set_constructing(outer);
            o->number = m.size() + 1;
            Model x;
            x.at = o;
            const std::vector<char> seen = reach(m);
            int holder = -1;
            for (int tries = 0; tries < 4 && holder < 0 && !m.empty(); ++tries) {
                const std::size_t c = rnd() % m.size();
                if (seen[c])
                    holder = static_cast<int>(c);
            }
            if (holder < 0 || rnd() % 5 == 0) {
                x.root = true;
                m.push_back(x);
            } else {
                m.push_back(x);
                const int slot = static_cast<int>(rnd() % 3);
                m[static_cast<std::size_t>(holder)].at->kids[slot] = o;
                m[static_cast<std::size_t>(holder)].kids[slot] = static_cast<int>(m.size() - 1);
            }
        } else if (op < 75) {
            // a reference dropped or pointed elsewhere
            const std::vector<char> seen = reach(m);
            const std::size_t a = rnd() % m.size(), b = rnd() % m.size();
            if (seen[a]) {
                const int slot = static_cast<int>(rnd() % 3);
                if (seen[b] && rnd() % 2 == 0) {
                    m[a].at->kids[slot] = m[b].at;
                    m[a].kids[slot] = static_cast<int>(b);
                } else {
                    m[a].at->kids[slot] = nullptr;
                    m[a].kids[slot] = -1;
                }
            }
        } else if (op < 83) {
            const std::size_t a = rnd() % m.size();
            m[a].root = false;
        } else if (op < 90) {
            if (releases && !snakehead::gc::marking() && !snakehead::gc::sweeping()) {
                // eager freeing of what the walk does not reach
                const std::vector<char> seen = reach(m);
                for (int n = 0; n < 8; ++n) {
                    const std::size_t a = rnd() % m.size();
                    if (!seen[a] && !m[a].gone) {
                        // nothing reachable refers to it; unreachable ones that do are never read
                        snakehead::gc::release(m[a].at);
                        m[a].gone = true;
                        for (std::size_t i = 0; i < m.size(); ++i)
                            for (int &k : m[i].kids)
                                if (k == static_cast<int>(a))
                                    k = -1, CHECK(!seen[i]);
                    }
                }
            }
        } else if (op < 97) {
            CHECK(snakehead::gc::collect_step() == Status::ok);
            if (!verify(false))
                return;
        } else {
            CHECK(snakehead::gc::collect() == Status::ok);
            if (!verify(false))
                return;
            CHECK(snakehead::gc::collect() == Status::ok);   // (what died during a mark under way goes at the next)
            if (!verify(true))
                return;
        }
    }
    CHECK(snakehead::gc::collect() == Status::ok);
    CHECK(snakehead::gc::collect() == Status::ok);
    verify(true);
    m.clear();
    snakehead::gc::unlink_root(&roots);
    snakehead::gc::set_test_mode(false);
}

int asked(const char *name, int otherwise) noexcept
{
    const char *text = std::getenv(name);
    return text != nullptr ? std::atoi(text) : otherwise;
}

void run_seeds(int first, int seeds, int steps) noexcept
{
    for (int seed = first; seed < first + seeds; ++seed)
        run(static_cast<std::uint64_t>(seed), steps, seed % 4 == 0, seed % 2 == 0);
}

}  // namespace

TEST(gc_random_marking_against_a_walk)
{
    const int seeds = asked("SNAKEHEAD_GC_SEEDS", 0);
    if (seeds > 0) {
        run_seeds(asked("SNAKEHEAD_GC_FIRST", 1), seeds, asked("SNAKEHEAD_GC_STEPS", 6000));
        return;
    }
    run_seeds(1, 20, 6000);
    /* (long enough for a class to fill pages that lie side by side) */
    run_seeds(5, 3, 20000);
}
