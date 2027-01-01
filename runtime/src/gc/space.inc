// SPDX-License-Identifier: MIT
/*
 * The reserved range and its side table (gc.hpp): part of gc.cpp,
 * which includes it (one translation unit, as Snakehead's build takes the
 * collector).
 *
 * One range of address space is reserved once, at the first heap's first use,
 * and never given back. Its 64 KiB pages are handed out to the heaps and to
 * the shared space under one lock (a page is taken once per 64 KiB allocated,
 * a run once per large object over medium_max bytes), and the side table
 * (detail::side_table) records whose each page is. So every question the
 * collector, the store entry and the load check ask of an address ("is it a
 * heap object, and whose?") is one load from that table.
 *
 * - **Single pages** are committed sixteen at a time and stay committed when
 *   they come back (up to page_cache of them; past that they are given back to
 *   the system): what takes them clears what it uses (the header, each cell as
 *   it is allocated).
 *   Past the heap's first 4 MiB the range is committed in pieces of 2 MiB,
 *   for which Linux is asked for large pages (MADV_HUGEPAGE).
 * - **Runs** (several pages for one large object) are handed out zeroed. A
 *   released run stays committed while the runs' cache has room (run_cache
 *   pages), for the next run of its length, which clears what it uses; past
 *   that it is given back to the system and joins the free runs, each joined
 *   with its free neighbours. A request takes the shortest free run that fits
 *   and puts the rest back. On POSIX the committed part of the range stays one
 *   mapping (see os_discard()).
 * - The first pages of the range are never committed: a tombstone, the pointer
 *   the shared cycle writes over a reference into an ended region, points
 *   there (16 bytes per heap id), so a use of one faults instead of reading
 *   another object.
 *
 * On a target without address space to reserve (32-bit, wasm) the "range" is
 * the whole address space and the pages come from the standard allocator.
 */

/* (SNAKEHEAD_GC_NO_RESERVE: the other form on a 64-bit target, to compile it; it cannot
 * run there, where the table does not span the address space) */
#if UINTPTR_MAX > 0xffffffffu && !defined(__EMSCRIPTEN__) && !defined(SNAKEHEAD_GC_NO_RESERVE)
#define SNAKEHEAD_GC_RESERVE 1
#if defined(_WIN32)
extern "C" {
__declspec(dllimport) void *__stdcall VirtualAlloc(void *address, std::size_t size, unsigned long type, unsigned long protect);
__declspec(dllimport) int __stdcall VirtualFree(void *address, std::size_t size, unsigned long type);
}
#else
#include <sys/mman.h>
#if defined(__APPLE__)
#include <TargetConditionals.h>
#endif
#endif
#endif

