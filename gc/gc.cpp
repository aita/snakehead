/*
 * The collector's out-of-line part (gc.hpp): a heap's records, the slow path
 * of allocation, marking, finalizers and the lazy sweep.
 *
 * The records use the standard containers: without exceptions, running out of
 * memory for them stops the program, as the engine core's own containers do.
 * Running out of memory for the heap itself is a Status.
 */
#include "gc.hpp"

#include <algorithm>
#include <bit>
#include <chrono>
#include <cstdlib>
#include <map>
#include <mutex>
#include <unordered_set>
#include <utility>
#include <vector>

namespace snakehead::gc {

namespace detail {

constinit DefaultHeap the_default_heap;

/* A large object: its size, and where its header is. */
struct Large {
    std::size_t size;
    std::size_t offset;
    bool mark;
};

/* A heap's records: made at its first use (the default heap's may be first used
 * by a static initializer of another translation unit, adding a root tracer). */
struct Records {
    std::vector<PageHeader *> pages;
    std::unordered_set<std::uintptr_t> page_set;
    std::map<std::uintptr_t, Large> larges;
    std::vector<Object *> grey;
    std::vector<Object *> rescans;
    std::vector<Object *> finalizables;
    Root root_list{&root_list, &root_list, nullptr};
    std::vector<std::pair<RootTracerFn, void *>> root_tracers;

    Stats totals;
    Settings settings;
    ClockFn clock = nullptr;  /* null: the steady clock */
    void *clock_data = nullptr;
    PacerStats pacer;
    bool test_mode = false;
    bool cross_heap = false;  /* test mode: the mark under way reached another heap's object */
    std::uint64_t allocated_at_cycle = 0;  /* allocated_bytes when the last mark ended */
    std::uint64_t allocated_at_step = 0;
    /* The lazy sweep: its number (a page it passed records it), and the pages still to sweep. */
    std::uint64_t sweep_number = 0;
    std::size_t sweep_next = 0;
    std::size_t sweep_end = 0;
    std::uint64_t sweep_objects = 0;
    std::uint64_t sweep_bytes = 0;

    Records() noexcept = default;
    Records(const Records &) = delete;
    Records &operator=(const Records &) = delete;
};

}  // namespace detail

using detail::Large;
using detail::PageHeader;
using detail::Records;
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
    case Status::cross_heap:
        return "an object refers to an object of another heap";
    }
    return "unknown status";
}

namespace {

Records &records(Heap &h) noexcept
{
    if (h.records == nullptr) [[unlikely]]
        h.records = new Records;
    return *h.records;
}

void *aligned_page() noexcept
{
#if defined(_WIN32)
    return _aligned_malloc(page_size, page_size);
#else
    return std::aligned_alloc(page_size, page_size);
#endif
}

void free_page(PageHeader *pg) noexcept
{
#if defined(_WIN32)
    _aligned_free(pg);
#else
    std::free(pg);
#endif
}

/* -- the heaps in test mode: who owns which memory ------------------------------
 *
 * Test mode only: the pages and large objects of every heap in test mode, so a
 * mark that meets a pointer outside its own heap can tell whether it points into
 * another (a violation) or outside every heap (ignored, as always). Shared by the
 * heaps' threads, under a lock; a heap not in test mode never touches it. */

struct Owners {
    std::mutex lock;
    std::map<std::uintptr_t, std::pair<std::uintptr_t, const Heap *>> ranges;  /* start: (end, heap) */
};

Owners &owners() noexcept
{
    /* never destroyed: a heap of static storage in test mode may disown at exit, after it */
    static Owners &all = *new Owners;
    return all;
}

void own(const Heap &h, std::uintptr_t start, std::size_t size) noexcept
{
    Owners &o = owners();
    std::lock_guard<std::mutex> g(o.lock);
    o.ranges[start] = {start + size, &h};
}

void disown(std::uintptr_t start) noexcept
{
    Owners &o = owners();
    std::lock_guard<std::mutex> g(o.lock);
    o.ranges.erase(start);
}

/* All of a heap's memory into the table, or out of it. */
void own_all(const Heap &h, Records &r, bool on) noexcept
{
    for (PageHeader *pg : r.pages) {
        const auto a = reinterpret_cast<std::uintptr_t>(pg);
        if (on)
            own(h, a, page_size);
        else
            disown(a);
    }
    for (auto &[a, l] : r.larges) {
        if (on)
            own(h, a, l.size);
        else
            disown(a);
    }
}

/* The heap in test mode whose memory holds a (null: none). */
const Heap *owner_of(std::uintptr_t a) noexcept
{
    Owners &o = owners();
    std::lock_guard<std::mutex> g(o.lock);
    auto it = o.ranges.upper_bound(a);
    if (it == o.ranges.begin())
        return nullptr;
    --it;
    return a < it->second.first ? it->second.second : nullptr;
}

}  // namespace

