// SPDX-License-Identifier: MIT
/*
 * Fragmentation: what a heap that never moves an object holds beside what lives in it, for programs that run long.
 * The collector's source is included, to look at its pages. Built with the collector alone, from snakehead/runtime:
 *
 *     clang++ -std=c++20 -O2 -fno-exceptions -fno-rtti -Iinclude bench/gc/gc_fragment.cpp -o gc_fragment
 */
#include "../../src/gc/gc.cpp"

#include <chrono>
#include <random>

namespace {
using namespace snakehead::gc;

struct Thing : Object {};
template <std::size_t N> const Type of_size{N, nullptr, nullptr, false, 1};

std::vector<Object *> table;   /* the roots: what lives */
void trace_table(Tracer &t, void *) noexcept { for (Object *o : table) t.mark(o); }

Object *make(std::size_t bytes) noexcept
{
    void *p = nullptr;
    if (allocate(current_heap(), bytes, &p) != Status::ok) std::abort();
    auto *o = static_cast<Thing *>(p);
    o->type = &of_size<16>;
    (void)adopt(current_heap(), p, o);
    if (step_wanted()) (void)collect_paced(100000);
    return o;
}
struct Seen { double live, held; std::size_t pages, empty, sparse; double run; };
Seen look() noexcept
{
    (void)collect();
    Records &r = *current_heap().records;
    Seen s{};
    std::size_t runs = 0, cells = 0;
    for (PageHeader *pg : r.pages) {
        std::size_t n = 0;
        for (std::uint64_t w : pg->alloc) n += static_cast<std::size_t>(std::popcount(w));
        s.live += double(n) * pg->cell;
        s.empty += n == 0;
        s.sparse += n != 0 && n * 4 < pg->cells;
        for (std::size_t i = 0; i < pg->cells;) {
            const std::size_t from = find_cell(pg->alloc, i, pg->cells, false), to = find_cell(pg->alloc, from, pg->cells, true);
            if (n != 0 && to > from) { runs += 1; cells += to - from; }
            i = to;
        }
    }
    s.pages = r.pages.size();
    s.held = double(s.pages) * page_size;
    s.run = runs ? double(cells) / double(runs) : 0;
    return s;
}
std::size_t rss_kb() noexcept
{
    std::FILE *f = std::fopen("/proc/self/statm", "r"); long a = 0, b = 0;
    if (f) { if (std::fscanf(f, "%ld %ld", &a, &b) != 2) b = 0; std::fclose(f); }
    return std::size_t(b) * 4;
}
void say(const char *what, double ns) noexcept
{
    const Seen s = look();
    std::printf("%-46s live %6.1f MB, pages %6.1f MB (%.2f times), of them %4.1f%% empty and %4.1f%% under a quarter full; a free run in the rest %6.1f cells; process %4zu MB; %.1f ns an object\n", what, s.live / 1e6, s.held / 1e6,
                s.held / s.live, 100.0 * double(s.empty) / double(s.pages), 100.0 * double(s.sparse) / double(s.pages), s.run, rss_kb() / 1024, ns);
}
template <class F> double timed(std::size_t n, F f)
{
    const auto t = std::chrono::steady_clock::now();
    f();
    return std::chrono::duration<double, std::nano>(std::chrono::steady_clock::now() - t).count() / double(n);
}
}

int main()
{
    (void)add_root_tracer(trace_table, nullptr);
    std::mt19937_64 rng(1);
    /* 1. one in ten survives, here and there; then the program goes on with as much live */
    table.assign(200000, nullptr);
    double ns = timed(2000000, [&] { for (std::size_t i = 0; i < 2000000; ++i) { Object *o = make(32); if (i % 10 == 0) table[i / 10] = o; } });
    say("one in ten of 2 million kept", ns);
    ns = timed(20000000, [&] { for (std::size_t i = 0; i < 20000000; ++i) { Object *o = make(32); if (i % 10 == 0) table[rng() % table.size()] = o; } });
    say("... and 20 million more, one in ten replacing", ns);
    /* 2. sizes in turn: each phase leaves one in twenty behind for good */
    table.clear();
    (void)collect(); (void)collect();
    const std::size_t sizes[] = {32, 48, 64, 96, 128, 40, 80, 112, 160, 24};
    std::size_t made = 0;
    ns = timed(10000000, [&] { for (const std::size_t size : sizes) for (std::size_t i = 0; i < 1000000; ++i, ++made) { Object *o = make(size); if (made % 20 == 0) table.push_back(o); } });
    say("ten sizes in turn, one in twenty kept", ns);
    /* 3. sizes mixed, lives of all lengths: a slot is taken again after about as long as it has been held */
    table.assign(400000, nullptr);
    ns = timed(20000000, [&] { for (std::size_t i = 0; i < 20000000; ++i) { Object *o = make(16 + rng() % 16 * 16); const std::size_t r = rng(); if (r % 4 == 0) table[(r >> 8) % (std::size_t{400000} >> (r >> 2) % 12)] = o; } });
    say("sixteen sizes mixed, lives of all lengths", ns);
    /* 4. much lived once: what goes back */
    table.assign(3000000, nullptr);
    ns = timed(3000000, [&] { for (Object *&o : table) o = make(64); });
    say("3 million live", ns);
    for (std::size_t i = 0; i < table.size(); ++i) if (i % 100 != 0) table[i] = nullptr;
    (void)collect(); (void)collect();
    say("... all but one in a hundred dropped", 0);
    ns = timed(20000000, [&] { for (std::size_t i = 0; i < 20000000; ++i) (void)make(16 + i % 8 * 16); });
    say("... and 20 million short-lived ones of eight sizes", ns);
}
