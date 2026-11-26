/*
 * The collector's out-of-line part (gc.hpp): the heap's records, the slow path
 * of allocation, marking, finalizers and the lazy sweep.
 *
 * The records use the standard containers: without exceptions, running out of
 * memory for them stops the program, as the engine core's own containers do.
 * Running out of memory for the heap itself is a Status.
 */
#include "gc.hpp"

#include <algorithm>
#include <bit>
#include <cstdlib>
#include <map>
#include <unordered_set>
#include <utility>
#include <vector>

namespace snakehead::gc {

namespace detail {
constinit State state;
}  // namespace detail

using detail::PageHeader;
using detail::page_header;

const char *status_text(Status s) noexcept
{
    switch (s) {
    case Status::ok:
        return "ok";
    case Status::out_of_memory:
        return "out of memory";
    case Status::in_finalizer:
        return "not allowed in a finalizer";
    case Status::not_idle:
        return "not at an idle point";
    case Status::bad_layout:
        return "an object's header is not where the collector expects it";
    case Status::mark_missed:
        return "the incremental mark missed an object a stop-the-world mark reaches";
    }
    return "unknown status";
}

namespace {

/* A large object: its size, and where its header is. */
struct Large {
    std::size_t size;
    std::size_t offset;
    bool mark;
};

/* The heap's records. Function-local statics: a root tracer may be added from
 * a static initializer of another translation unit. */
std::vector<PageHeader *> &pages() noexcept
{
    static std::vector<PageHeader *> all;
    return all;
}
std::unordered_set<std::uintptr_t> &page_set() noexcept
{
    static std::unordered_set<std::uintptr_t> all;
    return all;
}
std::map<std::uintptr_t, Large> &larges() noexcept
{
    static std::map<std::uintptr_t, Large> all;
    return all;
}
std::vector<Object *> &grey() noexcept
{
    static std::vector<Object *> stack;
    return stack;
}
std::vector<Object *> &rescans() noexcept
{
    static std::vector<Object *> all;
    return all;
}
std::vector<Object *> &finalizables() noexcept
{
    static std::vector<Object *> all;
    return all;
}
Root &root_list() noexcept
{
    static Root head{&head, &head, nullptr};
    return head;
}
std::vector<std::pair<RootTracerFn, void *>> &root_tracers() noexcept
{
    static std::vector<std::pair<RootTracerFn, void *>> all;
    return all;
}

Stats totals;
bool test_mode = false;
std::uint64_t allocated_at_cycle = 0;  /* allocated_bytes when the last mark ended */
std::uint64_t allocated_at_step = 0;
/* The lazy sweep: its number (a page it passed records it), and the pages still to sweep. */
std::uint64_t sweep_number = 0;
std::size_t sweep_next = 0;
std::size_t sweep_end = 0;
std::uint64_t sweep_objects = 0;
std::uint64_t sweep_bytes = 0;

void *aligned_page() noexcept
{
#if defined(_WIN32)
    return _aligned_malloc(page_size, page_size);
#else
    return std::aligned_alloc(page_size, page_size);
#endif
}

}  // namespace

namespace detail {

Status allocate_slow(std::size_t bytes, void **out) noexcept
{
    if (bytes > small_max) {
        void *p = std::calloc(1, bytes);  /* zeroed, as every cell */
        if (p == nullptr)
            return Status::out_of_memory;
        larges()[reinterpret_cast<std::uintptr_t>(p)] = Large{bytes, 0, false};
        state.allocated_bytes += bytes;
        *out = p;
        return Status::ok;
    }
    /* The class's page is full and nothing is free: a new page. */
    const std::size_t k = (bytes - 1) / alignment;
    const std::size_t cell = (k + 1) * alignment;
    auto *pg = static_cast<PageHeader *>(aligned_page());
    if (pg == nullptr)
        return Status::out_of_memory;
    std::memset(static_cast<void *>(pg), 0, page_header);
    pg->cell = static_cast<std::uint32_t>(cell);
    pg->cells = static_cast<std::uint32_t>((page_size - page_header) / cell);
    pg->swept = sweep_number;  /* made after the mark: nothing in it to sweep */
    pages().push_back(pg);
    page_set().insert(reinterpret_cast<std::uintptr_t>(pg));
    SizeClass &h = state.classes[k];
    char *p = reinterpret_cast<char *>(pg) + page_header;
    h.cursor = p + cell;
    h.limit = p + pg->cells * cell;
    pg->alloc[0] |= 1;  /* the first cell, taken now */
    std::memset(p, 0, bytes);
    state.allocated_bytes += bytes;
    *out = p;
    return Status::ok;
}

void taken_while_sweeping(PageHeader *page, std::size_t cell) noexcept
{
    if (page->swept != sweep_number)
        page->mark[cell >> 6] |= std::uint64_t{1} << (cell & 63);
}

Status note_shifted(void *cell, std::size_t offset) noexcept
{
    if (offset != sizeof(void *))
        return Status::bad_layout;
    const auto a = reinterpret_cast<std::uintptr_t>(cell);
    auto large = larges().find(a);
    if (large != larges().end()) {
        large->second.offset = offset;
        return Status::ok;
    }
    PageHeader *pg = page_of(cell);
    const std::size_t i = (a - reinterpret_cast<std::uintptr_t>(pg) - page_header) / pg->cell;
    pg->shifted[i >> 6] |= std::uint64_t{1} << (i & 63);
    return Status::ok;
}

Status note_rescan(Object *o) noexcept
{
    rescans().push_back(o);
    return Status::ok;
}

Status note_finalizable(Object *o) noexcept
{
    finalizables().push_back(o);
    return Status::ok;
}

}  // namespace detail

void Tracer::mark(const Object *o) noexcept
{
    if (o == nullptr)
        return;
    const auto a = reinterpret_cast<std::uintptr_t>(o);
    const std::uintptr_t base = a & ~(page_size - 1);
    if (page_set().count(base) != 0) {
        auto *pg = reinterpret_cast<PageHeader *>(base);
        if (a < base + page_header)
            return;
        const std::size_t i = (a - base - page_header) / pg->cell;
        const std::uint64_t bit = std::uint64_t{1} << (i & 63);
        if (i >= pg->cells || (pg->alloc[i >> 6] & bit) == 0 || (pg->mark[i >> 6] & bit) != 0)
            return;
        pg->mark[i >> 6] |= bit;
        grey().push_back(const_cast<Object *>(o));
        return;
    }
    auto &all = larges();
    auto it = all.upper_bound(a);
    if (it == all.begin())
        return;  /* not on the heap */
    --it;
    if (a >= it->first + it->second.size || it->second.mark)
        return;
    it->second.mark = true;
    grey().push_back(const_cast<Object *>(o));
}

namespace {

/* One page: its unreached cells into its class's free list, its marks cleared. */
void sweep_page(PageHeader *pg) noexcept
{
    char *cells = reinterpret_cast<char *>(pg) + page_header;
    detail::SizeClass &h = detail::state.classes[pg->cell / alignment - 1];
    for (std::size_t w = 0; w < bitmap_words; w++) {
        std::uint64_t dead = pg->alloc[w] & ~pg->mark[w];
        while (dead != 0) {
            const int b = std::countr_zero(dead);
            const std::uint64_t bit = std::uint64_t{1} << b;
            dead &= ~bit;
            char *cell = cells + (w * 64 + static_cast<std::size_t>(b)) * pg->cell;
            pg->alloc[w] &= ~bit;
            pg->shifted[w] &= ~bit;
            *reinterpret_cast<void **>(cell) = h.free;
            h.free = cell;
        }
        pg->mark[w] = 0;
        const auto live = static_cast<std::uint64_t>(std::popcount(pg->alloc[w]));
        sweep_objects += live;
        sweep_bytes += live * pg->cell;
    }
    pg->swept = sweep_number;
}

/* After a mark: the large objects now, the pages over the next steps. */
void start_sweep() noexcept
{
    sweep_number += 1;
    sweep_next = 0;
    sweep_end = pages().size();
    sweep_objects = 0;
    sweep_bytes = 0;
    auto &all = larges();
    for (auto it = all.begin(); it != all.end();) {
        if (it->second.mark) {
            it->second.mark = false;
            sweep_objects += 1;
            sweep_bytes += it->second.size;
            ++it;
            continue;
        }
        std::free(reinterpret_cast<void *>(it->first));
        it = all.erase(it);
    }
    detail::state.sweeping = sweep_end > 0;
    if (sweep_end == 0) {
        totals.live_objects = sweep_objects;
        totals.live_bytes = sweep_bytes;
    }
}

/* Up to `budget` pages (-1: all that are left). */
void sweep_some(std::int64_t budget) noexcept
{
    while (sweep_next < sweep_end && budget != 0) {
        sweep_page(pages()[sweep_next++]);
        if (budget > 0)
            budget -= 1;
    }
    if (sweep_next == sweep_end && detail::state.sweeping) {
        detail::state.sweeping = false;
        totals.live_objects = sweep_objects;
        totals.live_bytes = sweep_bytes;
        totals.pages = pages().size();
    }
}

void mark_roots(Tracer &t) noexcept
{
    for (Root *n = root_list().next; n != &root_list(); n = n->next)
        n->trace_root(n, t);
    for (auto &[fn, data] : root_tracers())
        fn(t, data);
}

/* Trace grey objects: at most `budget` of them (-1: all). */
void drain(Tracer &t, std::int64_t budget) noexcept
{
    while (!grey().empty() && budget != 0) {
        Object *o = grey().back();
        grey().pop_back();
        if (o->type != nullptr && o->type->trace != nullptr)
            o->type->trace(o, t);
        if (budget > 0)
            budget -= 1;
    }
}

bool is_marked(const Object *o) noexcept
{
    const auto a = reinterpret_cast<std::uintptr_t>(o);
    const std::uintptr_t base = a & ~(page_size - 1);
    if (page_set().count(base) != 0) {
        auto *pg = reinterpret_cast<PageHeader *>(base);
        const std::size_t i = (a - base - page_header) / pg->cell;
        return (pg->mark[i >> 6] & (std::uint64_t{1} << (i & 63))) != 0;
    }
    auto &all = larges();
    auto it = all.upper_bound(a);
    if (it == all.begin())
        return true;  /* not on the heap */
    --it;
    return it->second.mark;
}

void start_mark() noexcept
{
    grey().clear();
    detail::state.marking = true;
    Tracer t;
    mark_roots(t);
}

/* Test mode: every object a stop-the-world mark reaches must be marked already.
 * False when one is not. */
bool verify_mark() noexcept
{
    std::vector<std::uint64_t> saved;
    for (PageHeader *pg : pages())
        saved.insert(saved.end(), pg->mark, pg->mark + bitmap_words);
    std::vector<bool> saved_large;
    for (auto &[a, l] : larges())
        saved_large.push_back(l.mark);
    for (PageHeader *pg : pages())
        std::memset(pg->mark, 0, sizeof pg->mark);
    for (auto &[a, l] : larges())
        l.mark = false;
    Tracer t;
    mark_roots(t);  /* from the roots only: what the incremental mark kept beyond is floating garbage */
    drain(t, -1);
    std::size_t k = 0;
    bool missed = false;
    for (PageHeader *pg : pages())
        for (std::size_t w = 0; w < bitmap_words; w++, k++) {
            if ((pg->mark[w] & ~saved[k]) != 0)
                missed = true;
            pg->mark[w] |= saved[k];
        }
    std::size_t j = 0;
    for (auto &[a, l] : larges()) {
        if (l.mark && !saved_large[j])
            missed = true;
        l.mark = l.mark || saved_large[j];
        j++;
    }
    return !missed;
}

Status finish_mark() noexcept
{
    detail::State &s = detail::state;
    Tracer t;
    drain(t, -1);
    /* What changed without a barrier: the roots, and the objects rescanned. */
    mark_roots(t);
    for (Object *o : rescans())
        if (is_marked(o) && o->type != nullptr && o->type->trace != nullptr)
            o->type->trace(o, t);
    drain(t, -1);
    const bool verified = !test_mode || verify_mark();
    auto &rs = rescans();
    rs.erase(std::remove_if(rs.begin(), rs.end(), [](Object *o) { return !is_marked(o); }), rs.end());
    s.marking = false;
    /* Finalizers, once, at the idle point, before the sweep frees the memory:
     * only the registry is scanned, so the sweep never reads a dead object's type. */
    auto &fs = finalizables();
    const std::size_t before = fs.size();
    std::size_t kept = 0;
    s.in_finalizer = true;
    for (std::size_t i = 0; i < before; ++i) {
        Object *o = fs[i];
        if (is_marked(o))
            fs[kept++] = o;
        else
            o->type->finalize(o);
    }
    s.in_finalizer = false;
    /* (a finalizer that allocated anyway, unchecked: its objects stay recorded) */
    for (std::size_t i = before; i < fs.size(); ++i)
        fs[kept++] = fs[i];
    fs.resize(kept);
    start_sweep();
    totals.collections += 1;
    allocated_at_cycle = s.allocated_bytes;
    return verified ? Status::ok : Status::mark_missed;
}

}  // namespace

Status link_root(Root *r) noexcept
{
    if (detail::state.in_finalizer)
        return Status::in_finalizer;
    Root &head = root_list();
    r->next = head.next;
    r->prev = &head;
    head.next->prev = r;
    head.next = r;
    return Status::ok;
}

void unlink_root(Root *r) noexcept
{
    r->prev->next = r->next;
    r->next->prev = r->prev;
    r->prev = r->next = nullptr;
}

Status add_root_tracer(RootTracerFn fn, void *data) noexcept
{
    root_tracers().push_back({fn, data});
    return Status::ok;
}

void remove_root_tracer(RootTracerFn fn, void *data) noexcept
{
    auto &all = root_tracers();
    for (auto it = all.begin(); it != all.end(); ++it)
        if (it->first == fn && it->second == data) {
            all.erase(it);
            return;
        }
}

Status collect_step() noexcept
{
    detail::State &s = detail::state;
    if (s.unrooted_frames != 0)
        return Status::not_idle;
    const std::uint64_t since_step = s.allocated_bytes - allocated_at_step;
    allocated_at_step = s.allocated_bytes;
    if (s.sweeping) {
        /* A few pages: about one per 4 KiB allocated since the last step, at least 16. */
        sweep_some(test_mode ? 1 : static_cast<std::int64_t>(since_step / 4096 > 16 ? since_step / 4096 : 16));
        return Status::ok;
    }
    if (!s.marking) {
        /* A mark once as much was allocated as is live (at least 1 MiB). */
        const std::uint64_t threshold = totals.live_bytes > (1u << 20) ? totals.live_bytes : (1u << 20);
        if (!test_mode && s.allocated_bytes - allocated_at_cycle < threshold)
            return Status::ok;
        start_mark();
    }
    Tracer t;
    /* Paced by allocation: about one object traced per 16 bytes allocated, at least 256. */
    const std::int64_t budget = test_mode ? 1 : static_cast<std::int64_t>(since_step / 16 > 256 ? since_step / 16 : 256);
    drain(t, budget);
    if (grey().empty())
        return finish_mark();
    return Status::ok;
}

Status collect() noexcept
{
    detail::State &s = detail::state;
    if (s.unrooted_frames != 0)
        return Status::not_idle;
    sweep_some(-1);  /* a sweep under way first */
    if (!s.marking)
        start_mark();
    const Status st = finish_mark();
    sweep_some(-1);
    return st;
}

void set_test_mode(bool on) noexcept
{
    test_mode = on;
}

Stats stats() noexcept
{
    return totals;
}

}  // namespace snakehead::gc