namespace snakehead::gc {

namespace detail {

constinit std::atomic<std::uintptr_t> space_base{0};
SideTable side_table;
#if !defined(__cpp_lib_atomic_ref)
static_assert(sizeof(std::atomic<std::uint16_t>) == sizeof(std::uint16_t) &&
                  alignof(std::atomic<std::uint16_t>) == alignof(std::uint16_t),
              "the side table's words are read as atomics");
#endif

}  // namespace detail

namespace {

/* AddressSanitizer's poisoning of [p, p + size) (nothing without it). Memory
 * that comes back to the collector is unpoisoned before the collector writes
 * there or hands it on, whatever its user poisoned in it (the contract in gc.hpp, rule 5). */
#if defined(SNAKEHEAD_GC_ASAN)
void poison(void *p, std::size_t size) noexcept { __asan_poison_memory_region(p, size); }
void unpoison(void *p, std::size_t size) noexcept { __asan_unpoison_memory_region(p, size); }
#else
void poison(void *, std::size_t) noexcept {}
void unpoison(void *, std::size_t) noexcept {}
#endif

using detail::PageHeader;
using detail::id_mask;
using detail::mixed_bit;
using detail::no_id;
using detail::shared_id;
using detail::side_entry;
using detail::space_pages;
using detail::tomb_id;

/* Pages at the range's start that are never committed: where tombstones point. */
constexpr std::size_t tomb_pages = (std::size_t{id_mask} + 1) * alignment / page_size;
/* Single pages committed at once at the range's frontier. */
constexpr std::size_t commit_chunk = 16;
/* Pages past the frontier made readable and writable at once (POSIX; 4 MiB). */
constexpr std::size_t ready_chunk = 64;
/* Single pages kept committed when they come back. */
constexpr std::size_t page_cache = 256;
/* Pages of released runs kept committed (64 MiB). */
constexpr std::size_t run_cache = 1024;
/* What the system commits and gives back by. */
constexpr std::size_t os_page = 4096;

/* A released run kept committed: where it starts, and how far it is committed. */
struct CachedRun {
    std::uint32_t start;
    std::uint32_t committed;  /* in os_page units */
};

struct Space {
    std::mutex lock;
    char *base = nullptr;
    std::size_t limit = 0;     /* pages reserved */
    std::size_t frontier = 0;  /* the first page never handed out */
    std::size_t readied = 0;   /* POSIX: the pages before it are readable and writable (commit_frontier()) */
    std::vector<std::uint32_t> free_pages;  /* single pages, committed (their contents left as they were) */
    /* Released runs kept committed, by length (their contents left as they were). */
    std::map<std::uint32_t, std::vector<CachedRun>> cached;
    std::size_t cached_pages = 0;
    /* Free runs given back to the system (they read zero when taken again),
     * joined with their free neighbours: by start, and by length. */
    std::map<std::uint32_t, std::uint32_t> free_by_start;
    std::set<std::pair<std::uint32_t, std::uint32_t>> free_by_length;
    std::vector<std::uint16_t> free_ids;
    std::uint16_t next_id = detail::first_heap_id;
    std::uint64_t committed_pages = 0;  /* handed out or cached (a run counts its pages) */
};

/* Where the tombstones point: the range's first pages, or, with no range, a
 * block of their own that is never used. */
constinit std::atomic<std::uintptr_t> g_tomb_base{0};

Space &space() noexcept
{
    /* never destroyed: a heap of static storage gives its pages back at exit, after it */
    static Space &s = *new Space;
    return s;
}

#if defined(SNAKEHEAD_GC_RESERVE)

/* The system's part. Reserved address space is committed before its first use
 * (commit) and discarded when it is given back: its memory returns to the
 * system and reads zero when it is used again, after recommit().
 *
 * - Windows: MEM_COMMIT, MEM_DECOMMIT, and MEM_COMMIT again. A run is
 *   committed as far as its object reaches.
 * - POSIX: the first commit makes the pages readable and writable, in whole
 *   64 KiB pages; a discard is madvise(MADV_DONTNEED) alone, which leaves the
 *   mapping as it is, and recommit() is nothing. So the committed part of the
 *   range stays one mapping however many runs come and go (a mapping per
 *   run's committed and uncommitted part ran a process out of mappings at
 *   about 32,000 large objects: the kernel's default limit is 65,530).
 * - macOS and iOS: MADV_DONTNEED leaves the bytes as they were, so the
 *   pages are mapped anew in their place, which gives zeros. (Their system
 *   has no such limit of mappings.) */
#if defined(_WIN32)
void *os_reserve(std::size_t bytes) noexcept
{
    return VirtualAlloc(nullptr, bytes, 0x2000 /* MEM_RESERVE */, 0x01 /* PAGE_NOACCESS */);
}
bool os_commit(void *p, std::size_t bytes) noexcept
{
    return VirtualAlloc(p, bytes, 0x1000 /* MEM_COMMIT */, 0x04 /* PAGE_READWRITE */) != nullptr;
}
bool os_recommit(void *p, std::size_t bytes) noexcept
{
    return os_commit(p, bytes);
}
void os_discard(void *p, std::size_t bytes) noexcept
{
    VirtualFree(p, bytes, 0x4000 /* MEM_DECOMMIT */);
}
/* How much of a run of n pages whose object ends `bytes` in is committed. */
std::size_t run_commit_bytes(std::size_t, std::size_t bytes) noexcept
{
    return (bytes + os_page - 1) / os_page * os_page;
}
#else
void *os_reserve(std::size_t bytes) noexcept
{
    /* (one page more, to start on a 64 KiB boundary) */
    void *p = mmap(nullptr, bytes + page_size, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
    if (p == MAP_FAILED)
        return nullptr;
    const auto a = (reinterpret_cast<std::uintptr_t>(p) + page_size - 1) & ~(page_size - 1);
    return reinterpret_cast<void *>(a);
}
bool os_commit(void *p, std::size_t bytes) noexcept
{
    return mprotect(p, bytes, PROT_READ | PROT_WRITE) == 0;
}
bool os_recommit(void *, std::size_t) noexcept
{
    return true;
}
void os_discard(void *p, std::size_t bytes) noexcept
{
#if defined(__APPLE__)
    if (mmap(p, bytes, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED | MAP_NORESERVE, -1, 0) == MAP_FAILED)
        std::memset(p, 0, bytes);   /* (kept, then, but zero) */
#else
    madvise(p, bytes, MADV_DONTNEED);
#endif
}
std::size_t run_commit_bytes(std::size_t n, std::size_t) noexcept
{
    return n * page_size;
}
#endif

/* Reserves the range (once): as much as space_pages (256 GiB on a 64-bit
 * target), or half of that again and again down to 1 GiB where the system has
 * less to give. */
void reserve_space(Space &s) noexcept
{
    if (s.base != nullptr)
        return;
    std::size_t most = space_pages;
#if defined(__APPLE__) && TARGET_OS_IPHONE
    /* (an app has a few GiB to some 50 of address space in all, which its other parts need as well: 16 GiB) */
    most = std::min(most, std::size_t{1} << 18);
#endif
    for (std::size_t pages = most; pages >= (std::size_t{1} << 14); pages /= 2) {
        void *p = os_reserve(pages * page_size);
        if (p == nullptr)
            continue;
        s.base = static_cast<char *>(p);
        s.limit = pages;
        s.frontier = tomb_pages;
        for (std::size_t i = 0; i < tomb_pages; ++i)
            side_entry(i).store(tomb_id, std::memory_order_relaxed);
#if defined(SNAKEHEAD_GC_LSAN_ROOTS)
        /* what a heap object owns outside the heap is reachable from here */
        __lsan_register_root_region(p, pages * page_size);
#endif
        g_tomb_base.store(reinterpret_cast<std::uintptr_t>(p), std::memory_order_release);
        detail::space_base.store(reinterpret_cast<std::uintptr_t>(p), std::memory_order_release);
        return;
    }
}

void set_entries(std::size_t index, std::size_t n, std::uint16_t id) noexcept
{
    for (std::size_t i = 0; i < n; ++i)
        side_entry(index + i).store(id, std::memory_order_release);
}

/* A discarded run joins the free ones, and its free neighbours. */
void add_free(Space &s, std::uint32_t start, std::uint32_t length) noexcept
{
    auto next = s.free_by_start.lower_bound(start);
    if (next != s.free_by_start.begin()) {
        auto prev = std::prev(next);
        if (prev->first + prev->second == start) {
            start = prev->first;
            length += prev->second;
            s.free_by_length.erase({prev->second, prev->first});
            s.free_by_start.erase(prev);
        }
    }
    if (next != s.free_by_start.end() && start + length == next->first) {
        length += next->second;
        s.free_by_length.erase({next->second, next->first});
        s.free_by_start.erase(next);
    }
    s.free_by_start[start] = length;
    s.free_by_length.insert({length, start});
}

/* The shortest free run of at least n pages, cut to n (false: none). */
bool take_free(Space &s, std::uint32_t n, std::uint32_t *start) noexcept
{
    auto it = s.free_by_length.lower_bound({n, 0});
    if (it == s.free_by_length.end())
        return false;
    const std::uint32_t length = it->first;
    *start = it->second;
    s.free_by_length.erase(it);
    s.free_by_start.erase(*start);
    if (length > n) {
        s.free_by_start[*start + n] = length - n;
        s.free_by_length.insert({length - n, *start + n});
    }
    return true;
}

#if defined(MADV_HUGEPAGE)
inline constexpr std::size_t huge_page = std::size_t{1} << 21;
inline constexpr std::size_t small_heap_pages = (std::size_t{4} << 20) / page_size;
/* The first page at or after `to` that begins a large one. */
std::size_t huge_end(const Space &s, std::size_t to) noexcept
{
    const auto base = reinterpret_cast<std::uintptr_t>(s.base);
    return (((base + to * page_size + huge_page - 1) & ~(huge_page - 1)) - base) / page_size;
}
#endif

/* The n pages at the frontier committed, `bytes` of them on Windows. On POSIX a commit takes no
 * memory, only a system call (and, page by page, a change of the mapping), so it goes on for
 * ready_chunk pages at least: a program that makes many large objects made a call for each. */
bool commit_frontier(Space &s, std::size_t n, std::size_t bytes) noexcept
{
#if defined(_WIN32)
    return os_commit(s.base + s.frontier * page_size, bytes) && n != 0;
#else
    static_cast<void>(bytes);
    const std::size_t end = s.frontier + n;
    if (end <= s.readied)
        return true;
    const std::size_t from = s.readied > s.frontier ? s.readied : s.frontier;
    std::size_t to = end - from < ready_chunk ? from + ready_chunk : end;
#if defined(MADV_HUGEPAGE)
    /* Past the first pages, whole 2 MiB pieces, each of one large page where the system has one: the marks and
     * the program read objects all over the heap, and find the address of each in fewer steps. A small heap keeps
     * to small pages, which take memory only as they are used. */
    if (from >= small_heap_pages)
        to = huge_end(s, to);
#endif
    if (to > s.limit)
        to = s.limit;
    /* (refused, as where the system counts what is writable: what is needed alone) */
    if (!os_commit(s.base + from * page_size, (to - from) * page_size)) {
        to = end;
        if (!os_commit(s.base + from * page_size, (to - from) * page_size))
            return false;
    }
#if defined(MADV_HUGEPAGE)
    if (from >= small_heap_pages)
        madvise(s.base + from * page_size, (to - from) * page_size, MADV_HUGEPAGE);
#endif
    s.readied = to;
    return true;
#endif
}

/* A released run of n pages kept committed (false: none). Of that length only: cutting a longer
 * one leaves pieces that later runs do not fit (measured: docs/memory.md). */
bool take_kept(Space &s, std::uint32_t n, CachedRun *run) noexcept
{
    auto kept = s.cached.find(n);
    if (kept == s.cached.end())
        return false;
    *run = kept->second.back();
    kept->second.pop_back();
    if (kept->second.empty())
        s.cached.erase(kept);
    s.cached_pages -= n;
    return true;
}

/* One page for the heap `id` (null: no memory). Its contents are whatever its
 * last use left. */
PageHeader *take_page(std::uint16_t id) noexcept
{
    Space &s = space();
    std::lock_guard<std::mutex> g(s.lock);
    reserve_space(s);
    if (s.base == nullptr)
        return nullptr;
    std::uint32_t index;
    if (!s.free_pages.empty()) {
        index = s.free_pages.back();
        s.free_pages.pop_back();
    } else if (take_free(s, 1, &index)) {
        if (!os_recommit(s.base + std::size_t{index} * page_size, page_size)) {
            add_free(s, index, 1);
            return nullptr;
        }
        s.committed_pages += 1;
    } else {
        const std::size_t n = s.limit - s.frontier < commit_chunk ? s.limit - s.frontier : commit_chunk;
        if (n == 0 || !commit_frontier(s, n, n * page_size))
            return nullptr;
        index = static_cast<std::uint32_t>(s.frontier);
        for (std::size_t i = n; i > 1; --i)
            s.free_pages.push_back(static_cast<std::uint32_t>(s.frontier + i - 1));
        s.frontier += n;
        s.committed_pages += n;
    }
    set_entries(index, 1, id);
    return reinterpret_cast<PageHeader *>(s.base + std::size_t{index} * page_size);
}

/* A run of n pages for the heap `id`, its first `bytes` bytes committed and
 * zero (null: no memory): a released run kept committed (take_kept();
 * cleared here, outside the lock), else a free one, else new pages.
 * *committed is how far it is committed, for release_pages(). */
PageHeader *take_run(std::size_t n, std::size_t bytes, std::uint16_t id, std::uint32_t *committed, Gap gap) noexcept
{
    Space &s = space();
    std::size_t index;
    std::size_t dirty = 0;  /* bytes to clear */
    {
        std::lock_guard<std::mutex> g(s.lock);
        reserve_space(s);
        if (s.base == nullptr || n > 0xffffffffu)
            return nullptr;
        const std::size_t want = run_commit_bytes(n, bytes);
        std::uint32_t start = 0;
        CachedRun run{};
        if (take_kept(s, static_cast<std::uint32_t>(n), &run)) {
            const std::size_t have = std::size_t{run.committed} * os_page;
            if (have < want && !os_commit(s.base + std::size_t{run.start} * page_size, want)) {
                s.cached[static_cast<std::uint32_t>(n)].push_back(run);
                s.cached_pages += n;
                return nullptr;
            }
            index = run.start;
            dirty = have < bytes ? have : bytes;
            *committed = static_cast<std::uint32_t>((have > want ? have : want) / os_page);
        } else {
            if (take_free(s, static_cast<std::uint32_t>(n), &start)) {
                index = start;
                if (!os_recommit(s.base + index * page_size, want)) {
                    add_free(s, start, static_cast<std::uint32_t>(n));
                    return nullptr;
                }
            } else {
                if (s.limit - s.frontier < n || !commit_frontier(s, n, want))
                    return nullptr;
                index = s.frontier;
                s.frontier += n;
            }
            s.committed_pages += n;
            *committed = static_cast<std::uint32_t>(want / os_page);
        }
        set_entries(index, n, id);
    }
    char *p = s.base + index * page_size;
    if (dirty != 0) {
        /* (what the gap has in the dirty part is left) */
        const std::size_t from = std::min(dirty, gap.size == 0 ? dirty : detail::page_header + gap.from);
        const std::size_t to = std::min(dirty, from + gap.size);
        std::memset(p, 0, from);
        std::memset(p + to, 0, dirty - to);
    }
    return reinterpret_cast<PageHeader *>(p);
}

/* A page (run: false) or a run of n pages back, its entries cleared. A page,
 * and a run while the runs' cache has room, stays committed for the next
 * taker; anything else is given back to the system and joins the free runs.
 * `committed`: how far a run is committed (take_run()). */
void release_pages(PageHeader *pg, std::size_t n, bool run, std::uint32_t committed = 0) noexcept
{
    unpoison(pg, run && committed != 0 ? std::size_t{committed} * os_page : n * page_size);
    Space &s = space();
    std::lock_guard<std::mutex> g(s.lock);
    const auto index = static_cast<std::size_t>(reinterpret_cast<char *>(pg) - s.base) / page_size;
    set_entries(index, n, no_id);
    if (!run && s.free_pages.size() < page_cache) {
        s.free_pages.push_back(static_cast<std::uint32_t>(index));
        return;
    }
    if (run && s.cached_pages + n <= run_cache) {
        s.cached[static_cast<std::uint32_t>(n)].push_back(CachedRun{static_cast<std::uint32_t>(index), committed});
        s.cached_pages += n;
        return;
    }
    os_discard(pg, run ? std::size_t{committed} * os_page : n * page_size);
    s.committed_pages -= n;
    add_free(s, static_cast<std::uint32_t>(index), static_cast<std::uint32_t>(n));
}

/* A part of what a run about to be released has committed, `most` bytes of its end, back to the
 * system ahead of it, when release_pages() would not keep the run: a discard takes the time of what
 * was there (about 0.1 ms a megabyte), and that one holds the space's lock. False: nothing to do. */
bool trim_run(PageHeader *pg, std::size_t n, std::uint32_t *committed, std::size_t most) noexcept
{
    const auto part = static_cast<std::uint32_t>(most / os_page);
    if (*committed <= part)
        return false;
    {
        Space &s = space();
        std::lock_guard<std::mutex> g(s.lock);
        if (s.cached_pages + n <= run_cache)
            return false;
    }
    *committed -= part;
    char *from = reinterpret_cast<char *>(pg) + std::size_t{*committed} * os_page;
    unpoison(from, most);
    os_discard(from, most);
    return true;
}

#else  /* no range to reserve: the whole address space, pages from the standard allocator */

void *aligned_pages(std::size_t n) noexcept
{
#if defined(_WIN32)
    return _aligned_malloc(n * page_size, page_size);
#else
    return std::aligned_alloc(page_size, n * page_size);
#endif
}

void set_entries(std::size_t index, std::size_t n, std::uint16_t id) noexcept
{
    for (std::size_t i = 0; i < n; ++i)
        side_entry(index + i).store(id, std::memory_order_release);
}

/* No range to reserve: only the tombstones' block, once. */
void reserve_space(Space &s) noexcept
{
    if (s.base != nullptr)
        return;
    void *p = aligned_pages(tomb_pages);
    if (p == nullptr)
        return;
    s.base = static_cast<char *>(p);
    set_entries(reinterpret_cast<std::uintptr_t>(p) / page_size, tomb_pages, tomb_id);
    g_tomb_base.store(reinterpret_cast<std::uintptr_t>(p), std::memory_order_release);
}

PageHeader *take_page(std::uint16_t id) noexcept
{
    void *p = aligned_pages(1);
    if (p == nullptr)
        return nullptr;
    Space &s = space();
    std::lock_guard<std::mutex> g(s.lock);
    s.committed_pages += 1;
    set_entries(reinterpret_cast<std::uintptr_t>(p) / page_size, 1, id);
    return static_cast<PageHeader *>(p);
}

PageHeader *take_run(std::size_t n, std::size_t bytes, std::uint16_t id, std::uint32_t *committed, Gap gap) noexcept
{
    *committed = 0;
    void *p = aligned_pages(n);
    if (p == nullptr)
        return nullptr;
    std::memset(p, 0, bytes);
    Space &s = space();
    std::lock_guard<std::mutex> g(s.lock);
    s.committed_pages += n;
    set_entries(reinterpret_cast<std::uintptr_t>(p) / page_size, n, id);
    return static_cast<PageHeader *>(p);
}

void release_pages(PageHeader *pg, std::size_t n, bool, std::uint32_t = 0) noexcept
{
    unpoison(pg, n * page_size);
    {
        Space &s = space();
        std::lock_guard<std::mutex> g(s.lock);
        s.committed_pages -= n;
        set_entries(reinterpret_cast<std::uintptr_t>(pg) / page_size, n, no_id);
    }
#if defined(_WIN32)
    _aligned_free(pg);
#else
    std::free(pg);
#endif
}

bool trim_run(PageHeader *, std::size_t, std::uint32_t *, std::size_t) noexcept { return false; }

#endif

/* An id for a new heap (0: none left), and one back. */
std::uint16_t take_id() noexcept
{
    Space &s = space();
    std::lock_guard<std::mutex> g(s.lock);
    reserve_space(s);  /* (a heap's first use is the first use of the range) */
    if (!s.free_ids.empty()) {
        const std::uint16_t id = s.free_ids.back();
        s.free_ids.pop_back();
        return id;
    }
    if (s.next_id > id_mask)
        return 0;
    return s.next_id++;
}

void release_id(std::uint16_t id) noexcept
{
    Space &s = space();
    std::lock_guard<std::mutex> g(s.lock);
    s.free_ids.push_back(id);
}

/* The size class of a large object up to medium_max bytes, and the class's cell
 * size. Eight classes per doubling to 4 KiB (..., 1024, 1152, ...): a cell
 * wastes at most an eighth, and a page's tail at most a cell under 4 KiB. Above that a page holds few cells and the tail of a
 * geometric class would be a large part of it (a fifth of the page at 16 KiB
 * cells), so the classes are the sizes that split the page's cells into 15,
 * 14, ... 4 equal cells with at most 15 bytes of each left over. */
constexpr std::size_t block_payload = page_size - detail::page_header;
constexpr std::size_t geometric_min = 256;   /* (the classes under small_max are never asked for) */
constexpr std::size_t geometric_max = 4096;
constexpr std::size_t geometric_classes = 32;
constexpr std::size_t most_split = 15;
constexpr std::size_t least_split = 4;

constexpr std::size_t split_cell(std::size_t cells) noexcept
{
    return block_payload / cells / alignment * alignment;
}

static_assert(split_cell(least_split) == medium_max, "medium_max is a quarter of a page's cells");
static_assert(split_cell(most_split) > geometric_max && medium_classes == geometric_classes + most_split - least_split + 1);

std::size_t medium_class(std::size_t bytes) noexcept
{
    if (bytes > geometric_max) {
        std::size_t cells = block_payload / bytes;
        if (split_cell(cells) < bytes)
            cells -= 1;
        return geometric_classes + (most_split - cells);
    }
    const auto d = static_cast<std::size_t>(std::bit_width((bytes - 1) >> 8)) - 1;
    const std::size_t low = geometric_min << d;
    return d * 8 + (bytes - low - 1) / (low / 8);
}

std::size_t medium_cell(std::size_t k) noexcept
{
    if (k >= geometric_classes)
        return split_cell(most_split - (k - geometric_classes));
    const std::size_t low = geometric_min << (k / 8);
    return low + (k % 8 + 1) * (low / 8);
}

}  // namespace

}  // namespace snakehead::gc