namespace detail {

Status allocate_slow(Heap &h, std::size_t bytes, void **out) noexcept
{
    Records &r = records(h);
    if (bytes > small_max) {
        void *p = std::calloc(1, bytes);  /* zeroed, as every cell */
        if (p == nullptr)
            return Status::out_of_memory;
        r.larges[reinterpret_cast<std::uintptr_t>(p)] = Large{bytes, 0, false};
        if (r.test_mode) [[unlikely]]
            own(h, reinterpret_cast<std::uintptr_t>(p), bytes);
        h.state.allocated_bytes += bytes;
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
    pg->swept = r.sweep_number;  /* made after the mark: nothing in it to sweep */
    r.pages.push_back(pg);
    r.page_set.insert(reinterpret_cast<std::uintptr_t>(pg));
    if (r.test_mode) [[unlikely]]
        own(h, reinterpret_cast<std::uintptr_t>(pg), page_size);
    SizeClass &c = h.state.classes[k];
    char *p = reinterpret_cast<char *>(pg) + page_header;
    c.cursor = p + cell;
    c.limit = p + pg->cells * cell;
    pg->alloc[0] |= 1;  /* the first cell, taken now */
    std::memset(p, 0, bytes);
    h.state.allocated_bytes += bytes;
    *out = p;
    return Status::ok;
}

void taken_while_sweeping(Heap &h, PageHeader *page, std::size_t cell) noexcept
{
    if (page->swept != records(h).sweep_number)
        page->mark[cell >> 6] |= std::uint64_t{1} << (cell & 63);
}

Status note_shifted(Heap &h, void *cell, std::size_t offset) noexcept
{
    if (offset != sizeof(void *))
        return Status::bad_layout;
    const auto a = reinterpret_cast<std::uintptr_t>(cell);
    auto &larges = records(h).larges;
    auto large = larges.find(a);
    if (large != larges.end()) {
        large->second.offset = offset;
        return Status::ok;
    }
    PageHeader *pg = page_of(cell);
    const std::size_t i = (a - reinterpret_cast<std::uintptr_t>(pg) - page_header) / pg->cell;
    pg->shifted[i >> 6] |= std::uint64_t{1} << (i & 63);
    return Status::ok;
}

Status note_rescan(Heap &h, Object *o) noexcept
{
    records(h).rescans.push_back(o);
    return Status::ok;
}

Status note_finalizable(Heap &h, Object *o) noexcept
{
    records(h).finalizables.push_back(o);
    return Status::ok;
}

}  // namespace detail

void Tracer::mark(const Object *o) noexcept
{
    ++marks_;
    if (o == nullptr)
        return;
    Records &r = records(*heap_);
    const auto a = reinterpret_cast<std::uintptr_t>(o);
    const std::uintptr_t base = a & ~(page_size - 1);
    if (r.page_set.count(base) != 0) {
        auto *pg = reinterpret_cast<PageHeader *>(base);
        if (a < base + page_header)
            return;
        const std::size_t i = (a - base - page_header) / pg->cell;
        const std::uint64_t bit = std::uint64_t{1} << (i & 63);
        if (i >= pg->cells || (pg->alloc[i >> 6] & bit) == 0 || (pg->mark[i >> 6] & bit) != 0)
            return;
        pg->mark[i >> 6] |= bit;
        r.grey.push_back(const_cast<Object *>(o));
        return;
    }
    auto it = r.larges.upper_bound(a);
    if (it != r.larges.begin()) {
        --it;
        if (a < it->first + it->second.size) {
            if (!it->second.mark) {
                it->second.mark = true;
                r.grey.push_back(const_cast<Object *>(o));
            }
            return;
        }
    }
    /* not on this heap: on another one in test mode, a violation */
    if (r.test_mode) [[unlikely]] {
        const Heap *owner = owner_of(a);
        if (owner != nullptr && owner != heap_)
            r.cross_heap = true;
    }
}

namespace {

/* One page: its unreached cells into its class's free list, its marks cleared. */
void sweep_page(Heap &h, Records &r, PageHeader *pg) noexcept
{
    char *cells = reinterpret_cast<char *>(pg) + page_header;
    detail::SizeClass &c = h.state.classes[pg->cell / alignment - 1];
    for (std::size_t w = 0; w < bitmap_words; w++) {
        std::uint64_t dead = pg->alloc[w] & ~pg->mark[w];
        while (dead != 0) {
            const int b = std::countr_zero(dead);
            const std::uint64_t bit = std::uint64_t{1} << b;
            dead &= ~bit;
            char *cell = cells + (w * 64 + static_cast<std::size_t>(b)) * pg->cell;
            pg->alloc[w] &= ~bit;
            pg->shifted[w] &= ~bit;
            *reinterpret_cast<void **>(cell) = c.free;
            c.free = cell;
        }
        pg->mark[w] = 0;
        const auto live = static_cast<std::uint64_t>(std::popcount(pg->alloc[w]));
        r.sweep_objects += live;
        r.sweep_bytes += live * pg->cell;
    }
    pg->swept = r.sweep_number;
}

/* After a mark: the large objects now, the pages over the next steps. */
void start_sweep(Heap &h, Records &r) noexcept
{
    r.sweep_number += 1;
    r.sweep_next = 0;
    r.sweep_end = r.pages.size();
    r.sweep_objects = 0;
    r.sweep_bytes = 0;
    for (auto it = r.larges.begin(); it != r.larges.end();) {
        if (it->second.mark) {
            it->second.mark = false;
            r.sweep_objects += 1;
            r.sweep_bytes += it->second.size;
            ++it;
            continue;
        }
        if (r.test_mode)
            disown(it->first);
        std::free(reinterpret_cast<void *>(it->first));
        it = r.larges.erase(it);
    }
    h.state.sweeping = r.sweep_end > 0;
    if (r.sweep_end == 0) {
        r.totals.live_objects = r.sweep_objects;
        r.totals.live_bytes = r.sweep_bytes;
    }
}

/* Up to `budget` pages (-1: all that are left). */
void sweep_some(Heap &h, Records &r, std::int64_t budget) noexcept
{
    while (r.sweep_next < r.sweep_end && budget != 0) {
        sweep_page(h, r, r.pages[r.sweep_next++]);
        if (budget > 0)
            budget -= 1;
    }
    if (r.sweep_next == r.sweep_end && h.state.sweeping) {
        h.state.sweeping = false;
        r.totals.live_objects = r.sweep_objects;
        r.totals.live_bytes = r.sweep_bytes;
        r.totals.pages = r.pages.size();
    }
}

void mark_roots(Records &r, Tracer &t) noexcept
{
    for (Root *n = r.root_list.next; n != &r.root_list; n = n->next)
        n->trace_root(n, t);
    for (auto &[fn, data] : r.root_tracers)
        fn(t, data);
}

/* Trace grey objects: at most `budget` of them (-1: all). Returns how many. */
std::uint64_t drain(Records &r, Tracer &t, std::int64_t budget) noexcept
{
    std::uint64_t n = 0;
    while (!r.grey.empty() && budget != 0) {
        Object *o = r.grey.back();
        r.grey.pop_back();
        if (o->type != nullptr && o->type->trace != nullptr)
            o->type->trace(o, t);
        if (budget > 0)
            budget -= 1;
        n += 1;
    }
    return n;
}

bool is_marked(Records &r, const Object *o) noexcept
{
    const auto a = reinterpret_cast<std::uintptr_t>(o);
    const std::uintptr_t base = a & ~(page_size - 1);
    if (r.page_set.count(base) != 0) {
        auto *pg = reinterpret_cast<PageHeader *>(base);
        const std::size_t i = (a - base - page_header) / pg->cell;
        return (pg->mark[i >> 6] & (std::uint64_t{1} << (i & 63))) != 0;
    }
    auto it = r.larges.upper_bound(a);
    if (it == r.larges.begin())
        return true;  /* not on the heap */
    --it;
    return it->second.mark;
}

void start_mark(Heap &h, Records &r) noexcept
{
    r.grey.clear();
    r.cross_heap = false;
    h.state.marking = true;
    Tracer t(h);
    mark_roots(r, t);
}

/* Test mode: every object a stop-the-world mark reaches must be marked already.
 * False when one is not. */
bool verify_mark(Heap &h, Records &r) noexcept
{
    std::vector<std::uint64_t> saved;
    for (PageHeader *pg : r.pages)
        saved.insert(saved.end(), pg->mark, pg->mark + bitmap_words);
    std::vector<bool> saved_large;
    for (auto &[a, l] : r.larges)
        saved_large.push_back(l.mark);
    for (PageHeader *pg : r.pages)
        std::memset(pg->mark, 0, sizeof pg->mark);
    for (auto &[a, l] : r.larges)
        l.mark = false;
    Tracer t(h);
    mark_roots(r, t);  /* from the roots only: what the incremental mark kept beyond is floating garbage */
    drain(r, t, -1);
    std::size_t k = 0;
    bool missed = false;
    for (PageHeader *pg : r.pages)
        for (std::size_t w = 0; w < bitmap_words; w++, k++) {
            if ((pg->mark[w] & ~saved[k]) != 0)
                missed = true;
            pg->mark[w] |= saved[k];
        }
    std::size_t j = 0;
    for (auto &[a, l] : r.larges) {
        if (l.mark && !saved_large[j])
            missed = true;
        l.mark = l.mark || saved_large[j];
        j++;
    }
    return !missed;
}

/* A mark's uncut finish, short of the sweep's start: the grey drained, the roots
 * and the rescanned objects traced again, the finalizers of the unreached run. */
Status end_mark(Heap &h, Records &r) noexcept
{
    detail::State &s = h.state;
    Tracer t(h);
    drain(r, t, -1);
    /* What changed without a barrier: the roots, and the objects rescanned. */
    mark_roots(r, t);
    for (Object *o : r.rescans)
        if (is_marked(r, o) && o->type != nullptr && o->type->trace != nullptr)
            o->type->trace(o, t);
    drain(r, t, -1);
    const bool verified = !r.test_mode || verify_mark(h, r);
    const bool cross_heap = r.cross_heap;
    auto &rs = r.rescans;
    rs.erase(std::remove_if(rs.begin(), rs.end(), [&r](Object *o) { return !is_marked(r, o); }), rs.end());
    s.marking = false;
    /* Finalizers, once, at the idle point, before the sweep frees the memory:
     * only the registry is scanned, so the sweep never reads a dead object's type. */
    auto &fs = r.finalizables;
    const std::size_t before = fs.size();
    std::size_t kept = 0;
    s.in_finalizer = true;
    for (std::size_t i = 0; i < before; ++i) {
        Object *o = fs[i];
        if (is_marked(r, o))
            fs[kept++] = o;
        else
            o->type->finalize(o);
    }
    s.in_finalizer = false;
    /* (a finalizer that allocated anyway, unchecked: its objects stay recorded) */
    for (std::size_t i = before; i < fs.size(); ++i)
        fs[kept++] = fs[i];
    fs.resize(kept);
    r.totals.collections += 1;
    r.allocated_at_cycle = s.allocated_bytes;
    if (cross_heap)
        return Status::cross_heap;
    return verified ? Status::ok : Status::mark_missed;
}

Status finish_mark(Heap &h, Records &r) noexcept
{
    const Status st = end_mark(h, r);
    start_sweep(h, r);
    return st;
}

/* The least heap at which a mark starts, and against which the limit is set. */
constexpr std::uint64_t mark_floor = std::uint64_t{1} << 20;

std::uint64_t live_floor(const Records &r) noexcept
{
    return r.totals.live_bytes > mark_floor ? r.totals.live_bytes : mark_floor;
}

/* A mark is due once as much was allocated as is live (at least 1 MiB). */
bool mark_due(const Heap &h, const Records &r) noexcept
{
    return r.test_mode || h.state.allocated_bytes - r.allocated_at_cycle >= live_floor(r);
}

std::int64_t steady_now(void *) noexcept
{
    return std::chrono::duration_cast<std::chrono::nanoseconds>(
               std::chrono::steady_clock::now().time_since_epoch())
        .count();
}

std::int64_t read_clock(const Records &r) noexcept
{
    return r.clock != nullptr ? r.clock(r.clock_data) : steady_now(nullptr);
}

/* One slice of the mark: grey objects traced until max_objects were, or
 * max_marks references were marked (checked between objects). */
void drain_slice(Records &r, Tracer &t, std::uint64_t max_objects, std::uint64_t max_marks,
                 std::uint64_t *objects, std::uint64_t *marks) noexcept
{
    const std::uint64_t marks_before = t.marks();
    std::uint64_t n = 0;
    while (!r.grey.empty() && n < max_objects && t.marks() - marks_before < max_marks) {
        Object *o = r.grey.back();
        r.grey.pop_back();
        if (o->type != nullptr && o->type->trace != nullptr)
            o->type->trace(o, t);
        n += 1;
    }
    *objects = n;
    *marks = t.marks() - marks_before;
}

constexpr std::int64_t int64_max = 0x7fffffffffffffffLL;
constexpr std::int64_t int64_min = -int64_max - 1;

std::int64_t saturating_add(std::int64_t a, std::int64_t b) noexcept
{
    if (b > 0 && a > int64_max - b)
        return int64_max;
    if (b < 0 && a < int64_min - b)
        return int64_min;
    return a + b;
}

}  // namespace

Heap::~Heap() noexcept
{
    if (records == nullptr)
        return;
    Records &r = *records;
#if defined(SNAKEHEAD_GC_DEBUG)
    if (detail::current == this)  /* the thread would go on with a heap that is gone */
        std::abort();
#endif
    /* Roots still linked (there should be none) are linked to themselves, so that
     * unlinking one later writes only into the root, not into the freed list head. */
    for (Root *n = r.root_list.next; n != &r.root_list;) {
        Root *next = n->next;
        n->next = n->prev = n;
        n = next;
    }
    if (r.test_mode)
        own_all(*this, r, false);
    {
        /* the finalizers of what is left, as in a collection (on this heap) */
        Scope here(*this);
        state.in_finalizer = true;
        for (Object *o : r.finalizables)
            o->type->finalize(o);
        state.in_finalizer = false;
    }
    for (PageHeader *pg : r.pages)
        free_page(pg);
    for (auto &[a, l] : r.larges)
        std::free(reinterpret_cast<void *>(a));
    delete records;
    records = nullptr;
}

Status link_root(Root *r) noexcept
{
    Heap &h = *detail::current;
    if (h.state.in_finalizer)
        return Status::in_finalizer;
    Root &head = records(h).root_list;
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
    records(*detail::current).root_tracers.push_back({fn, data});
    return Status::ok;
}

void remove_root_tracer(RootTracerFn fn, void *data) noexcept
{
    auto &all = records(*detail::current).root_tracers;
    for (auto it = all.begin(); it != all.end(); ++it)
        if (it->first == fn && it->second == data) {
            all.erase(it);
            return;
        }
}

Status collect_step() noexcept
{
    Heap &h = *detail::current;
    detail::State &s = h.state;
    if (s.unrooted_frames != 0)
        return Status::not_idle;
    Records &r = records(h);
    const std::uint64_t since_step = s.allocated_bytes - r.allocated_at_step;
    r.allocated_at_step = s.allocated_bytes;
    if (s.sweeping) {
        /* A few pages: about one per 4 KiB allocated since the last step, at least 16. */
        sweep_some(h, r, r.test_mode ? 1 : static_cast<std::int64_t>(since_step / 4096 > 16 ? since_step / 4096 : 16));
        return Status::ok;
    }
    if (!s.marking) {
        if (!mark_due(h, r))
            return Status::ok;
        start_mark(h, r);
    }
    Tracer t(h);
    /* Paced by allocation: about one object traced per 16 bytes allocated, at least 256. */
    const std::int64_t budget = r.test_mode ? 1 : static_cast<std::int64_t>(since_step / 16 > 256 ? since_step / 16 : 256);
    drain(r, t, budget);
    if (r.grey.empty())
        return finish_mark(h, r);
    return Status::ok;
}

Status collect() noexcept
{
    Heap &h = *detail::current;
    if (h.state.unrooted_frames != 0)
        return Status::not_idle;
    Records &r = records(h);
    sweep_some(h, r, -1);  /* a sweep under way first */
    if (!h.state.marking)
        start_mark(h, r);
    const Status st = finish_mark(h, r);
    sweep_some(h, r, -1);
    return st;
}

void set_test_mode(bool on) noexcept
{
    Heap &h = *detail::current;
    Records &r = records(h);
    if (r.test_mode != on)
        own_all(h, r, on);
    r.test_mode = on;
}

Stats stats() noexcept
{
    return records(*detail::current).totals;
}

/* -- time-boxed collection and the pacer ----------------------------------------- */

Settings settings() noexcept
{
    return records(*detail::current).settings;
}

void set_settings(const Settings &s) noexcept
{
    Settings &mine = records(*detail::current).settings;
    mine = s;
    if (mine.slice_objects == 0)
        mine.slice_objects = 1;
    if (mine.slice_marks == 0)
        mine.slice_marks = 1;
    if (mine.slice_pages == 0)
        mine.slice_pages = 1;
    /* (written so that NaN fails each test and takes the safe end) */
    if (!(mine.frame_share >= 0.0))
        mine.frame_share = 0.0;
    if (!(mine.frame_share <= 1.0))
        mine.frame_share = 1.0;
    if (!(mine.heap_limit >= 1.0))
        mine.heap_limit = 1.0;
    if (mine.box_cap_ns < 0)
        mine.box_cap_ns = 0;
    if (mine.forced_minimum_ns < 0)
        mine.forced_minimum_ns = 0;
    if (mine.overrun_margin_ns < 0)
        mine.overrun_margin_ns = 0;
}

void set_clock(ClockFn clock, void *data) noexcept
{
    Records &r = records(*detail::current);
    r.clock = clock;
    r.clock_data = data;
}

std::int64_t now_ns() noexcept
{
    return read_clock(records(*detail::current));
}

Status collect_until(std::int64_t deadline_ns, BoxReport *report) noexcept
{
    Heap &h = *detail::current;
    detail::State &s = h.state;
    BoxReport rep;
    if (s.unrooted_frames != 0) {
        if (report != nullptr)
            *report = rep;
        return Status::not_idle;
    }
    Records &r = records(h);
    const std::int64_t start = read_clock(r);
    rep.box_ns = saturating_add(deadline_ns, start == int64_min ? int64_max : -start);
    /* what collect_step() paces by starts from here */
    r.allocated_at_step = s.allocated_bytes;
    Tracer t(h);
    Status st = Status::ok;
    std::int64_t now = start;
    while (now < deadline_ns) {
        std::uint64_t done;
        std::uint64_t marks = 0;
        if (s.sweeping) {
            const std::size_t before = r.sweep_next;
            sweep_some(h, r, r.settings.slice_pages);
            done = r.sweep_next - before;
            rep.pages_swept += done;
        } else if (s.marking && !r.grey.empty()) {
            drain_slice(r, t, r.settings.slice_objects, r.settings.slice_marks, &done, &marks);
            rep.objects_traced += done;
            rep.references_marked += marks;
        } else if (s.marking) {
            /* uncut: the mark's finish, then the sweep's start */
            st = end_mark(h, r);
            const std::int64_t finished = read_clock(r);
            start_sweep(h, r);
            const std::int64_t swept = read_clock(r);
            rep.finished_mark = true;
            rep.finish_mark_ns = finished - now;
            rep.sweep_start_ns = swept - finished;
            now = swept;
            if (st != Status::ok)
                break;
            continue;
        } else if (mark_due(h, r)) {
            /* uncut: the root scan */
            start_mark(h, r);
            const std::int64_t started = read_clock(r);
            rep.started_mark = true;
            rep.start_mark_ns = started - now;
            now = started;
            continue;
        } else {
            break;
        }
        const std::int64_t after = read_clock(r);
        rep.slices += 1;
        if (done > rep.most_in_slice)
            rep.most_in_slice = static_cast<std::uint32_t>(done);
        if (marks > rep.most_marks_in_slice)
            rep.most_marks_in_slice = marks;
        if (after - now > rep.longest_slice_ns)
            rep.longest_slice_ns = after - now;
        now = after;
    }
    rep.used_ns = now - start;
    rep.idle = !s.sweeping && !s.marking && !mark_due(h, r);
    /* (a deadline already past is a box of 0, not an overrun) */
    rep.overrun = rep.used_ns > saturating_add(rep.box_ns > 0 ? rep.box_ns : 0, r.settings.overrun_margin_ns);
    if (rep.overrun)
        r.pacer.overruns += 1;
    if (report != nullptr)
        *report = rep;
    return st;
}

bool over_heap_limit() noexcept
{
    const Heap &h = *detail::current;
    const Records &r = records(*detail::current);
    const double live = static_cast<double>(live_floor(r));
    const double heap = static_cast<double>(r.totals.live_bytes + (h.state.allocated_bytes - r.allocated_at_cycle));
    return heap > r.settings.heap_limit * live;
}

std::int64_t plan_box(std::int64_t frame_ns, std::int64_t slack_ns) noexcept
{
    Records &r = records(*detail::current);
    const Settings &cfg = r.settings;
    /* frame_share is in [0, 1] (set_settings()), so the product fits; the
     * comparison keeps the conversion defined at its top. */
    const double share_d = cfg.frame_share * static_cast<double>(frame_ns > 0 ? frame_ns : 0);
    const std::int64_t share = share_d >= 9.2e18 ? int64_max : static_cast<std::int64_t>(share_d);
    /* the room to the frame's deadline (slack is what is left after the share) */
    std::int64_t room = saturating_add(share, slack_ns);
    if (room < 0)
        room = 0;
    std::int64_t box = room < cfg.box_cap_ns ? room : cfg.box_cap_ns;
    r.pacer.boxes += 1;
    if (box < cfg.forced_minimum_ns && over_heap_limit()) {
        box = cfg.forced_minimum_ns;
        r.pacer.forced_minimums += 1;
    }
    if (box > room)
        r.pacer.late_frames += 1;
    return box;
}

Status collect_frame(std::int64_t frame_ns, std::int64_t slack_ns, BoxReport *report) noexcept
{
    if (detail::current->state.unrooted_frames != 0) {
        if (report != nullptr)
            *report = BoxReport{};
        return Status::not_idle;
    }
    const std::int64_t box = plan_box(frame_ns, slack_ns);
    return collect_until(saturating_add(now_ns(), box), report);
}

PacerStats pacer_stats() noexcept
{
    return records(*detail::current).pacer;
}

}  // namespace snakehead::gc
