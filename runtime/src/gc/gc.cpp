// SPDX-License-Identifier: MIT
#if !defined(SNAKEHEAD_GC_MINI)   /* (built instead: mini.cpp) */
/*
 * The collector's out-of-line part (gc.hpp): a heap's records, the slow path
 * of allocation, marking, finalizers and the lazy sweep.
 *
 * The records use the standard containers: without exceptions, running out of
 * memory for them stops the program.
 * Running out of memory for the heap itself is a Status.
 *
 * It is one translation unit: space.inc (the reserved range), shared.inc (the
 * shared heap and promotion) and world.inc (a stopped world's cycle, a
 * thread's end) are its parts.
 */
/* Snakehead's debug builds (-DSNAKEHEAD_DEBUG, which its driver passes in the dev
 * profile and with debug-checks, for this file as for every other) turn the collector's debug checks on, as the runtime's headers
 * do (snakehead/core.hpp): the headers' inline checks and this file's agree. */
#if defined(SNAKEHEAD_DEBUG) && !defined(SNAKEHEAD_GC_DEBUG)
#define SNAKEHEAD_GC_DEBUG 1
#endif

#include "snakehead/gc/gc.hpp"
#include "snakehead/gc/shared.hpp"

#include <algorithm>
#include <bit>
#include <chrono>
#include <cstdlib>
#include <iterator>
#include <map>
#include <mutex>
#include <set>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

/* Under AddressSanitizer a spare large object is poisoned while it waits, so
 * that a read of a freed large object is still reported as one; and the leak
 * check is told that what heap objects own is reachable from the range. */
#if defined(__SANITIZE_ADDRESS__)
#define SNAKEHEAD_GC_ASAN 1
#elif defined(__has_feature)
#if __has_feature(address_sanitizer)
#define SNAKEHEAD_GC_ASAN 1
#endif
#endif
#if defined(SNAKEHEAD_GC_ASAN) && defined(__linux__)
#define SNAKEHEAD_GC_LSAN_ROOTS 1
#endif
/* (the sanitizers' own headers declare their entry points: a declaration of ours
 * would name a reserved identifier, which a build that makes that an error, as
 * Snakehead's corpus test does, refuses) */
#if defined(SNAKEHEAD_GC_ASAN)
#include <sanitizer/asan_interface.h>
#endif
#if defined(SNAKEHEAD_GC_LSAN_ROOTS)
#include <sanitizer/lsan_interface.h>
#endif

/* Freed cells are filled with a pattern (fill_freed()) where the collector's
 * debug checks are on, so that a pointer kept across an idle point against the
 * contract reads garbage at once instead of a dead object's stale bytes
 * (the contract in gc.hpp, rule 5). -DSNAKEHEAD_GC_POISON=0 turns it off in a
 * debug build, -DSNAKEHEAD_GC_POISON=1 on in a release one. Off, it is not
 * compiled: release builds pay nothing. */
#if !defined(SNAKEHEAD_GC_POISON)
#if defined(SNAKEHEAD_GC_DEBUG)
#define SNAKEHEAD_GC_POISON 1
#else
#define SNAKEHEAD_GC_POISON 0
#endif
#elif (0 - SNAKEHEAD_GC_POISON - 1) == 1  /* (true only when it is defined as nothing) */
#error "SNAKEHEAD_GC_POISON is defined as nothing: define it as 0 or 1"
#endif

/* A hint that the line at p is read soon (the log's drain reads page headers
 * the stores named in no order of memory). */
#if defined(__GNUC__) || defined(__clang__)
#define SNAKEHEAD_GC_PREFETCH(p) __builtin_prefetch(p)
#elif defined(_MSC_VER) && (defined(_M_X64) || defined(_M_IX86))
#include <intrin.h>
#define SNAKEHEAD_GC_PREFETCH(p) _mm_prefetch(reinterpret_cast<const char *>(p), _MM_HINT_T0)
#else
#define SNAKEHEAD_GC_PREFETCH(p) static_cast<void>(p)
#endif

namespace snakehead::detail {
int write_whole(bool err, std::string_view text);   // (str.hpp: text.cpp)
}

namespace snakehead::gc {
namespace {

/* Bytes of a cell that its caller writes at once, all of them: they are not cleared before. */
struct Gap {
    std::size_t from = 0, size = 0;
};
void clear_around(void *p, std::size_t bytes, Gap gap) noexcept
{
    std::memset(p, 0, gap.size == 0 ? bytes : gap.from);
    if (gap.size != 0)
        std::memset(static_cast<char *>(p) + gap.from + gap.size, 0, bytes - gap.from - gap.size);
}

}  // namespace
}  // namespace snakehead::gc

#include "space.inc"

namespace snakehead::gc {

namespace detail {

constinit DefaultHeap the_default_heap;

/* A large object: its size, where its header is, and the sweep that last passed
 * it (one made during a sweep is not that sweep's to free). Its mark is its
 * cell's, in its page. */
struct Large {
    std::size_t size;
    std::size_t offset;
    std::uint64_t swept;
};

/* A medium size class of a heap: where its large objects' cells come from. */
struct BlockClass {
    char *cursor = nullptr;
    char *limit = nullptr;
    void *free = nullptr;
};

/* A stack of objects in chunks (the grey stack, and the barrier's log): it grows
 * by a chunk, so a push never copies what is there, and what it costs at most
 * is one allocation of chunk_bytes. Emptied chunks are kept (up to spare_max of
 * them, until trim()), so a stack that fills and empties over and over (the log,
 * every frame of a mark) writes into memory it has touched before and does not
 * go to the allocator each time. */
inline constexpr std::size_t chunk_bytes = 32 * 1024;

/* tests: how many of the next chunk allocations fail (detail::fail_chunks()) */
std::atomic<std::uint32_t> g_fail_chunks{0};

struct Chunk {
    Chunk *next;
    std::size_t count;
    Object *items[(chunk_bytes - 2 * sizeof(void *)) / sizeof(Object *)];
};
inline constexpr std::size_t chunk_items = sizeof(Chunk::items) / sizeof(Object *);

struct Stack {
    static constexpr std::size_t spare_max = 32;  /* 1 MiB */

    Chunk *top = nullptr;     /* null, or the chunk pushed to and popped from */
    Chunk *spares = nullptr;  /* emptied chunks, kept (the last emptied first) */
    std::size_t chunks = 0;   /* linked from top */
    std::size_t spare_count = 0;

    Stack() noexcept = default;
    Stack(const Stack &) = delete;
    Stack &operator=(const Stack &) = delete;
    ~Stack() noexcept
    {
        clear();
        trim(0);
    }

    bool empty() const noexcept { return top == nullptr; }
    /* Whether the next push needs a chunk. */
    bool full() const noexcept { return top == nullptr || top->count == chunk_items; }

    /* A chunk on top (a spare, else a new one). False: no memory for one. */
    [[nodiscard]] bool grow() noexcept
    {
        Chunk *c = spares;
        if (c != nullptr) {
            spares = c->next;
            spare_count -= 1;
        } else if (g_fail_chunks.load(std::memory_order_relaxed) != 0) [[unlikely]] {
            g_fail_chunks.fetch_sub(1, std::memory_order_relaxed);
        } else {
            c = static_cast<Chunk *>(std::malloc(sizeof(Chunk)));
        }
        if (c == nullptr)
            return false;
        c->next = top;
        c->count = 0;
        top = c;
        chunks += 1;
        return true;
    }

    /* The top chunk off (it is empty, or its items are given up). */
    void drop() noexcept
    {
        Chunk *c = top;
        top = c->next;
        chunks -= 1;
        if (spare_count < spare_max) {
            c->next = spares;
            spares = c;
            spare_count += 1;
        } else {
            std::free(c);
        }
    }

    /* The spares freed, down to `keep` of them. */
    void trim(std::size_t keep) noexcept
    {
        while (spare_count > keep) {
            Chunk *c = spares;
            spares = c->next;
            spare_count -= 1;
            std::free(c);
        }
    }

    /* (Without memory for a chunk the program stops, as the other records' containers do.) */
    void push(Object *o) noexcept
    {
        if (full() && !grow()) [[unlikely]]
            std::abort();
        top->items[top->count++] = o;
    }

    /* The last one pushed (not empty()). */
    Object *pop() noexcept
    {
        Object *o = top->items[--top->count];
        if (top->count == 0)
            drop();
        return o;
    }

    void clear() noexcept
    {
        while (top != nullptr)
            drop();
    }

    /* The top chunk of `from` (not empty()) on top of this stack; no object is copied. */
    void take_chunk(Stack &from) noexcept
    {
        Chunk *c = from.top;
        from.top = c->next;
        from.chunks -= 1;
        c->next = top;
        top = c;
        chunks += 1;
    }
    /* All of `from`'s. */
    void take_all(Stack &from) noexcept
    {
        while (!from.empty())
            take_chunk(from);
    }
};

/* The identity numbers of a heap's objects, by address: open addressing in one block, as each lookup of
 * an object in a set or a dict asks here. A number is odd, so an entry's number of 0 is none (free
 * where the address is 0 too, else a dropped one's). */
class Numbers {
public:
    bool empty() const noexcept { return live == 0; }
    /* The number of key, 0 where it has none; the caller fills it (at once: the place moves). */
    std::uint64_t &of(std::uintptr_t key)
    {
        if ((taken + 1) * 4 > slots.size() * 3) [[unlikely]]
            rebuild();
        std::size_t free = none;
        for (std::size_t i = place(key);; i = (i + 1) & (slots.size() - 1)) {
            Slot &s = slots[i];
            if (s.key == key && s.number != 0) [[likely]]
                return s.number;
            if (s.number == 0) {
                if (free == none)
                    free = i;
                if (s.key == 0)
                    break;
            }
        }
        Slot &s = slots[free];
        taken += s.key == 0 ? 1 : 0;
        ++live;
        s.key = key;
        return s.number;
    }
    void erase(std::uintptr_t key) noexcept
    {
        if (live == 0)
            return;
        for (std::size_t i = place(key); slots[i].key != 0; i = (i + 1) & (slots.size() - 1))
            if (slots[i].key == key && slots[i].number != 0) {
                slots[i].number = 0;
                --live;
                return;
            }
    }
    /* Drops the entries that keep(address) is false of. */
    template <class F>
    void drop_unless(F keep) noexcept
    {
        if (live == 0)
            return;
        for (Slot &s : slots)
            if (s.number != 0 && !keep(s.key)) {
                s.number = 0;
                --live;
            }
        if (live == 0)
            clear();
    }
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    /* Each key as where(key) has it, 0: dropped. */
    template <class F>
    void rekey(F where)
    {
        if (live == 0)
            return;
        std::vector<Slot> old(slots.size());
        old.swap(slots);
        live = taken = 0;
        for (const Slot &s : old)
            if (s.number != 0)
                if (const std::uintptr_t key = where(s.key); key != 0)
                    of(key) = s.number;
    }
#endif
    void take(Numbers &from)
    {
        for (const Slot &s : from.slots)
            if (s.number != 0)
                of(s.key) = s.number;
        from.clear();
    }
    void clear() noexcept
    {
        slots = {};
        live = taken = 0;
    }

private:
    struct Slot {
        std::uintptr_t key = 0;
        std::uint64_t number = 0;
    };
    static constexpr std::size_t none = ~std::size_t{0};
    std::vector<Slot> slots;      /* a power of two */
    std::size_t live = 0, taken = 0;   /* taken: the dropped ones' slots too */
    std::size_t place(std::uintptr_t key) const noexcept
    {
        const std::uint64_t h = static_cast<std::uint64_t>(key) * 0x9e3779b97f4a7c15ULL;
        return static_cast<std::size_t>(h >> 32) & (slots.size() - 1);
    }
    void rebuild()
    {
        std::size_t n = 16;
        while (n < live * 2 + 2)
            n *= 2;
        std::vector<Slot> old(n);
        old.swap(slots);
        taken = live;
        for (const Slot &s : old)
            if (s.number != 0) {
                std::size_t i = place(s.key);
                while (slots[i].key != 0)
                    i = (i + 1) & (n - 1);
                slots[i] = s;
            }
    }
};

#if defined(SNAKEHEAD_GC_GENERATIONAL)
/* What the generational collector keeps of a heap ("generations", below). */
struct Generations {
    enum class Phase : std::uint8_t { idle, clearing, marking, sweeping };
    bool on = false;
    Phase phase = Phase::idle;
    bool whole = false;          /* the cycle under way is of the whole heap */
    bool saw_new = false;        /* a trace came to an object made since the mark began */
    bool verifying = false;
    bool trimmed = false;
    std::uint64_t nursery = 0;   /* bytes between two cycles, once much is live */
    std::uint64_t old_from = 0;  /* with less live each cycle is of the whole heap */
    std::uint64_t objects = 0;   /* what the sweep under way kept (live: its bytes) */
    std::uint64_t live_at_whole = 0;
    std::uint64_t began = 0;     /* allocated_bytes as the cycle began */
    std::vector<PageHeader *> young;       /* pages with cells taken since the last cycle's mark began (PageHeader::handed) */
    std::vector<PageHeader *> cycle;       /* ... that the cycle under way sweeps */
    std::vector<std::uintptr_t> young_larges, cycle_larges;
    std::size_t next = 0;        /* the place in the pages cleared or swept, or in `holders` */
    std::size_t next_large = 0;
    std::vector<const void *> stored, holders;  /* holders of stores: since the mark began; before it */
    std::size_t stored_most = std::size_t{1} << 17;   /* past it the same ones are taken together */
    /* The runs taken since the mark began, and how far the objects made in them were traced. */
    struct Run { char *at, *end; std::uint32_t cell; };
    std::vector<Run> runs;
    std::vector<Object *> new_larges;
    std::vector<std::uintptr_t> seen;
    std::uint64_t live = 0, reached_larges = 0;
    /* figures (SNAKEHEAD_GC_REPORT) */
    std::uint64_t parts = 0, wholes = 0, survived = 0, given = 0, held = 0, noted = 0, forced = 0;
    std::int64_t mark_ns = 0, sweep_ns = 0, longest_ns = 0, finish_ns = 0;
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    /* "moving the young", below */
    bool moving = false;          /* SNAKEHEAD_GC_MOVE=0: nothing is moved */
    /* Where the next copies of each size go: a page of old objects, and a run of its free cells. */
    struct To {
        PageHeader *page = nullptr;
        std::size_t next = 0;
        char *cursor = nullptr, *limit = nullptr;
    } to[size_classes];
    std::vector<PageHeader *> sparse[size_classes];   /* pages with few old objects, which what is made goes into again */
    std::vector<std::uintptr_t> still;  /* addresses C was given since the last move: what is there stays, and is old after it */
    std::vector<std::uintptr_t> stay;   /* the cells that stay for those, and for the words of the stack, sorted */
    std::uint64_t moves = 0, moved = 0, moved_bytes = 0, rooted = 0, loose = 0;
    std::int64_t move_ns = 0, longest_move_ns = 0;
#endif
};
#endif

/* A heap's records: made at its first use (the default heap's may be first used
 * by a static initializer of another translation unit, adding a root tracer). */
struct Records {
    std::vector<PageHeader *> pages;        /* of small cells */
    std::vector<PageHeader *> block_pages;  /* of medium cells (large objects up to medium_max bytes) */
    BlockClass blocks[medium_classes];
    /* Pages of small cells the sweep found with no object left, whatever their class was: a class with no
     * free cell takes one before it asks for a new page. (listed is 2: no other list, no run and no free list
     * names them.) */
    std::vector<PageHeader *> vacant;
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    Generations gen;
#endif
    /* Vacant pages past what the next cycle has a use for: on their way back to the system, a few a slice. */
    std::vector<PageHeader *> leaving;
    std::uint64_t emptied = 0;   /* pages the sweep under way found empty that partial_pages still names (listed is 4) */
    /* Pages of small cells with free ones, by class (PageHeader::listed: a page is here once), and
     * the page allocation is taking runs of, from which cell on. */
    std::vector<PageHeader *> partial_pages[size_classes];
    struct RunsAt {
        PageHeader *page = nullptr;
        std::size_t next = 0;
    } runs_at[size_classes];
    std::map<std::uintptr_t, Large> larges;
    std::vector<std::map<std::uintptr_t, Large>::node_type> spare_nodes;  /* of ones freed: the next ones' */
    Stack grey;
    /* The barrier's log: what was stored into the heap (and what was made)
     * while the mark under way was open, not marked yet. The collector marks
     * from it in its own steps; a mark does not end with an entry left. */
    Stack log;
    std::vector<Object *> rescans;
    std::vector<Object *> finalizables;
    /* identity(): the numbers given to this heap's objects, by address (the
     * heap's thread's alone, no lock), and the block of numbers it gives from */
    Numbers ids;
    std::uint64_t id_next = 0;
    std::uint64_t id_end = 0;
    /* Objects handed over (Type::keep) and not taken yet: roots. */
    std::vector<Object *> kept;
    /* At a mark's finish, the rescanned objects the mark had not reached when
     * they were traced again (the keep test's candidates; empty otherwise). */
    std::vector<Object *> unreached;
    /* : the mark's keep phase. The reachability snapshot (roots and rescans
     * traced, the candidates in `unreached`) is taken once; the candidates are
     * then handed over in turn, each marked grey and traced within the finish's
     * budget, the rest left to the steps, so the finish does not grow by a
     * dropped generator's graph (hand_over_within()). `keep_cursor`
     * is the next candidate to consider in the snapshot; once it is exhausted a
     * final pass traces the roots and rescans again (script ran between steps,
     * and they change without the barrier), hands over any candidate it finds,
     * and otherwise ends the mark. `keep_final_done`: that final pass has run
     * with nothing left to hand over. */
    bool keep_snapshot = false;
    bool keep_final_done = false;
    std::size_t keep_cursor = 0;
    Root root_list{&root_list, &root_list, nullptr};
    std::vector<std::pair<RootTracerFn, void *>> root_tracers;

    Stats totals;
    Settings settings;
    ClockFn clock = nullptr;  /* null: the steady clock */
    void *clock_data = nullptr;
    bool test_mode = false;
    /* An object of the heap was promoted since the mark under way started: one that was grey
     * is not the heap's to read any more (left_to_shared()). */
    bool promoted_in_mark = false;
    std::vector<Object *> to_enter;         /* promote_from(): promoted, not traced yet */
    std::vector<const Object *> referred;   /* and what the one being traced refers to */
    std::uint64_t uncounted_bytes = 0;    /* promoted by stores, not in the shared counters yet (count_promoted()) */
    std::uint64_t uncounted_objects = 0;
    std::uint64_t promoted_bytes = 0;  /* of the heap's own objects, by its thread, so far */
    bool in_box = false;  /* a time box is under way (collect_until()) */
    bool within = false;  /* the time box under way is collect_within()'s or collect_paced()'s */
    bool paced = false;   /* ... collect_paced()'s: it ends what has no room left */
    /* The mark or the sweep under way is to end before allocated_bytes reaches room_end: what
     * it may let the heap grow by (room), and what was in use as the mark began (in_use). */
    std::uint64_t room_end = 0;
    std::uint64_t room = 0;
    std::uint64_t in_use = 0;
    std::uint64_t mark_began = 0;  /* allocated_bytes as the last mark began */
    std::uint64_t made_during = 0;  /* what the last mark and its sweep let the program allocate */
    std::uint32_t root_passes = 0;  /* of the mark under way, that left some of what they reached to the steps */
    bool cross_heap = false;  /* test mode: the mark under way reached another heap's object */
    std::uint64_t allocated_at_cycle = 0;  /* allocated_bytes when the last mark ended */
    std::uint64_t allocated_at_step = 0;
    /* The steps the mark under way has taken (collect_step()): its budget doubles every 16 of
     * them, so that a mark ends while the program allocates faster than a step traces. */
    std::uint32_t mark_steps = 0;
    /* The same for the sweep under way: a program that makes garbage faster than a step sweeps
     * would otherwise keep a sweep open, and take new memory, for many times its live size. */
    std::uint32_t sweep_steps = 0;
    /* The lazy sweep: its number (a page it passed records it), and the pages still to sweep. */
    std::uint64_t sweep_number = 0;
    std::size_t sweep_next = 0;
    std::size_t sweep_end = 0;
    std::uint64_t sweep_objects = 0;
    std::uint64_t sweep_bytes = 0;
    /* The large objects still to sweep: from the first at or after large_next. */
    bool larges_left = false;
    std::uintptr_t large_next = 0;
    /* Freed large objects kept for reuse, by size (`spares`, up to spare_cap
     * bytes: what was live after the last collection or what the last cycle
     * allocated, at least 1 MiB), and the
     * ones going back to the system a few per slice (`stale`: spares the sweep's
     * start found unused, and freed ones past the cap). */
    std::map<std::size_t, std::vector<void *>> spares;
    std::vector<std::pair<void *, std::size_t>> stale;
    std::uint64_t reusable_bytes = 0;  /* in spares */
    std::uint64_t stale_bytes = 0;     /* in stale */
    std::uint64_t spare_cap = std::uint64_t{1} << 20;
    std::uint64_t cycle_allocated = 0;  /* allocated between the last two marks' ends */
    LogStats log_stats;
    /* The log's turns with the grey objects (drain(), collect_until()): whose
     * turn is next when both wait, from one step or box to the next; what the
     * last drain() did (entries marked, grey objects traced); whether the last
     * step or box that marked entries traced nothing, and how many times in
     * this mark two in a row did (log_lap()); and whether the log is closed for
     * the rest of this mark (close_log()). */
    bool log_turn = true;
    bool log_idle = false;
    bool log_closed = false;
    std::uint32_t log_laps = 0;
    std::uint64_t drain_logged = 0;
    std::uint64_t drain_traced = 0;
    /* The element to go on from in the object partway traced (State::partial). */
    std::size_t partial_next = 0;
    /* How many times in this mark one was started anew (mark_again()). */
    std::uint32_t started_anew = 0;

    /* Promotion and the shared heap (shared.inc). The promoted objects the walk
     * took from the queue, and the element to go on from in the one it is
     * partway through (State::walk_partial). */
    std::vector<Object *> walk;
    std::size_t walk_next = 0;
    /* The shared cycle that was marking when the mark under way started (0: none). */
    std::uint64_t mark_cycle = 0;
    /* The acknowledgement gate: the epoch of the last mark's start (0: no
     * mutator had said it was running), and whether the sweep still waits for
     * every one of them to pass a safe point after it. */
    std::uint64_t mark_epoch = 0;
    bool sweep_gated = false;
    /* Pages of medium cells that lost their last taken cell since the last
     * sweep's end (they go back to the range there). */
    std::uint32_t empty_blocks = 0;
    /* The cells of the shared space this heap allocates from: a page per size
     * class in use (shared_held), its free cells. */
    SizeClass shared_classes[size_classes] = {};
    PageHeader *shared_held[size_classes] = {};
    std::uint64_t shared_stamp = 0;  /* g_shared_stamp when it last took a page */
    /* seal_heap(): the last cell of each free list (small classes, then medium
     * ones), for adopt_heap() to splice the lists in without walking them; valid
     * while `sealed` (no allocation since). */
    bool sealed = false;
    void *free_tail[size_classes] = {};
    void *block_tail[medium_classes] = {};

    Records() noexcept = default;
    Records(const Records &) = delete;
    Records &operator=(const Records &) = delete;
};

}  // namespace detail

using detail::Chunk;
using detail::Large;
using detail::PageHeader;
using detail::Records;
using detail::chunk_items;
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
    case Status::not_owned:
        return "an object of another heap or of the shared space";
    }
    return "unknown status";
}

namespace {

Records &make_records(Heap &h) noexcept;

Records &records(Heap &h) noexcept
{
    if (h.records == nullptr) [[unlikely]]
        return make_records(h);
    return *h.records;
}

/* The page a cell or an object is in, and the cell's index there. (A page of
 * a run holds one cell, of the largest size a header can say: index 0.) */
struct Cell {
    PageHeader *page;
    std::size_t index;
    std::uint64_t bit() const noexcept { return std::uint64_t{1} << (index & 63); }
    std::size_t word() const noexcept { return index >> 6; }
};

Cell cell_of(const void *p) noexcept
{
    const auto a = reinterpret_cast<std::uintptr_t>(p);
    const std::uintptr_t base = a & ~(page_size - 1);
    auto *pg = reinterpret_cast<PageHeader *>(base);
    return Cell{pg, detail::cell_index(pg, a - base - page_header)};
}

/* A page's header for cells of `cell` bytes, of the heap whose sweep number is `swept`. */
void init_page(PageHeader *pg, detail::PageKind kind, std::size_t cell, std::size_t run_pages, std::uint64_t swept) noexcept
{
    std::memset(static_cast<void *>(pg), 0, page_header);
    pg->kind = kind;
    pg->run_pages = static_cast<std::uint32_t>(run_pages);
    if (kind == detail::PageKind::run) {
        pg->cell = 0xfffffff0u;
        pg->cells = 1;
    } else {
        pg->cell = static_cast<std::uint32_t>(cell);
        pg->inverse = static_cast<std::uint32_t>(((std::uint64_t{1} << 32) + cell - 1) / cell);
        pg->cells = static_cast<std::uint32_t>((page_size - page_header) / cell);
    }
    pg->swept = swept;  /* made after the mark: nothing in it to sweep */
}

/* The pages a large object over medium_max bytes takes. */
std::size_t run_pages_for(std::size_t bytes) noexcept
{
    return (page_header + bytes + page_size - 1) / page_size;
}

/* -- the memory of large objects --------------------------------------------------
 *
 * A cell of `bytes` bytes for a large object of the heap `id`, zeroed (null: no
 * memory): of a page of its medium class, or a run of pages of its own. The
 * classes' cursors and free cells are `blocks`, their pages go to `pages`. */
void *take_block(std::uint16_t id, detail::BlockClass *blocks, std::vector<PageHeader *> &pages, std::size_t bytes,
                 std::uint64_t swept, Gap gap = {}) noexcept
{
    if (bytes > medium_max) {
        const std::size_t n = run_pages_for(bytes);
        std::uint32_t committed = 0;
        PageHeader *pg = take_run(n, page_header + bytes, id, &committed, gap);
        if (pg == nullptr)
            return nullptr;
        /* (the header's bytes are zero already, and so is the cell) */
        init_page(pg, detail::PageKind::run, 0, n, swept);
        pg->used = committed;  /* (a run: how far it is committed, for its release) */
        /* the pages after the first hold no header: a pointer into them is no object's */
        for (std::size_t i = 1; i < n; ++i)
            side_entry((reinterpret_cast<std::uintptr_t>(pg) - detail::space_base.load(std::memory_order_relaxed)) / page_size + i)
                .store(static_cast<std::uint16_t>(id | detail::cont_bit), std::memory_order_release);
        return reinterpret_cast<char *>(pg) + page_header;
    }
    const std::size_t k = medium_class(bytes);
    const std::size_t cell = medium_cell(k);
    detail::BlockClass &c = blocks[k];
    void *p;
    if (c.free != nullptr) {
        p = c.free;
        c.free = *static_cast<void **>(p);
    } else if (static_cast<std::size_t>(c.limit - c.cursor) >= cell) {
        p = c.cursor;
        c.cursor += cell;
    } else {
        PageHeader *pg = take_page(id);
        if (pg == nullptr)
            return nullptr;
        init_page(pg, detail::PageKind::block, cell, 1, swept);
        pages.push_back(pg);
        p = reinterpret_cast<char *>(pg) + page_header;
        c.cursor = static_cast<char *>(p) + cell;
        c.limit = static_cast<char *>(p) + pg->cells * cell;
    }
    detail::page_of(p)->used += 1;
    clear_around(p, bytes, gap);
    return p;
}

/* A run about to go back to the range has no promotion bits any more: its owner's
 * record forgets it (shared.inc). */
void forget_bits(PageHeader *pg) noexcept;

/* A large object's cell back: a run to the range, a medium cell to its class
 * (*emptied counts the pages whose last taken cell this was). */
void give_block(detail::BlockClass *blocks, void *p, std::size_t bytes, std::uint32_t *emptied = nullptr) noexcept
{
    PageHeader *pg = detail::page_of(p);
    if (bytes > medium_max) {
        if (pg->bits.load(std::memory_order_acquire) != nullptr) [[unlikely]]
            forget_bits(pg);
        release_pages(pg, pg->run_pages, true, pg->used);
        return;
    }
    /* (a medium cell comes here from the spares: its bytes were filled as it became one) */
    detail::BlockClass &c = blocks[medium_class(bytes)];
    *static_cast<void **>(p) = c.free;
    c.free = p;
    pg->used -= 1;
    if (pg->used == 0 && emptied != nullptr)
        *emptied += 1;
}

/* The pages of medium cells with no cell taken go back to the range: their
 * cells out of their classes' free lists, one pass over each list. (A page
 * with bits stays: its owner record still names it.) */
void release_empty_blocks(detail::BlockClass *blocks, std::vector<PageHeader *> &pages, std::uint32_t *emptied) noexcept
{
    if (*emptied == 0)
        return;
    *emptied = 0;
    const auto empty = [](const PageHeader *pg) noexcept {
        return pg->used == 0 && pg->bits.load(std::memory_order_acquire) == nullptr;
    };
    bool any = false;
    for (const PageHeader *pg : pages)
        any = any || empty(pg);
    if (!any)
        return;
    for (std::size_t k = 0; k < medium_classes; ++k) {
        detail::BlockClass &c = blocks[k];
        void **link = &c.free;
        while (*link != nullptr) {
            void *cell = *link;
            if (empty(detail::page_of(cell)))
                *link = *static_cast<void **>(cell);
            else
                link = static_cast<void **>(cell);
        }
        if (c.limit != nullptr && empty(detail::page_of(c.limit - 1)))
            c.cursor = c.limit = nullptr;
    }
    std::size_t kept = 0;
    for (PageHeader *pg : pages) {
        if (empty(pg))
            release_pages(pg, 1, false);
        else
            pages[kept++] = pg;
    }
    pages.resize(kept);
}

/* A freed cell's bytes (or those after its free-list link) filled with
 * freed_byte, under SNAKEHEAD_GC_POISON. Allocation zeroes what it hands out,
 * so nothing else changes: a stale header read through a freed cell names the
 * free list or the pattern, never the dead object's type. Under
 * AddressSanitizer the bytes are unpoisoned first: once freed they are the
 * collector's again, whatever a user poisoned in them while the object died
 * (the contract in gc.hpp, rule 5; a test runtime buries a finalized object's payload). */
#if SNAKEHEAD_GC_POISON
constexpr unsigned char freed_byte = 0xdb;
void fill_freed(void *p, std::size_t size) noexcept
{
    unpoison(p, size);
    std::memset(p, freed_byte, size);
}

/* A whole page (or run) filled as it goes back to the range: its cells, or a
 * run's object as far as the run is committed. */
void fill_freed_page(PageHeader *pg) noexcept
{
    std::size_t end = page_size;
    if (pg->kind == detail::PageKind::run)
        end = pg->used != 0 ? std::size_t{pg->used} * os_page : std::size_t{pg->run_pages} * page_size;
    fill_freed(reinterpret_cast<char *>(pg) + page_header, end - page_header);
}
#else
void fill_freed(void *, std::size_t) noexcept {}
#endif

/* -- spare large objects ----------------------------------------------------------- */

/* The least cap of the spares. */
constexpr std::uint64_t spare_floor = std::uint64_t{1} << 20;
/* What counts as live when less is, for a mark's due and its room. */
constexpr std::uint64_t mark_floor = std::uint64_t{1} << 20;

/* A mark is due once this many times what is live was allocated (more in a small heap: below): 2, or what SNAKEHEAD_GC_PACE says (0.25 to 16; 1 is the
 * pace of 0.3, with less memory and more marks). */
struct Pace {
    double times = 2.0;
    bool given = false;   /* by the environment */
};
const Pace &pace() noexcept
{
    static const Pace p = [] {
        const char *text = std::getenv("SNAKEHEAD_GC_PACE");
        if (text == nullptr || *text == '\0')
            return Pace{};
        char *end = nullptr;
        const double given = std::strtod(text, &end);
        return *end == '\0' && given >= 0.25 && given <= 16.0 ? Pace{given, true} : Pace{};
    }();
    return p;
}
/* While little is live a mark waits longer, for this many times it, but for no more than settings.small_heap_wait bytes: the marks of
 * a small heap are what a program that allocates much spends its time on, and the memory this costs has a bound. */
constexpr double small_heap_pace = 8.0;
constexpr double small_heap_floor = 8.0 * (1 << 20);   /* (what so small a heap keeps is mostly in the processor's cache still) */

/* A freed large object's entry out of the table, its node kept for the next one; the entry after it. */
std::map<std::uintptr_t, Large>::iterator drop_node(Records &r, std::map<std::uintptr_t, Large>::iterator it) noexcept
{
    if (r.spare_nodes.size() >= 1024)
        return r.larges.erase(it);
    r.spare_nodes.push_back(r.larges.extract(it++));
    return it;
}

/* A spare of `bytes` bytes, zeroed (null: none). */
void *take_spare(Records &r, std::size_t bytes, Gap gap) noexcept
{
    auto it = r.spares.find(bytes);
    if (it == r.spares.end())
        return nullptr;
    void *p = it->second.back();
    it->second.pop_back();
    if (it->second.empty())
        r.spares.erase(it);
    r.reusable_bytes -= bytes;
    unpoison(p, bytes);
    clear_around(p, bytes, gap);
    return p;
}

/* A freed large object: a spare while they stay under their cap, else stale
 * (back to the system a few per slice, never many in one go). */
void give_spare(Records &r, void *p, std::size_t bytes) noexcept
{
    fill_freed(p, bytes);
    poison(p, bytes);
    if (r.reusable_bytes + bytes <= r.spare_cap) {
        r.spares[bytes].push_back(p);
        r.reusable_bytes += bytes;
    } else {
        r.stale.push_back({p, bytes});
        r.stale_bytes += bytes;
    }
}

/* -- the barrier's log --------------------------------------------------------------
 *
 * While a mark is under way the write barrier and adopt() do not mark: they
 * append the object to the heap's log (detail::log_store(), inline: a few
 * instructions, so that the stores around it still overlap their cache
 * misses), which costs the store no read of the object's page. The collector marks the entries in its
 * own steps, a batch at a time with the pages' headers prefetched: before the
 * grey objects in each step, and all that are left at the mark's end, so no
 * mark ends and nothing is swept with an entry unmarked. The insertion
 * barrier's invariant (a black object refers to no white one) is thus restored
 * one step late, which is sound because only a mark's end reads it: between
 * steps nothing is freed (a sweep and a mark are never under way together), so
 * an entry's object is still there when the collector comes to it. */

/* The collector's own tracer for h: it marks (a tracer made outside the
 * collector is the barrier's, and logs). */
Tracer marker(Heap &h) noexcept
{
    return Tracer(h, Tracer::Mode::mark, nullptr);
}

/* n entries marked: 64 at a time, their page headers prefetched (the first
 * line, for the cell size), then the words of the two bitmaps. */
void mark_entries(Heap &h, Tracer &t, Object *const *e, std::size_t n) noexcept
{
    constexpr std::size_t batch_max = 64;
    const std::uint16_t id = h.state.id;
    for (std::size_t at = 0; at < n; at += batch_max) {
        Object *const *b = e + at;
        const std::size_t batch = n - at < batch_max ? n - at : batch_max;
        for (std::size_t k = 0; k < batch; ++k)
            SNAKEHEAD_GC_PREFETCH(detail::page_of(b[k]));
        for (std::size_t k = 0; k < batch; ++k) {
            if (detail::entry_of(b[k]) != id)
                continue;  /* not a page of this heap alone: mark() sorts it out */
            const auto a = reinterpret_cast<std::uintptr_t>(b[k]);
            const PageHeader *pg = detail::page_of(b[k]);
            if (a < reinterpret_cast<std::uintptr_t>(pg) + page_header || pg->cell == 0)
                continue;
            const std::size_t w =
                (detail::cell_index(pg, a - reinterpret_cast<std::uintptr_t>(pg) - page_header) >> 6) & (bitmap_words - 1);
            SNAKEHEAD_GC_PREFETCH(&pg->alloc[w]);
            SNAKEHEAD_GC_PREFETCH(&pg->mark[w]);
        }
        for (std::size_t k = 0; k < batch; ++k)
            t.mark(b[k]);
    }
}

/* The inline append (gc.hpp) writes through State::log_cursor and does not
 * count: log_sync() gives the top chunk its count before the collector reads
 * the log, log_point() sets the cursor again after the collector changed it.
 * The log's top chunk is never empty between two calls of the collector.
 * A closed log (close_log()) has no cursor: its counts are in step, and the
 * inline append finds cursor == limit and calls log_slow(). */
void log_sync(Heap &h, Records &r) noexcept
{
    if (r.log.top != nullptr && !r.log_closed)
        r.log.top->count = static_cast<std::size_t>(h.state.log_cursor - r.log.top->items);
}

void log_point(Heap &h, Records &r) noexcept
{
    Chunk *c = r.log_closed ? nullptr : r.log.top;
    h.state.log_cursor = c != nullptr ? c->items + c->count : nullptr;
    h.state.log_limit = c != nullptr ? c->items + chunk_items : nullptr;
}

/* The log's entries marked, the newest first: at most `budget` of them (-1:
 * all). Returns how many. */
std::uint64_t drain_log(Heap &h, Records &r, Tracer &t, std::int64_t budget) noexcept
{
    std::uint64_t n = 0;
    if (r.log.empty())
        return 0;
    log_sync(h, r);
    while (!r.log.empty() && budget != 0) {
        Chunk *c = r.log.top;
        std::size_t take = c->count;
        if (budget > 0 && take > static_cast<std::uint64_t>(budget))
            take = static_cast<std::size_t>(budget);
        mark_entries(h, t, c->items + (c->count - take), take);
        c->count -= take;
        if (c->count == 0)
            r.log.drop();
        n += take;
        if (budget > 0)
            budget -= static_cast<std::int64_t>(take);
    }
    log_point(h, r);
    r.log_stats.marked += n;
    return n;
}

/* Room for one more entry in the log's top chunk (whose count is in step:
 * log_sync()). At the log's limit (Settings::log_entries), or with no memory
 * for another chunk, the newest chunk's entries are marked here, inside the
 * store, as the barrier did before there was a log, and the chunk is used
 * again: a store rate the collector's steps do not keep up with costs the
 * stores time, not the heap memory without bound. False: there is no chunk at
 * all (no memory for the first). */
bool log_room(Heap &h, Records &r) noexcept
{
    const std::size_t most = (static_cast<std::size_t>(r.settings.log_entries) + chunk_items - 1) / chunk_items;
    if (r.log.chunks < (most > 0 ? most : 1) && r.log.grow())
        return true;
    if (r.log.top == nullptr)
        return false;
    Tracer t = marker(h);
    mark_entries(h, t, r.log.top->items, r.log.top->count);
    r.log_stats.marked_in_store += r.log.top->count;
    r.log_stats.overflows += 1;
    r.log.top->count = 0;
    return true;
}

/* The most laps (log_lap()) of one mark before its log is closed. */
constexpr std::uint32_t log_laps_max = 8;

/* The log closed for the rest of this mark: a store marks what it stores at
 * once, as the barrier did before there was a log, and the log takes no new
 * entry, so what is left of it is finite work and the mark ends. */
void close_log(Heap &h, Records &r) noexcept
{
    log_sync(h, r);
    r.log_closed = true;
    r.log_stats.closed += 1;
    log_point(h, r);
}

/* A step or a box of a mark ends, having marked `logged` entries of the log
 * and traced `traced` grey objects (a part of one counts).
 *
 * What keeps a mark from ending is grey objects left untraced, or entries
 * left in the log. The stores of the program refill the log between the
 * collector's calls, as much as they like; so the log must never be what a
 * mark's end waits on for good, whatever the sizes of the boxes, the slices
 * and the budgets. The rule, which does not depend on them:
 *
 *   Of any two steps or boxes in a row that mark entries of the log, one
 *   traces a grey object, or a lap is counted. Past log_laps_max laps in
 *   one mark, its log is closed.
 *
 * (Emptying the log is not progress: the stores fill it again. A call that
 * marks no entry found the log empty, or had no time at all.) A call that
 * traces takes from the grey objects, which only an object's first mark adds
 * to: as many as the heap has objects. With the log empty and nothing grey a
 * call ends the mark. A closed log takes no entry: the stores mark for
 * themselves, as before there was a log, what is left of the log is finite,
 * and the mark ends as marks did then. So a mark whose calls have time ends:
 * its calls trace, or find the log empty and end it, or count laps, and
 * there are log_laps_max of those.
 *
 * The turns (Records::log_turn, carried from call to call) keep laps from
 * being counted while the collector keeps up: they are not what the rule
 * rests on. */
void log_lap(Heap &h, Records &r, std::uint64_t logged, std::uint64_t traced) noexcept
{
    if (!h.state.marking || r.log_closed)
        return;
    if (traced != 0) {
        r.log_idle = false;
        return;
    }
    if (logged == 0)
        return;
    if (!r.log_idle) {
        r.log_idle = true;
        return;
    }
    if (++r.log_laps > log_laps_max)
        close_log(h, r);
}

#if defined(SNAKEHEAD_GC_GENERATIONAL)
/* The holders that the buffer has, noted for the next cycle: the old ones alone, and one stored into again and again in turn with
 * few others once. (A loop may store and make nothing: what is noted is bounded by the old objects, not by the stores.) An object
 * with no mark is young; or the mark under way will come to it, and notes it then if it refers to an object made since. */
void note_stores(Heap &h, Records &r, detail::State &s) noexcept
{
    detail::Generations &g = r.gen;
    g.noted += static_cast<std::uint64_t>(s.stored_cursor - s.stored_base);
    constexpr std::size_t places = 1024;
    const void *seen[places] = {};
    for (const void **at = s.stored_base; at != s.stored_cursor; ++at) {
        const void *&last = seen[(reinterpret_cast<std::uintptr_t>(*at) >> 3) * 0x9e3779b97f4a7c15ULL >> 54];
        if (last == *at)
            continue;
        last = *at;
        if (detail::entry_of(*at) != h.state.id)
            continue;  /* (in a frame, or static: a root) */
        const Cell c = cell_of(*at);
        if (c.index < c.page->cells && (c.page->mark[c.word()] & c.bit()) != 0)
            g.stored.push_back(*at);
    }
    s.stored_cursor = s.stored_base;
    if (g.stored.size() > g.stored_most) {
        std::sort(g.stored.begin(), g.stored.end());
        g.stored.erase(std::unique(g.stored.begin(), g.stored.end()), g.stored.end());
        g.stored_most = std::max(std::size_t{1} << 17, 2 * g.stored.size());
    }
}
#endif

}  // namespace

void detail::fail_chunks(std::uint32_t n) noexcept
{
    g_fail_chunks.store(n, std::memory_order_relaxed);
}

void detail::stored_slow([[maybe_unused]] State &s, [[maybe_unused]] const void *holder) noexcept
{
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    constexpr std::size_t room = 8192;
    if (s.stored_base == nullptr) {
        auto **p = static_cast<const void **>(std::malloc((room + 1) * sizeof(void *)));
        if (p == nullptr)
            std::abort();
        p[0] = nullptr;   /* (what stands before the first) */
        s.stored_base = p + 1;
        s.stored_limit = s.stored_base + room;
    } else if (Records &r = records(*detail::current); r.gen.on) {
        note_stores(*detail::current, r, s);
    }
    s.stored_cursor = s.stored_base;
    *s.stored_cursor++ = holder;
#endif
}

#if defined(SNAKEHEAD_DEBUG) || defined(SNAKEHEAD_GC_STRESS)
void detail::mark_not_counted() noexcept
{
    snakehead::detail::write_whole(true, "fatal error: a heap marks and is not among those that do (snakehead::gc::detail::heaps_marking)\n");
    std::abort();
}
#endif

void detail::shade_now(const Object *o) noexcept
{
    Heap &h = *current;
    if (h.state.marking)
        log_store(h, o);
}

void detail::log_slow(Heap &h, const Object *o) noexcept
{
    if (o == nullptr)
        return;
    Records &r = *h.records;  /* (a heap that marks has its records) */
    if (r.log_closed) [[unlikely]] {
        r.log_stats.marked_in_store += 1;
        marker(h).mark(o);
        return;
    }
    log_sync(h, r);
    /* (the inline path's test, for a chunk that is full) */
    if (r.log.top != nullptr && r.log.top->items[r.log.top->count - 1] == o)
        return;
    if (!log_room(h, r)) [[unlikely]] {
        r.log_stats.marked_in_store += 1;
        marker(h).mark(o);
        return;
    }
    r.log.top->items[r.log.top->count++] = const_cast<Object *>(o);
    log_point(h, r);
}

}  // namespace snakehead::gc

#include "shared.inc"

namespace snakehead::gc {

namespace {

/* A heap's records, at its first use: with them its id in the side table and
 * its owner record. */
#if defined(SNAKEHEAD_GC_GENERATIONAL)
void open_generations(Heap &h) noexcept;
#endif
Records &make_records(Heap &h) noexcept
{
    h.records = new Records;
    /* (above what is there when a mark starts, at any pace) */
    h.records->settings.heap_limit = std::max(h.records->settings.heap_limit, pace().times + 2.0);
    h.state.id = take_id();
    open_owner(h);
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    open_generations(h);
#endif
    return *h.records;
}

/* -- runs of free cells -----------------------------------------------------------
 *
 * The sweep of a page of small cells writes its bitmaps alone and lists the page if it has
 * free cells. Allocation takes from it runs of cells next to each other: their bits in the
 * bitmap are set and their bytes counted as the run is taken, so the common allocation is an
 * addition to the cursor and nothing else.
 * Cells from the cursor to the limit thus have their bits set and hold no object: no exact
 * reference is to one, and what follows a word of no known kind asks unused(). Runs shorter
 * than run_least go to the class's free list. A cell in that list has its bit clear until it is
 * taken; runs are looked for only when it is empty, so no cell is in both. */
constexpr std::size_t run_least = 4;

/* n bits from `at` on set. */
void set_cells(std::uint64_t *map, std::size_t at, std::size_t n) noexcept
{
    while (n != 0) {
        const std::size_t b = at & 63, some = std::min<std::size_t>(64 - b, n);
        map[at >> 6] |= (some == 64 ? ~std::uint64_t{0} : (std::uint64_t{1} << some) - 1) << b;
        at += some;
        n -= some;
    }
}

/* The first cell from `at` on whose bit is `taken`, or `end`. */
std::size_t find_cell(const std::uint64_t *map, std::size_t at, std::size_t end, bool taken) noexcept
{
    while (at < end) {
        const std::uint64_t w = (taken ? map[at >> 6] : ~map[at >> 6]) >> (at & 63);
        if (w != 0)
            return std::min(end, at + static_cast<std::size_t>(std::countr_zero(w)));
        at = (at | 63) + 1;
    }
    return end;
}

void list_page(Records &r, PageHeader *pg) noexcept
{
    if (pg->listed)
        return;
    pg->listed = 1;
    r.partial_pages[pg->cell / alignment - 1].push_back(pg);
}

#if defined(SNAKEHEAD_GC_GENERATIONAL)
using detail::Generations;
constexpr std::uint8_t made_before = 1, made_since = 2;  /* PageHeader::handed of a page with young cells: since the mark under way began */
void note_page(Records &r, PageHeader *pg) noexcept
{
    Generations &g = r.gen;
    if (g.on && pg->handed == 0) {
        pg->handed = g.phase == Generations::Phase::marking ? made_since : made_before;
        g.young.push_back(pg);
    }
}
/* Cells from `from` to `to` of pg are given to allocation. */
void note_taken(Records &r, PageHeader *pg, char *from, char *to) noexcept
{
    Generations &g = r.gen;
    note_page(r, pg);
    if (g.on && g.phase == Generations::Phase::marking)
        g.runs.push_back({from, to, pg->cell});
}
bool made_since_mark(const Records &r, const PageHeader *pg) noexcept
{
    return pg->handed == made_since && r.gen.on && !r.gen.verifying;
}
#endif

/* Room for class k: a run, or cells in its free list. False: no page has a free cell. */
bool next_run(Heap &h, Records &r, std::size_t k) noexcept
{
    detail::SizeClass &c = h.state.classes[k];
    auto &at = r.runs_at[k];
    for (;;) {
        PageHeader *pg = at.page;
        if (pg != nullptr) {
            char *cells = reinterpret_cast<char *>(pg) + page_header;
            void **tail = &c.free;
            bool found = false;
            while (at.next < pg->cells) {
                const std::size_t from = find_cell(pg->alloc, at.next, pg->cells, false);
                const std::size_t to = find_cell(pg->alloc, from, std::min<std::size_t>(pg->cells, from + std::max(run_least, detail::run_most / pg->cell)), true);
                at.next = to;
                if (from == to)
                    break;
                found = true;
                if (to - from >= run_least) {
                    c.cursor = cells + from * pg->cell;
                    c.limit = cells + to * pg->cell;
                    set_cells(pg->alloc, from, to - from);
                    detail::count_allocated(h, (to - from) * pg->cell);
#if defined(SNAKEHEAD_GC_GENERATIONAL)
                    note_taken(r, pg, c.cursor, c.limit);
#endif
                    /* (the sweep under way has still to come to it) */
                    if (h.state.sweeping && pg->swept != r.sweep_number)
                        set_cells(pg->mark, from, to - from);
                    break;
                }
                for (std::size_t i = from; i < to; ++i) {
                    void *cell = cells + i * pg->cell;
                    *static_cast<void **>(cell) = nullptr;
                    *tail = cell;
                    tail = static_cast<void **>(cell);
                }
            }
            if (found) {
#if defined(SNAKEHEAD_GC_GENERATIONAL)
                note_page(r, pg);
#endif
                return true;
            }
        }
        auto &pages = r.partial_pages[k];
#if defined(SNAKEHEAD_GC_GENERATIONAL)
        if (auto &sparse = r.gen.sparse[k]; r.gen.moving && !sparse.empty()) {
            at = {sparse.back(), 0};
            at.page->listed = 0;
            sparse.pop_back();
            continue;
        }
        if (pages.empty() || r.gen.moving) {   /* (what has more old objects is for the copies) */
#else
        if (pages.empty()) {
#endif
            at = {};
            return false;
        }
        at = {pages.back(), 0};
        at.page->listed = 0;
        pages.pop_back();
    }
}

/* Whether a, in a cell of pg, is in one of a run that allocation has not come to: no object's. */
bool unused(const Heap &h, const PageHeader *pg, std::uintptr_t a) noexcept
{
    if (pg->kind != detail::PageKind::small)
        return false;
    const detail::SizeClass &c = h.state.classes[pg->cell / alignment - 1];
    return a >= reinterpret_cast<std::uintptr_t>(c.cursor) && a < reinterpret_cast<std::uintptr_t>(c.limit);
}

/* The rest of each class's run marked, for the sweep that starts to leave it. */
void keep_runs(Heap &h) noexcept
{
    for (const detail::SizeClass &c : h.state.classes)
        if (c.cursor != c.limit) {
            const Cell at = cell_of(c.cursor);
            set_cells(at.page->mark, at.index, static_cast<std::size_t>(c.limit - c.cursor) / at.page->cell);
        }
}

/* The rest of each class's run given up: its cells free in their pages, which are listed. */
void retire_runs(Heap &h, Records &r) noexcept
{
    for (std::size_t k = 0; k < size_classes; ++k) {
        detail::SizeClass &c = h.state.classes[k];
        if (c.cursor != c.limit) {
            const Cell at = cell_of(c.cursor);
            const std::size_t end = at.index + static_cast<std::size_t>(c.limit - c.cursor) / at.page->cell;
            for (std::size_t i = at.index; i < end; ++i)
                at.page->alloc[i >> 6] &= ~(std::uint64_t{1} << (i & 63));
            list_page(r, at.page);
        }
        c.cursor = c.limit = nullptr;
        if (PageHeader *pg = r.runs_at[k].page; pg != nullptr && r.runs_at[k].next < pg->cells)
            list_page(r, pg);
        r.runs_at[k] = {};
    }
}

/* A page with no promoted object: its dead cells free in the bitmap, none of them touched. */
void sweep_bits(Heap &h, Records &r, PageHeader *pg) noexcept
{
    std::uint64_t taken = 0;
    for (std::size_t w = 0; w < bitmap_words; ++w) {
        const std::uint64_t live = pg->alloc[w] & pg->mark[w];
#if SNAKEHEAD_GC_POISON || defined(SNAKEHEAD_GC_ASAN)
        for (std::uint64_t dead = pg->alloc[w] & ~live; dead != 0; dead &= dead - 1) {
            char *cell = reinterpret_cast<char *>(pg) + page_header +
                         (w * 64 + static_cast<std::size_t>(std::countr_zero(dead))) * pg->cell;
            unpoison(cell, pg->cell);
            fill_freed(cell, pg->cell);
        }
#endif
        pg->alloc[w] = live;
        pg->shifted[w] &= live;
        pg->mark[w] = 0;
        taken += static_cast<std::uint64_t>(std::popcount(live));
    }
    pg->swept = r.sweep_number;
    const std::size_t k = pg->cell / alignment - 1;
    const detail::SizeClass &c = h.state.classes[k];
    /* (an empty page serves another class only where no free list and no run has a cell of it) */
    const bool vacant = taken == 0 && c.free == nullptr && r.runs_at[k].page != pg;
    if (vacant && pg->listed == 0) {
        pg->listed = 2;
        r.vacant.push_back(pg);
    } else if (vacant && pg->listed == 1) {
        pg->listed = 4;
        r.emptied += 1;
    } else if (taken < pg->cells)
        list_page(r, pg);
    if (c.cursor != c.limit && detail::page_of(c.cursor) == pg)
        taken -= static_cast<std::uint64_t>(c.limit - c.cursor) / pg->cell;
    r.sweep_objects += taken;
    r.sweep_bytes += taken * pg->cell;
}

}  // namespace

namespace detail {

Status allocate_large(Heap &h, std::size_t bytes, std::size_t from, std::size_t size, void **out) noexcept
{
    Records &r = records(h);
    if (h.state.id == 0) [[unlikely]]
        return Status::out_of_memory;
    void *p = take_spare(r, bytes, {from, size});
    if (p == nullptr)
        p = take_block(h.state.id, r.blocks, r.block_pages, bytes, r.sweep_number, {from, size});
    if (p == nullptr)
        return Status::out_of_memory;
    const Cell c = cell_of(p);
    c.page->alloc[c.word()] |= c.bit();
    owner(h.state.id).content.store(true, std::memory_order_relaxed);
    h.state.made += 1;
    if (r.spare_nodes.empty()) {
        r.larges[reinterpret_cast<std::uintptr_t>(p)] = Large{bytes, 0, r.sweep_number};
    } else {
        auto node = std::move(r.spare_nodes.back());
        r.spare_nodes.pop_back();
        node.key() = reinterpret_cast<std::uintptr_t>(p);
        node.mapped() = Large{bytes, 0, r.sweep_number};
        r.larges.insert(std::move(node));
    }
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    if (r.gen.on) {
        /* (one made while a mark is under way counts as reached by it: its header is there by the next step) */
        if (r.gen.phase == Generations::Phase::marking)
            r.gen.new_larges.push_back(static_cast<Object *>(p));
        else
            r.gen.young_larges.push_back(reinterpret_cast<std::uintptr_t>(p));
    }
#endif
    count_allocated(h, bytes);
    *out = p;
    return Status::ok;
}

Status allocate_slow(Heap &h, std::size_t bytes, void **out) noexcept
{
    Records &r = records(h);
    if (h.state.id == 0) [[unlikely]]
        return Status::out_of_memory;  /* (no id left: more heaps than the side table names) */
    if (bytes > small_max)
        return allocate_large(h, bytes, 0, 0, out);
    h.state.made += 1;
    const std::size_t k = class_of(bytes);
    const std::size_t cell = (k + 1) * alignment;
    SizeClass &c = h.state.classes[k];
    if (c.free == nullptr && !next_run(h, r, k)) {
        /* No page of the class has a free cell: a vacant page, else a new one, and the first run of it. */
        PageHeader *pg;
        if (!r.vacant.empty()) {
            pg = r.vacant.back();
            r.vacant.pop_back();
            /* (the sweep under way may have still to come to it, by its place among the heap's pages: next_run()) */
            init_page(pg, PageKind::small, cell, 1, pg->swept);
#if defined(SNAKEHEAD_GC_GENERATIONAL)
            if (r.gen.on)
                pg->swept = r.sweep_number;
#endif
        } else {
            pg = take_page(h.state.id);
            if (pg == nullptr)
                return Status::out_of_memory;
            init_page(pg, PageKind::small, cell, 1, r.sweep_number);
            r.pages.push_back(pg);
        }
        owner(h.state.id).content.store(true, std::memory_order_relaxed);
        r.runs_at[k] = {pg, 0};
        (void)next_run(h, r, k);
    }
    void *p = c.free;
    if (p != nullptr) {
        c.free = *static_cast<void **>(p);
        const Cell at = cell_of(p);
        at.page->alloc[at.word()] |= at.bit();
#if defined(SNAKEHEAD_GC_GENERATIONAL)
        note_taken(r, at.page, static_cast<char *>(p), static_cast<char *>(p) + cell);
#endif
        if (h.state.sweeping)
            taken_while_sweeping(h, at.page, at.index);
        count_allocated(h, cell);
    } else {
        p = c.cursor;
        c.cursor += cell;
    }
    std::memset(p, 0, bytes);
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
    if (offset != header_after_vtable)
        return Status::bad_layout;
    const auto a = reinterpret_cast<std::uintptr_t>(cell);
    PageHeader *pg = page_of(cell);  /* (a run's first page: the cell starts there) */
    if (pg->kind != PageKind::small) {
        auto &larges = records(h).larges;
        auto large = larges.find(a);
        if (large != larges.end()) {
            large->second.offset = offset;
            return Status::ok;
        }
    }
    const std::size_t i = cell_index(pg, a - reinterpret_cast<std::uintptr_t>(pg) - page_header);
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
    if (mode_ != Mode::mark) [[unlikely]] {
        /* the write barrier's tracer (one made outside the collector) */
        if (mode_ == Mode::barrier) {
            if (heap_->state.marking)
                detail::log_store(*heap_, o);
            return;
        }
        other(o);
        return;
    }
    const std::uint16_t entry = detail::entry_of(o);
    if (entry == detail::no_id)
        return;  /* null, or memory outside every heap */
    Heap &h = *heap_;
    /* anything but a page of this heap with no promoted object in it: the
     * shared space, a promoted object, another heap's (shared.inc) */
    if (entry != h.state.id) [[unlikely]] {
        if (!mark_elsewhere(h, o, entry))
            return;
    }
    const auto a = reinterpret_cast<std::uintptr_t>(o);
    const std::uintptr_t base = a & ~(page_size - 1);
    auto *pg = reinterpret_cast<PageHeader *>(base);
    if (a < base + page_header)
        return;
    const std::size_t i = detail::cell_index(pg, a - base - page_header);
    const std::uint64_t bit = std::uint64_t{1} << (i & 63);
    if (i >= pg->cells || (pg->alloc[i >> 6] & bit) == 0 || (pg->mark[i >> 6] & bit) != 0)
        return;
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    if (made_since_mark(*h.records, pg)) {
        h.records->gen.saw_new = true;
        return;
    }
#endif
    pg->mark[i >> 6] |= bit;
    /* one push for both small and large (with two, clang 21 inlined one and
     * called the other out of line: about 20 ns more a store in the barrier's
     * slow path) */
    h.records->grey.push(const_cast<Object *>(o));
}

void Tracer::mark_as(const Object *o, const Type *t) noexcept
{
    if (mode_ == Mode::mark) [[likely]] {
        const std::uint16_t entry = detail::entry_of(o), id = entry & id_mask;
        /* no page's, a tombstone, or inside a run, whose later pages have no header */
        if (id == detail::no_id || id == detail::tomb_id || (entry & detail::cont_bit) != 0)
            return;
        /* another heap's page: only a promoted object is of any concern here, and that to the shared cycle's mark
         * alone. Nothing of the page is read otherwise: its heap may give it back to the system meanwhile, which it does not
         * with a page that ever held a promoted object; nor does the shared sweep while the cycle marks. */
        if (id != heap_->state.id && ((id != detail::shared_id && (entry & detail::mixed_bit) == 0) ||
                                      !detail::shared_marking.load(std::memory_order_acquire)))
            return;
        const auto a = reinterpret_cast<std::uintptr_t>(o);
        const std::uintptr_t cells = (a & ~(page_size - 1)) + page_header;
        if (a < cells)
            return;
        const Cell c = cell_of(o);
        if (c.index >= c.page->cells || a != cells + c.index * c.page->cell)
            return;
        /* (another heap's bits are for its own thread to read) */
        if (id == heap_->state.id && (c.page->alloc[c.word()] & c.bit()) == 0)
            return;
        if (id == heap_->state.id && unused(*heap_, c.page, a))
            return;
        if (o->type != t)
            return;
    }
    mark(o);
}

#if defined(SNAKEHEAD_GC_CONSERVATIVE)
/* -- words of no known kind (conservative.hpp) -- */
namespace conservative {
namespace {

/* A word of the C stack, the space between two variables included. (Under AddressSanitizer, whose stack is then the
 * thread's own, with the locals in it: as mini.cpp.) */
#if defined(__clang__) || defined(__GNUC__)
__attribute__((noinline, no_sanitize("address")))
#endif
std::uintptr_t word_at(std::uintptr_t a) noexcept { return *reinterpret_cast<const std::uintptr_t *>(a); }

/* The taken cell of h that a, an address of any alignment, is in: the object's header and the cell's
 * end; null: none. */
struct Taken {
    Object *object = nullptr;
    std::uintptr_t end = 0;
};
Taken taken_at(Heap &h, std::uintptr_t a) noexcept
{
    const std::uint16_t entry = detail::entry_of(reinterpret_cast<const void *>(a));
    if ((entry & id_mask) != h.state.id || h.state.id < detail::first_heap_id)
        return {};
    /* a page of small cells, which has a header: no large object is in it, so the map of them is not asked */
    const std::uintptr_t base = a & ~(page_size - 1);
    const auto *pg = reinterpret_cast<const PageHeader *>(base);
    if ((entry & detail::cont_bit) == 0 && pg->kind == detail::PageKind::small) [[likely]] {
        if (a < base + page_header)
            return {};
        const std::size_t i = detail::cell_index(pg, a - base - page_header);
        if (i >= pg->cells || (pg->alloc[i >> 6] >> (i & 63) & 1) == 0 || unused(h, pg, a))
            return {};
        const std::uintptr_t cell = base + page_header + i * pg->cell;
        const bool shifted = (pg->shifted[i >> 6] >> (i & 63) & 1) != 0;
        return {reinterpret_cast<Object *>(cell + (shifted ? header_after_vtable : 0)), cell + pg->cell};
    }
    /* else a large object's, or none's: a freed run's page waits as a spare or a stale one and is this heap's still */
    const Records &r = *h.records;
    if (auto it = r.larges.upper_bound(a); it != r.larges.begin()) {
        --it;
        if (a - it->first < it->second.size)
            return {reinterpret_cast<Object *>(it->first + it->second.offset), it->first + it->second.size};
    }
    return {};
}

}  // namespace

bool is_object(const void *p) noexcept
{
    const auto a = reinterpret_cast<std::uintptr_t>(p);
    const Object *const o = taken_at(*detail::current, a).object;
    /* (a T* of a type with a vtable points before the header) */
    return o != nullptr && (o == p || reinterpret_cast<std::uintptr_t>(o) - header_after_vtable == a);
}

const Object *object_of(std::uintptr_t word) noexcept
{
    /* an object's address, or one's plus 1 (a big int's word) */
    const std::uintptr_t a = (word & 3) == 1 ? word - 1 : word;
    if ((a & 7) != 0)
        return nullptr;
    const auto o = reinterpret_cast<std::uintptr_t>(taken_at(*detail::current, a).object);
    /* (as is_object) */
    return o != 0 && (o == a || o - header_after_vtable == a) ? reinterpret_cast<const Object *>(o) : nullptr;
}

const Object *holder_of(std::uintptr_t a) noexcept { return static_cast<const Object *>(taken_at(*detail::current, a).object); }

void mark_range(Tracer &t, const void *lo, const void *hi, const Type *block) noexcept
{
    Heap &h = *detail::current;
    const auto one = [&](std::uintptr_t a) {
        const Taken k = taken_at(h, a);
        if (k.object == nullptr || k.object->type == nullptr)   /* (a cell just taken) */
            return;
        t.mark(k.object);
        if (k.object->type == block && k.object != lo)   /* (a container's elements: its owner traces them, which may be gone) */
            for (const std::uintptr_t *w = reinterpret_cast<const std::uintptr_t *>(k.object) + 1; reinterpret_cast<std::uintptr_t>(w + 1) <= k.end; w++)
                if (const Object *const o = object_of(*w); o != nullptr)
                    t.mark(o);
    };
    std::uintptr_t before = 0;
    for (auto a = (reinterpret_cast<std::uintptr_t>(lo) + sizeof(void *) - 1) & ~std::uintptr_t{sizeof(void *) - 1};
         a + sizeof(void *) <= reinterpret_cast<std::uintptr_t>(hi); a += sizeof(void *)) {
        const std::uintptr_t w = word_at(a);
        if (w == before)
            continue;
        before = w;
        if ((detail::entry_of(reinterpret_cast<const void *>(w)) & id_mask) != h.state.id)
            continue;
        one(w);
        one(w - 1);   /* (one past an object's end is an address of it) */
    }
}

}  // namespace conservative
#endif

#if defined(SNAKEHEAD_GC_GENERATIONAL)
void keep_still(const void *p) noexcept
{
    Heap &h = *detail::current;
    if (h.records == nullptr || !h.records->gen.moving || !contains(h, p))
        return;
    auto &still = h.records->gen.still;
    if (still.empty() || still.back() != reinterpret_cast<std::uintptr_t>(p))
        still.push_back(reinterpret_cast<std::uintptr_t>(p));
}
#endif

bool contains(Heap &h, const void *p) noexcept
{
    /* the side table names the heap of every page, the pages of a run included */
    const std::uint16_t id = detail::entry_of(p) & id_mask;
    return id >= detail::first_heap_id && id == h.state.id;
}

namespace {

/* release() of a large object: its cell straight back to the blocks (a medium cell to its
 * class's free list, which the next large object of that class takes; a run's pages to the
 * range), not to the spares, which only a sweep trims: a program that never collects
 * would keep every one past their cap. Not a promoted page's (the caller tested). */
void release_large(Heap &h, const void *p) noexcept
{
    Records &r = records(h);
    const auto a = reinterpret_cast<std::uintptr_t>(p);
    auto it = r.larges.upper_bound(a);
    if (it == r.larges.begin())
        return;
    --it;
    const std::size_t size = it->second.size;
    if (a >= it->first + size) [[unlikely]]
        return;
    void *cell = reinterpret_cast<void *>(it->first);
    const Cell c = cell_of(cell);
    if ((c.page->alloc[c.word()] & c.bit()) == 0) [[unlikely]]
        return;
    /* its identity number goes with it, as a small cell's (release) */
    if (!r.ids.empty()) [[unlikely]] {
        r.ids.erase(reinterpret_cast<std::uintptr_t>(cell));
        r.ids.erase(reinterpret_cast<std::uintptr_t>(cell) + header_after_vtable);
    }
    c.page->alloc[c.word()] &= ~c.bit();
    c.page->mark[c.word()] &= ~c.bit();
    drop_node(r, it);
    fill_freed(cell, size);
    give_block(r.blocks, cell, size, &r.empty_blocks);
    r.sealed = false;
    detail::State &s = h.state;
    const std::uint64_t floor = std::max(r.allocated_at_step, r.allocated_at_cycle);
    const std::uint64_t n = detail::allocated(s);
    detail::set_allocated(s, n - floor > size ? n - size : floor);
}

}  // namespace

void release(const void *p) noexcept
{
    Heap &h = *detail::current;
    detail::State &s = h.state;
    if (s.marking || s.sweeping || !contains(h, p))
        return;
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    if (records(h).gen.phase != detail::Generations::Phase::idle)
        return;
#endif
    PageHeader *pg = detail::page_of(p);
    if (bits_of(pg) != nullptr)
        return;
    if (pg->kind != detail::PageKind::small) {
        release_large(h, p);
        return;
    }
    const Cell c = cell_of(p);
    if ((pg->alloc[c.word()] & c.bit()) == 0) [[unlikely]]
        return;
    Records &r = records(h);
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    /* (a page that waits with free cells for allocation would be among the young as well: the next cycle would sweep it with the runs
     * that allocation takes there meanwhile. A whole cycle frees the object) */
    if (r.gen.on && pg->handed == 0 && pg->listed != 0)
        return;
#endif
    char *cell = reinterpret_cast<char *>(pg) + page_header + c.index * pg->cell;
    /* an identity number of the object goes with it (its header at the cell's start, or after
     * a vtable pointer), so that the next object made in the cell is not given it */
    if (!r.ids.empty()) [[unlikely]] {
        r.ids.erase(reinterpret_cast<std::uintptr_t>(cell));
        r.ids.erase(reinterpret_cast<std::uintptr_t>(cell + header_after_vtable));
    }
    pg->mark[c.word()] &= ~c.bit();
    pg->shifted[c.word()] &= ~c.bit();
    r.sealed = false;
    detail::SizeClass &k = s.classes[pg->cell / alignment - 1];
    if (k.cursor == cell + pg->cell) {
        /* the last object made: the run begins with its cell again (whose bit stays set and whose bytes stay counted, as the
         * rest of a run's) */
        k.cursor = cell;
        fill_freed(cell, pg->cell);
        return;
    }
    pg->alloc[c.word()] &= ~c.bit();
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    if (r.gen.on && pg->handed == 0) {   /* (swept with the young ones, as what is made there next is) */
        pg->handed = made_before;
        r.gen.young.push_back(pg);
    }
#endif
    *reinterpret_cast<void **>(cell) = k.free;
    k.free = cell;
    fill_freed(cell + sizeof(void *), pg->cell - sizeof(void *));
    /* the pacing count goes back, never below what the last step or mark's end recorded */
    const std::uint64_t floor = std::max(r.allocated_at_step, r.allocated_at_cycle);
    const std::uint64_t n = detail::allocated(s);
    detail::set_allocated(s, n - floor > pg->cell ? n - pg->cell : floor);
}

namespace {

/* The numbers identity() gives: n-th is 2n + 1, handed to the heaps in blocks. */
constexpr std::uint64_t id_block = 4096;
std::atomic<std::uint64_t> g_id_blocks{0};

}  // namespace

Status identity(const Object *o, std::uint64_t *out) noexcept
{
    const std::uint16_t e = detail::entry_of(o);
    if (e == detail::no_id) {
        /* outside every heap: a frame's object (never moves; even, as aligned) */
        *out = static_cast<std::uint64_t>(reinterpret_cast<std::uintptr_t>(o));
        return Status::ok;
    }
    Heap &h = *detail::current;
    /* this heap's own page with no promoted object in it (the side table's entry
     * is the heap's id alone: the store entry's fast path, shared.hpp) */
    if (e != h.state.id) [[unlikely]]
        return Status::not_owned;
    Records &r = records(h);
    const auto key = reinterpret_cast<std::uintptr_t>(o);
    std::uint64_t &number = r.ids.of(key);
    if (number == 0) {
        if (r.id_next == r.id_end) [[unlikely]] {
            r.id_next = g_id_blocks.fetch_add(1, std::memory_order_relaxed) * id_block;
            r.id_end = r.id_next + id_block;
        }
        number = 2 * r.id_next++ + 1;
    }
    *out = number;
    return Status::ok;
}

namespace {

/* One page: its unreached cells into its class's free list, its marks cleared. */
void sweep_page(Heap &h, Records &r, PageHeader *pg) noexcept
{
    /* a promoted object is the shared cycle's to free, not this sweep's */
    Bits *bits = bits_of(pg);
    if (bits == nullptr) {
        sweep_bits(h, r, pg);
        return;
    }
    char *cells = reinterpret_cast<char *>(pg) + page_header;
    std::uint64_t taken = 0;
    for (std::size_t w = 0; w < bitmap_words; w++) {
        std::uint64_t dead = pg->alloc[w] & ~pg->mark[w];
        if (!SNAKEHEAD_GC_MUT(5))
            dead &= ~bits->shared[w].load(std::memory_order_acquire);
        if (dead != 0)
            bits->local[w].fetch_and(~dead, std::memory_order_acq_rel);
        pg->alloc[w] &= ~dead;
        pg->shifted[w] &= ~dead;
        for (; dead != 0; dead &= dead - 1) {
            char *cell = cells + (w * 64 + static_cast<std::size_t>(std::countr_zero(dead))) * pg->cell;
            unpoison(cell, pg->cell);  /* (the collector's again: rule 5) */
            *reinterpret_cast<void **>(cell) = nullptr;  /* (no type: another heap may still name what this one freed, shared.inc) */
            fill_freed(cell + sizeof(void *), pg->cell - sizeof(void *));
        }
        pg->mark[w] = 0;
        taken += static_cast<std::uint64_t>(std::popcount(pg->alloc[w]));
    }
    pg->swept = r.sweep_number;
    /* (its free cells, those of the free list that start_sweep() dropped too, by the bitmap) */
    if (taken < pg->cells)
        list_page(r, pg);
    const detail::SizeClass &c = h.state.classes[pg->cell / alignment - 1];
    if (c.cursor != c.limit && detail::page_of(c.cursor) == pg)
        taken -= static_cast<std::uint64_t>(c.limit - c.cursor) / pg->cell;
    r.sweep_objects += taken;
    r.sweep_bytes += taken * pg->cell;
}

/* What is live, as the limit takes it. */
std::uint64_t live_floor(const Records &r) noexcept
{
    return r.totals.live_bytes > mark_floor ? r.totals.live_bytes : mark_floor;
}

/* What the room of a mark and of a sweep is a half of: what was live, less what was allocated during
 * the last mark and its sweep, which they could not free and counted as live. With it, each
 * cycle that ran late would give the next one more room than it had. */
std::uint64_t room_base(const Records &r) noexcept
{
    const std::uint64_t live = r.totals.live_bytes;
    const std::uint64_t sure = live > r.made_during ? live - r.made_during : 0;
    return std::max({sure, live / 4, mark_floor});
}

/* After a mark: the cursors set; the large objects, the spares left over from
 * the last cycle and the pages are swept over the next steps. */
void start_sweep(Heap &h, Records &r) noexcept
{
    keep_runs(h);
    for (detail::SizeClass &c : h.state.classes)
        c.free = nullptr;  /* (their bits are clear: the sweep finds them again, in every page of the heap) */
    r.room = room_base(r) / 2;
    r.room_end = detail::allocated(h.state) + r.room;
    r.sweep_number += 1;
    r.sweep_steps = 0;
    r.sweep_next = 0;
    r.sweep_end = r.pages.size();
    r.sweep_objects = 0;
    r.sweep_bytes = 0;
    r.larges_left = !r.larges.empty();
    r.large_next = 0;
    /* the spares' cap for this cycle: what was live after the last one, or what the cycle
     * just ended allocated, whichever is more (at least 1 MiB) */
    r.spare_cap = std::max({r.totals.live_bytes, r.cycle_allocated, spare_floor});
    /* what the last cycle did not take goes back to the system */
    for (auto &[size, blocks] : r.spares)
        for (void *p : blocks)
            r.stale.push_back({p, size});
    r.spares.clear();
    r.stale_bytes += r.reusable_bytes;
    r.reusable_bytes = 0;
    /* The acknowledgement gate's epoch, taken now, at the mark's end: the sweep
     * waits for every mutator running now to pass a safe point. (Taken at the
     * mark's start, it let through a mutator that began after the start and
     * was in the middle of a load check of an object this mark did not reach.) */
    r.mark_epoch =
        g_mutators.load(std::memory_order_seq_cst) != 0 ? g_epoch.fetch_add(1, std::memory_order_seq_cst) + 1 : 0;
    r.sweep_gated = r.mark_epoch != 0 && !SNAKEHEAD_GC_MUT(31);
    h.state.sweeping = r.sweep_end > 0 || r.larges_left || !r.stale.empty();
    if (!h.state.sweeping) {
        r.totals.live_objects = r.sweep_objects;
        r.totals.live_bytes = r.sweep_bytes;
        r.made_during = detail::allocated(h.state) - r.mark_began;
    }
}

/* The next stale spare, when it is a large run, given back a part at a time (collect_within()'s):
 * whether a part was, and there is more. */
bool trim_stale(Records &r) noexcept
{
    if (r.stale.empty() || r.stale.back().second <= medium_max)
        return false;
    PageHeader *pg = detail::page_of(r.stale.back().first);
    return trim_run(pg, pg->run_pages, &pg->used, std::size_t{1} << 19);
}

/* Up to `budget` stale spares, and pages that are leaving, back to the system (-1: all). Returns how many. */
std::int64_t free_stale(Records &r, std::int64_t budget) noexcept
{
    std::int64_t n = 0;
    while (!r.leaving.empty() && n != budget) {
        n += 1;
        PageHeader *pg = r.leaving.back();
        r.leaving.pop_back();
        release_pages(pg, 1, false);
    }
    while (!r.stale.empty() && n != budget) {
        n += 1;
        auto [p, size] = r.stale.back();
        r.stale.pop_back();
        r.stale_bytes -= size;
        unpoison(p, size);
        give_block(r.blocks, p, size, &r.empty_blocks);
    }
    return n;
}

/* Up to `budget` large objects (-1: all that are left): a marked one kept (its
 * mark cleared), an unreached one freed into the spares (or, past their cap,
 * among the stale ones, which go back to the system a few per slice). Returns
 * how many it passed; *freed counts the unreached. */
std::int64_t sweep_larges(Records &r, std::int64_t budget, std::uint64_t *freed) noexcept
{
    std::int64_t n = 0;
    if (r.larges_left) {
        auto it = r.larges.lower_bound(r.large_next);
        while (it != r.larges.end() && n != budget) {
            Large &l = it->second;
            /* made during this sweep: passed over without counting against the budget, each
             * once a sweep, so that a program making large objects faster than the budget
             * passes them (a list's buffers, a few per step) cannot keep the sweep from ending */
            if (l.swept == r.sweep_number) {
                ++it;
                continue;
            }
            n += 1;
            l.swept = r.sweep_number;
            const Cell c = cell_of(reinterpret_cast<void *>(it->first));
            Bits *bits = bits_of(c.page);
            /* kept: marked, or promoted (the shared cycle's to free) */
            if ((c.page->mark[c.word()] & c.bit()) != 0 ||
                (bits != nullptr && test_bit(bits->shared, c) && !SNAKEHEAD_GC_MUT(5))) {
                c.page->mark[c.word()] &= ~c.bit();
                r.sweep_objects += 1;
                r.sweep_bytes += l.size;
                ++it;
                continue;
            }
            c.page->alloc[c.word()] &= ~c.bit();
            if (bits != nullptr)
                bits->local[c.word()].fetch_and(~c.bit(), std::memory_order_acq_rel);
            give_spare(r, reinterpret_cast<void *>(it->first), l.size);
            *freed += 1;
            it = drop_node(r, it);
        }
        if (it == r.larges.end())
            r.larges_left = false;
        else
            r.large_next = it->first;
    }
    return n;
}

std::uint64_t mark_after(const Heap &h, const Records &r) noexcept;

/* The pages that were empty as the sweep came to them, and that allocation did not take since, out of their classes' lists. */
void vacate_listed(Records &r) noexcept
{
    if (r.emptied == 0)
        return;
    r.emptied = 0;
    for (auto &pages : r.partial_pages)
        pages.erase(std::remove_if(pages.begin(), pages.end(), [&r](PageHeader *pg) {
            if (pg->listed != 4)
                return false;
            pg->listed = 2;
            r.vacant.push_back(pg);
            return true;
        }), pages.end());
}

/* The vacant pages that the program will not fill before the next mark, taken from the heap's: they go back to the system. (A
 * program that lets go of a level, or goes from one size of object to another, would keep them for good.) */
void spare_pages(const Heap &h, Records &r) noexcept
{
    const std::size_t wanted = static_cast<std::size_t>(mark_after(h, r) / page_size) + 16;
    if (r.vacant.size() <= wanted + wanted / 4)
        return;
    /* (those freed last stay: they are likelier in the cache, and in memory) */
    const auto out = static_cast<std::ptrdiff_t>(r.vacant.size() - wanted);
    for (auto it = r.vacant.begin(); it != r.vacant.begin() + out; ++it)
        (*it)->listed = 3;
    r.leaving.insert(r.leaving.end(), r.vacant.begin(), r.vacant.begin() + out);
    r.vacant.erase(r.vacant.begin(), r.vacant.begin() + out);
    r.pages.erase(std::remove_if(r.pages.begin(), r.pages.end(), [](const PageHeader *pg) { return pg->listed == 3; }), r.pages.end());
}

/* Whether the sweep under way is done: its pages, its large objects, the stale spares. */
bool sweep_done(const Records &r) noexcept
{
    return r.sweep_next == r.sweep_end && !r.larges_left && r.stale.empty() && r.leaving.empty();
}

void end_sweep(Heap &h, Records &r) noexcept
{
    if (sweep_done(r) && h.state.sweeping) {
        r.totals.live_objects = r.sweep_objects;
        r.totals.live_bytes = r.sweep_bytes;
        r.made_during = detail::allocated(h.state) - r.mark_began;
        r.totals.pages = r.pages.size();
        /* After a mass death (a level unloaded) the spares are trimmed to what is
         * live now (at least 1 MiB), and to what the limit leaves beside it: the rest goes back to the
         * system, a few per slice, the sweep going on until it has. */
        const std::uint64_t floor = r.sweep_bytes > spare_floor ? r.sweep_bytes : spare_floor;
        const double left = r.settings.heap_limit * static_cast<double>(live_floor(r)) - static_cast<double>(r.sweep_bytes);
        const std::uint64_t cap = left < static_cast<double>(floor) ? static_cast<std::uint64_t>(std::max(left, 0.0)) : floor;
        for (auto it = r.spares.end(); r.reusable_bytes > cap && it != r.spares.begin();) {
            --it;
            auto &[size, blocks] = *it;
            while (!blocks.empty() && r.reusable_bytes > cap) {
                r.stale.push_back({blocks.back(), size});
                blocks.pop_back();
                r.reusable_bytes -= size;
                r.stale_bytes += size;
            }
            if (blocks.empty())
                it = r.spares.erase(it);
        }
        vacate_listed(r);
        spare_pages(h, r);
        if (r.stale.empty() && r.leaving.empty()) {
            h.state.sweeping = false;
            release_empty_blocks(r.blocks, r.block_pages, &r.empty_blocks);
        }
    }
}

/* Up to `budget` pages (-1: all that are left), after the stale spares and the
 * large objects (each taking one of the budget). */
void sweep_some(Heap &h, Records &r, std::int64_t budget) noexcept
{
    if (!sweep_open(h, r))
        return;
    const std::int64_t released = free_stale(r, budget);
    if (budget > 0)
        budget -= released;
    std::uint64_t freed = 0;
    const std::int64_t larges = sweep_larges(r, budget, &freed);
    if (budget > 0)
        budget -= larges;
    while (r.sweep_next < r.sweep_end && budget != 0) {
        sweep_page(h, r, r.pages[r.sweep_next++]);
        if (budget > 0)
            budget -= 1;
    }
    end_sweep(h, r);
    if (budget < 0 && h.state.sweeping) {  /* all of it: the spares trimmed at the end too */
        free_stale(r, -1);
        end_sweep(h, r);
    }
}

void mark_roots(Heap &h, Records &r, Tracer &t, bool at_end = false) noexcept
{
    for (Root *n = r.root_list.next; n != &r.root_list; n = n->next)
        n->trace_root(n, t);
    for (auto &[fn, data] : r.root_tracers)
        fn(t, data);
    for (Object *o : r.kept)
        t.mark(o);
    mark_promotion_roots(h, r, t, at_end);
}

/* Whether grey objects are left: on the stack, in the barrier's log (not
 * marked yet), or one partway traced. */
bool grey_left(const Heap &h, const Records &r) noexcept
{
    return !r.grey.empty() || !r.log.empty() || h.state.partial != nullptr;
}

/* Whether o, grey, was promoted with all it refers to since it was marked: other threads may be
 * changing it, and nothing it refers to is the heap's to mark any more (it is shared, or in the
 * inbound set). It is the shared cycle's, if one is under way. */
bool left_to_shared(const Records &r, const Object *o) noexcept
{
    if (!r.promoted_in_mark)
        return false;
    const Cell c = cell_of(o);
    const Bits *b = bits_of(c.page);
    if (b == nullptr || !test_bit(b->shared, c) || !test_bit_ordered(b->scanned, c) || SNAKEHEAD_GC_MUT(53))
        return false;
    if (detail::shared_marking.load(std::memory_order_acquire))
        shade(o, nullptr);
    return true;
}

#if defined(SNAKEHEAD_GC_GENERATIONAL)
/* o was traced: where that came to an object made since the mark began, which stays young, the next cycle traces o again. */
void traced(Records &r, const Object *o) noexcept
{
    if (r.gen.saw_new) {
        r.gen.saw_new = false;
        if (r.gen.on && detail::page_of(o)->handed != made_since)
            r.gen.stored.push_back(o);
    }
}
#else
inline void traced(Records &, const Object *) noexcept {}
#endif

/* The rest of the object partway traced, if any, now. */
void trace_rest(Heap &h, Records &r, Tracer &t) noexcept
{
    if (h.state.partial == nullptr)
        return;
    auto *o = const_cast<Object *>(h.state.partial);
    h.state.partial = nullptr;
    if (left_to_shared(r, o))
        return;
    std::size_t next = r.partial_next;
    while (next != trace_done)
        next = o->type->trace_range(o, t, next, ~std::uint64_t{0});
    traced(r, o);
}

/* One object traced whole: by its trace function, or by its trace_range to the
 * end when it has only that. */
void trace_whole(Object *o, Tracer &t) noexcept
{
    const Type *type = o->type;
    if (type == nullptr)
        return;
    if (type->trace != nullptr) {
        type->trace(o, t);
        return;
    }
    if (type->trace_range != nullptr)
        for (std::size_t next = 0; next != trace_done;)
            next = type->trace_range(o, t, next, ~std::uint64_t{0});
}

/* How many (1: the last one marked is traced at once). 2, 4, 8 and 16 were tried. */
#if !defined(SNAKEHEAD_GC_AHEAD)
#define SNAKEHEAD_GC_AHEAD 8
#endif

/* The grey objects a drain traces next, asked of memory a few objects before it reads them: most of a
 * mark waits for them. What is left goes back to the stack as the drain ends. */
class Ahead {
public:
    explicit Ahead(detail::Stack &grey) noexcept : grey_(grey) {}
    ~Ahead() { give_back(); }
    Ahead(const Ahead &) = delete;
    Ahead &operator=(const Ahead &) = delete;
    bool any() const noexcept { return n_ != 0 || !grey_.empty(); }
    /* (any()) */
    Object *next() noexcept
    {
        /* (a chain, of which one is grey at a time: nothing to ask ahead) */
        if (n_ == 0) {
            Object *o = grey_.pop();
            if (grey_.empty())
                return o;
            if constexpr (most > 1)
                SNAKEHEAD_GC_PREFETCH(o);
            at_[first_] = o;
            n_ = 1;
        }
        while (n_ < most && !grey_.empty()) {
            Object *o = grey_.pop();
            if constexpr (most > 1)
                SNAKEHEAD_GC_PREFETCH(o);
            at_[(first_ + n_++) % most] = o;
        }
        Object *o = at_[first_];
        first_ = (first_ + 1) % most;
        n_ -= 1;
        return o;
    }
    void give_back() noexcept
    {
        for (; n_ != 0; --n_)
            grey_.push(at_[(first_ + n_ - 1) % most]);
    }

private:
    static constexpr std::size_t most = SNAKEHEAD_GC_AHEAD;
    detail::Stack &grey_;
    Object *at_[most];
    std::size_t first_ = 0;
    std::size_t n_ = 0;
};

/* Trace grey objects and mark the barrier's log: at most `budget` objects and
 * entries together (-1: all), the object partway traced first, then the log,
 * then the stack. While both the log and the stack wait, the log has half of
 * a budget (of an odd one the larger half every other call), so that stores
 * which fill the log between two calls cannot keep the grey objects from
 * being traced; what the stack leaves of the budget goes to the log. Returns
 * how many, and leaves the two counts in Records::drain_logged and
 * drain_traced. (With -1 nothing is left after: tracing logs nothing.) */
std::uint64_t drain(Heap &h, Records &r, Tracer &t, std::int64_t budget) noexcept
{
    Ahead ahead(r.grey);
    std::uint64_t n = 0;
    r.drain_logged = 0;
    if (h.state.partial != nullptr && budget != 0) {
        trace_rest(h, r, t);
        if (budget > 0)
            budget -= 1;
        n += 1;
    }
    std::int64_t share = budget;
    if (budget > 0 && !r.log.empty() && !r.grey.empty()) {
        share = (budget + (r.log_turn ? 1 : 0)) / 2;
        r.log_turn = !r.log_turn;
    }
    std::uint64_t logged = drain_log(h, r, t, share);
    n += logged;
    r.drain_logged += logged;
    if (budget > 0)
        budget -= static_cast<std::int64_t>(logged);
    while (budget != 0 && ahead.any()) {
        Object *o = ahead.next();
        if (!left_to_shared(r, o))
            trace_whole(o, t);
        traced(r, o);
        if (budget > 0)
            budget -= 1;
        n += 1;
    }
    ahead.give_back();
    if (budget > 0 && !r.log.empty()) {
        logged = drain_log(h, r, t, budget);
        n += logged;
        r.drain_logged += logged;
    }
    r.drain_traced = n - r.drain_logged;
    return n;
}

/* Whether the mark reached o, an object of the heap (one recorded for a rescan
 * or a finalizer), or o is promoted (then its end is the shared cycle's to
 * find). */
bool is_marked([[maybe_unused]] Records &r, const Object *o) noexcept
{
    const Cell c = cell_of(o);
    if ((c.page->mark[c.word()] & c.bit()) != 0)
        return true;
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    if (made_since_mark(r, c.page))
        return true;
#endif
    const Bits *bits = bits_of(c.page);
    return bits != nullptr && test_bit(bits->shared, c);
}

/* How much is allocated before a mark: pace() times what is live, and at least as many MiB in the program's own heap;
 * more while little is live there (small_heap_pace), unless the environment gave the pace.
 * A thread's or a job's waits for no more than 1 MiB of a small one: there may be many of them. */
std::uint64_t mark_after(const Heap &h, const Records &r) noexcept
{
    const bool own = &h == &detail::the_default_heap.heap;
    const Pace &p = pace();
    const auto live = static_cast<double>(r.totals.live_bytes);
    double wait = std::max(p.times * live, (own || p.times < 1.0 ? p.times : 1.0) * static_cast<double>(mark_floor));
    if (own && !p.given)
        wait = std::max({wait, small_heap_floor, std::min(small_heap_pace * live, static_cast<double>(r.settings.small_heap_wait))});
    return static_cast<std::uint64_t>(wait);
}

void start_mark(Heap &h, Records &r) noexcept
{
    r.mark_steps = 0;
    r.root_passes = 0;
    const std::uint64_t since = detail::allocated(h.state) - r.allocated_at_cycle;
    r.in_use = r.totals.live_bytes + since;
    /* (more than was due, when the program made so much at once) */
    const std::uint64_t due = mark_after(h, r), burst = since > due ? since - due : 0;
    r.room = std::max(room_base(r), burst) / 2;
    r.mark_began = detail::allocated(h.state);
    r.room_end = detail::allocated(h.state) + r.room;
    r.grey.clear();
    r.log.clear();  /* (empty: the last mark's end left no entry) */
    r.log_closed = false;
    r.log_turn = true;
    r.log_idle = false;
    r.log_laps = 0;
    r.started_anew = 0;
    log_point(h, r);
    h.state.partial = nullptr;
    r.cross_heap = false;
    r.promoted_in_mark = false;
    /* the keep phase starts with the mark */
    r.keep_snapshot = false;
    r.keep_final_done = false;
    r.keep_cursor = 0;
    r.unreached.clear();
    /* its handles that other threads let go of */
    if (h.state.id != 0)
        drain_released(owner(h.state.id).released, h.state.id, false);
    /* the promoted objects the last shared cycle found unreached are plain
     * objects of the heap again, for this mark to judge */
    take_back_unreached(h);
    /* which shared cycle this mark answers, if one is marking */
    r.mark_cycle = detail::shared_marking.load(std::memory_order_acquire) ? g_cycle.load(std::memory_order_acquire) : 0;
    detail::set_marking(h, true);
    h.state.mark_asked = false;
    Tracer t = marker(h);
    mark_roots(h, r, t);
}

#if defined(SNAKEHEAD_GC_GENERATIONAL)
/* SNAKEHEAD_GC_VERIFY=1: each cycle's marks are held against those of a whole one. */
bool verify_generations() noexcept
{
    static const bool on = std::getenv("SNAKEHEAD_GC_VERIFY") != nullptr;
    return on;
}
#endif
/* Test mode: every object a stop-the-world mark reaches must be marked already.
 * False when one is not. */
bool verify_mark(Heap &h, Records &r) noexcept
{
    /* the pages of small cells, then the first pages of the large objects (their marks are cells' too) */
    std::vector<PageHeader *> pages = r.pages;
    pages.insert(pages.end(), r.block_pages.begin(), r.block_pages.end());
    for (auto &[a, l] : r.larges)
        if (l.size > medium_max)
            pages.push_back(detail::page_of(reinterpret_cast<void *>(a)));
    std::vector<std::uint64_t> saved;
    for (PageHeader *pg : pages)
        saved.insert(saved.end(), pg->mark, pg->mark + bitmap_words);
    for (PageHeader *pg : pages)
        std::memset(pg->mark, 0, sizeof pg->mark);
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    r.gen.verifying = true;   /* (what was made since the mark began is followed as any other object) */
#endif
    Tracer t = marker(h);
    mark_roots(h, r, t);  /* from the roots only: what the incremental mark kept beyond is floating garbage */
    drain(h, r, t, -1);
    std::size_t k = 0;
    bool missed = false;
    for (PageHeader *pg : pages)
        for (std::size_t w = 0; w < bitmap_words; w++, k++) {
#if defined(SNAKEHEAD_GC_GENERATIONAL)
            if (r.gen.on) {
                if ((pg->mark[w] & ~saved[k]) != 0 && pg->handed != made_since)
                    missed = true;
                pg->mark[w] = saved[k];
                continue;
            }
#endif
            if ((pg->mark[w] & ~saved[k]) != 0)
                missed = true;
            pg->mark[w] |= saved[k];
        }
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    r.gen.verifying = false;
    r.gen.saw_new = false;
#endif
    return !missed;
}

void drain_slice(Heap &h, Records &r, Tracer &t, std::uint64_t max_objects, std::uint64_t max_marks,
                 std::uint64_t *objects, std::uint64_t *marks, bool *cut) noexcept;

/* A pass over the roots of a time box leaves what it reaches beyond a slice to the steps, and
 * another pass follows them; this many times, and the next drains it: a program that keeps
 * moving a structure between the heap and its frames would hold the mark open. */
constexpr std::uint32_t most_root_passes = 8;

/* Trace the roots and the rescanned objects again (what changes without the
 * barrier: the roots, with the promotion queue and the inbound set, and the
 * generator frames), draining what they reach, and list the unreached ones that
 * a keep test may hand over (r.unreached, in the order they were recorded). In a
 * time box, false when they reach more than `objects` and `marks` (a long list whose
 * only reference was moved into a local): the steps trace it, and this is done again. */
bool retrace_for_keep(Heap &h, Records &r, Tracer &t, std::uint64_t objects, std::uint64_t marks) noexcept
{
    drain(h, r, t, -1);
    mark_roots(h, r, t, true);
    r.unreached.clear();
    for (Object *o : r.rescans) {
        if (is_marked(r, o))
            trace_whole(o, t);
        else
            r.unreached.push_back(o);
    }
    if (r.in_box && r.root_passes < most_root_passes) {
        std::uint64_t done = 0;
        std::uint64_t marked = 0;
        bool cut = false;
        drain_slice(h, r, t, objects, marks, &done, &marked, &cut);
        if (grey_left(h, r)) {
            r.root_passes += 1;
            return false;
        }
        return true;  /* (one listed as unreached and reached since is passed over: hand_over_next()) */
    }
    drain(h, r, t, -1);
    return true;
}

/* Hand over and mark grey the next candidate in r.unreached that no earlier one
 * reached (marked) and whose type still keeps it. Whether one was handed over. */
bool hand_over_next(Records &r, Tracer &t) noexcept
{
    while (r.keep_cursor < r.unreached.size()) {
        Object *o = r.unreached[r.keep_cursor++];
        const Type *type = o->type;
        if (type == nullptr || type->keep == nullptr || is_marked(r, o) || !type->keep(o))
            continue;
        r.kept.push_back(o);
        t.mark(o);
        return true;
    }
    return false;
}

/* What one finish may trace of the graphs of the objects it hands over: objects
 * traced and references marked, used up as it goes; what is left over is the steps' to trace.
 * The finish reports how many objects it handed over, and whether it traced the roots and the
 * rescans again (the keep phase's first and final passes, the finish's long part). */
struct KeepBudget {
    std::uint64_t objects = 0;
    std::uint64_t marks = 0;
    std::uint64_t handed = 0;
    bool retraced = false;
};

constexpr std::uint64_t unbounded = ~std::uint64_t{0};

/* Hand over the candidates in turn, from the keep cursor, each marked grey and what it reaches
 * traced within the budget before the next is considered: so that one an earlier one reaches is
 * not handed over with it (it waits for a later collection, the close order). Stops when
 * the budget leaves grey objects: the steps trace them (a dropped generator that holds a
 * big graph, a scene unloaded while one over it is suspended, does not grow the finish), and the
 * next finish goes on from the cursor. So a finish hands over every candidate whose graph fits
 * its budget, not one (N dropped generators kept the mark open N+1 steps). Whether one was
 * handed over. */
bool hand_over_within(Heap &h, Records &r, Tracer &t, KeepBudget &b) noexcept
{
    bool any = false;
    while (hand_over_next(r, t)) {
        any = true;
        b.handed += 1;
        std::uint64_t done = 0;
        std::uint64_t marks = 0;
        bool cut = false;
        drain_slice(h, r, t, b.objects, b.marks, &done, &marks, &cut);
        b.objects -= done < b.objects ? done : b.objects;
        b.marks -= marks < b.marks ? marks : b.marks;
        if (grey_left(h, r))
            break;
    }
    return any;
}

/* A mark's uncut finish, short of the sweep's start: the barrier's log marked
 * and the grey drained, the roots and the rescanned objects traced again, the
 * unreached objects their type keeps handed over (marked grey), the finalizers
 * of the unreached run. When objects are handed over the mark does not end here:
 * the finish traces what they reach within its budget (above), the steps
 * trace the rest, and the next finish continues with the following candidates.
 * Once the candidates are exhausted a final pass traces the roots and the
 * rescans again (they change without the barrier while the mark is open) and
 * hands over any it finds; with none left it ends the mark. */
Status end_mark(Heap &h, Records &r, KeepBudget &b) noexcept
{
    detail::State &s = h.state;
    Tracer t = marker(h);
    if (!r.keep_snapshot) {
        /* One reachability snapshot for the whole keep phase. No kept object: the
         * mark ends here, as it did before the keep graphs were traced in steps. */
        b.retraced = true;
        if (!retrace_for_keep(h, r, t, b.objects, b.marks))
            return Status::ok;
        r.keep_snapshot = true;
        r.keep_final_done = false;
        r.keep_cursor = 0;
        if (hand_over_within(h, r, t, b))
            return Status::ok;
    } else {
        if (hand_over_within(h, r, t, b))
            return Status::ok;
        if (!r.keep_final_done) {
            /* The keep phase's snapshot is used up: catch what changed while its graphs
             * were traced, and hand over anything newly unreached (another final pass
             * follows the tracing of what it hands over). */
            b.retraced = true;
            if (!retrace_for_keep(h, r, t, b.objects, b.marks))
                return Status::ok;
            r.keep_cursor = 0;
            if (hand_over_within(h, r, t, b)) {
                r.keep_final_done = false;
                return Status::ok;
            }
            r.keep_final_done = true;
        }
    }
    r.keep_snapshot = false;
    r.keep_final_done = false;
    r.keep_cursor = 0;
    r.unreached.clear();
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    const bool verified = !(r.test_mode || (r.gen.on && verify_generations())) || verify_mark(h, r);
#else
    const bool verified = !r.test_mode || verify_mark(h, r);
#endif
    const bool cross_heap = r.cross_heap;
    auto &rs = r.rescans;
    rs.erase(std::remove_if(rs.begin(), rs.end(), [&r](Object *o) { return !is_marked(r, o); }), rs.end());
    detail::set_marking(h, false);
    /* (both stacks are empty until the next mark: one chunk each stays) */
    r.grey.trim(1);
    r.log.trim(1);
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
    /* the identity numbers of the objects the sweep will free */
    r.ids.drop_unless([&r](std::uintptr_t o) { return is_marked(r, reinterpret_cast<const Object *>(o)); });
    r.totals.collections += 1;
    r.cycle_allocated = detail::allocated(s) - r.allocated_at_cycle;
    r.allocated_at_cycle = detail::allocated(s);
    /* a mark begun after the shared cycle's start has shaded every shared
     * object this heap reaches: the cycle no longer waits for this heap */
    if (r.mark_cycle != 0 && h.state.id != 0)
        owner(h.state.id).acked_cycle.store(r.mark_cycle, std::memory_order_release);
    if (!verified)  /* (the worse of the two) */
        return Status::mark_missed;
    return cross_heap ? Status::cross_heap : Status::ok;
}

Status finish_mark(Heap &h, Records &r, KeepBudget &b) noexcept
{
    const Status st = end_mark(h, r, b);
    /* Kept objects are on the grey stack: the steps trace them, and a later finish ends
     * the mark. The sweep starts only then. */
    if (!h.state.marking)
        start_sweep(h, r);
    return st;
}

/* What this heap holds over its limit: above 1, over it. The spares too: memory the heap holds (a spare taken counts as
 * allocated, no longer as a spare). */
double own_pressure(const Heap &h, const Records &r) noexcept
{
    const double heap = static_cast<double>(r.totals.live_bytes + (detail::allocated(h.state) - r.allocated_at_cycle) +
                                            r.reusable_bytes + r.stale_bytes);
    return heap / (r.settings.heap_limit * static_cast<double>(live_floor(r)));
}

/* A mark is due once mark_after() was allocated, or
 * while the shared cycle under way waits for one of this heap, or where the heap is over its limit and has something
 * new: a host may take steps until it is not (over_heap_limit()). */
bool mark_due(const Heap &h, const Records &r) noexcept
{
    if (detail::allocated(h.state) != r.allocated_at_cycle && own_pressure(h, r) > 1.0)
        return true;
    return r.test_mode || h.state.mark_asked || detail::allocated(h.state) - r.allocated_at_cycle >= mark_after(h, r) || owes_mark(h);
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
 * max_marks references were marked (checked between objects, and inside one
 * whose type traces in pieces: its trace then goes on in the next slice, and
 * *cut is set). The object partway traced comes first; it counts as traced
 * when its trace ends. */
void drain_slice(Heap &h, Records &r, Tracer &t, std::uint64_t max_objects, std::uint64_t max_marks,
                 std::uint64_t *objects, std::uint64_t *marks, bool *cut) noexcept
{
    const std::uint64_t marks_before = t.marks();
    std::uint64_t n = 0;
    Ahead ahead(r.grey);
    *cut = false;
    while (n < max_objects) {
        const std::uint64_t used = t.marks() - marks_before;
        if (used >= max_marks)
            break;
        Object *o;
        std::size_t from = 0;
        if (h.state.partial != nullptr) {
            o = const_cast<Object *>(h.state.partial);
            from = r.partial_next;
            h.state.partial = nullptr;
        } else if (ahead.any()) {
            o = ahead.next();
        } else {
            break;
        }
        const Type *type = left_to_shared(r, o) ? nullptr : o->type;
        if (type != nullptr && type->trace_range != nullptr) {
            const std::size_t next = type->trace_range(o, t, from, max_marks - used);
            if (next != trace_done) {
                h.state.partial = o;
                r.partial_next = next;
                *cut = true;
                traced(r, o);
                break;
            }
        } else if (type != nullptr && type->trace != nullptr) {
            type->trace(o, t);
        }
        traced(r, o);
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

void detail::finish_partial(Heap &h) noexcept
{
    Tracer t = marker(h);
    trace_rest(h, records(h), t);
}
std::size_t detail::partial_from(Heap &h) noexcept { return records(h).partial_next; }
void detail::restart_partial(Heap &h) noexcept
{
    Records &r = records(h);
    if (r.started_anew >= anew_most) {
        finish_partial(h);
        return;
    }
    r.started_anew += 1;
    r.partial_next = 0;
}

Heap::~Heap() noexcept
{
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    if (state.stored_base != nullptr)
        std::free(state.stored_base - 1);
    state.stored_base = state.stored_cursor = state.stored_limit = nullptr;
#endif
    if (records == nullptr)
        return;
    Records &r = *records;
    r.pages.insert(r.pages.end(), r.leaving.begin(), r.leaving.end());
    r.leaving.clear();
#if defined(SNAKEHEAD_GC_DEBUG)
    if (detail::current == this)  /* the thread would go on with a heap that is gone */
        std::abort();
#endif
    /* Roots still linked (there should be none) are linked to themselves, so that
     * unlinking one later writes only into the root, not into the freed list head. */
    for (Root *n = r.root_list.next; n != &r.root_list;) {
        Root *next = n->next;
        n->next = n->prev = n;
#if defined(SNAKEHEAD_THREADS)
        reinterpret_cast<RootCell *>(n)->home.store(0, std::memory_order_release);  /* (every root is one there) */
#endif
        n = next;
    }
    {
        Scope here(*this);
        if (state.id != 0) {
            /* the promoted objects not walked yet are walked now: what they
             * refer to is promoted before the rest of the region goes; and the
             * ones the last shared cycle found unreached go with the region */
            if (!SNAKEHEAD_GC_MUT(14))
                walk_all(*this, r);
            take_back_unreached(*this);
        }
        /* the finalizers of what is left, as in a collection (on this heap); a
         * promoted object lives on, and its finalizer is the shared cycle's to run */
        std::vector<Object *> promoted_ones;
        state.in_finalizer = true;
        for (Object *o : r.finalizables) {
            if (state.id != 0 && promoted(o))
                promoted_ones.push_back(o);
            else
                o->type->finalize(o);
        }
        state.in_finalizer = false;
        if (!promoted_ones.empty()) {
            Shared &s = shared();
            std::lock_guard<std::mutex> g(s.lock);
            s.finalizables.insert(s.finalizables.end(), promoted_ones.begin(), promoted_ones.end());
        }
    }
    /* the spares back first: no object's */
    for (auto &[size, blocks] : r.spares)
        for (void *p : blocks) {
            unpoison(p, size);
            if (size > medium_max)
                give_block(r.blocks, p, size);
        }
    for (auto &[p, size] : r.stale) {
        unpoison(p, size);
        if (size > medium_max)
            give_block(r.blocks, p, size);
    }
    for (PageHeader *pg : r.block_pages)
        unpoison(pg, page_size);
    /* if anything of the region is still referred to by shared objects, its
     * pages stay until the shared cycle has dealt with them (shared.inc) */
    if (state.id != 0 && !close_owner(*this, r)) {
#if SNAKEHEAD_GC_POISON
        /* what was still in it is freed too (the spares were filled already) */
        for (PageHeader *pg : r.pages)
            fill_freed_page(pg);
        for (auto &[a, l] : r.larges)
            fill_freed(reinterpret_cast<void *>(a), l.size);
#endif
        /* its memory back: the pages of cells, and the runs of large objects */
        for (PageHeader *pg : r.pages)
            release_pages(pg, 1, false);
        for (auto &[a, l] : r.larges)
            if (l.size > medium_max)
                give_block(r.blocks, reinterpret_cast<void *>(a), l.size);
        for (PageHeader *pg : r.block_pages)
            release_pages(pg, 1, false);
        release_id(state.id);
    }
    state.id = 0;
    detail::set_marking(*this, false);  /* (its mark, if one was under way, is no more) */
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
    if (h.state.id != 0)
        owner(h.state.id).content.store(true, std::memory_order_relaxed);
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
    Heap &h = *detail::current;
    records(h).root_tracers.push_back({fn, data});
    if (h.state.id != 0)
        owner(h.state.id).content.store(true, std::memory_order_relaxed);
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

namespace {

/* What collect_step() paces a safe point by: a step 64 KiB on while a mark, a
 * sweep or the walk is under way, otherwise at the allocation that makes a mark
 * due; every safe point in test mode. */
constexpr std::uint64_t step_quantum = 64 * 1024;

void plan_step(Heap &h, const Records &r) noexcept
{
    detail::State &s = h.state;
    const std::uint64_t now = detail::allocated(s);
    if (r.test_mode)
        detail::set_step_at(s, now);
    else if (s.marking || s.sweeping || walk_pending(h, r) || owes_mark(h))
        detail::set_step_at(s, now + step_quantum);
    else
        detail::set_step_at(s, r.allocated_at_cycle + mark_after(h, r));
    detail::settle_step(s);
}

Status step_once() noexcept;


/* collect_within()'s next step: soon enough that a mark and its sweep end well before their room is used
 * up, and sooner the more of it is. */
constexpr std::uint64_t within_quantum = 16 * 1024, least_quantum = 2 * 1024;

void plan_within(Heap &h, const Records &r) noexcept
{
    detail::State &s = h.state;
    if (!s.marking && !s.sweeping && !walk_pending(h, r) && !owes_mark(h)) {
        detail::set_step_at(s, r.allocated_at_cycle + mark_after(h, r));
        detail::settle_step(s);
        return;
    }
    /* (the shorter, the more of the room of the mark or the sweep is used: from a quarter of it on) */
    const std::uint64_t began = r.room_end - r.room;
    const std::uint64_t used = detail::allocated(s) > began ? detail::allocated(s) - began : 0;
    std::uint64_t quantum = within_quantum;
    for (std::uint64_t late = r.room / 4; quantum > least_quantum && used > late; late *= 2)
        quantum /= 2;
    detail::set_step_at(s, detail::allocated(s) + quantum);
    detail::settle_step(s);
}

}  // namespace

namespace {

/* A time box in fine slices. */
Status fine_box(Heap &h, Records &r, std::int64_t ns) noexcept
{
    const Settings outer = r.settings;
    r.settings.slice_objects = 64;  /* (a slice is what a step may go past its time by) */
    r.settings.slice_marks = 256;
    r.settings.slice_pages = 1;
    r.settings.slice_larges = 8;
    r.settings.slice_frees = 1;
    r.within = true;
    const Status st = collect_until(saturating_add(read_clock(r), ns));
    r.within = false;
    r.settings = outer;
    plan_within(h, r);
    return st;
}

/* What was allocated since the last step uses up a part of the room of the mark or the sweep under
 * way, and buys the same part of its work, taken as half a nanosecond for each byte in use as the mark
 * began: a program that makes a large list at each step would else outrun it, as each step
 * brings as much to trace as it traces. */
std::int64_t owed_ns(const Heap &h, const Records &r) noexcept
{
    if (!h.state.marking && !h.state.sweeping)
        return 0;
    const double part = static_cast<double>(detail::allocated(h.state) - r.allocated_at_step) / static_cast<double>(r.room);
    const double ns = part * static_cast<double>(r.in_use) * 0.5;
    return ns < 1e15 ? static_cast<std::int64_t>(ns) : std::int64_t{1'000'000'000'000'000};
}

/* Whether the mark or the sweep under way has used up its room. */
bool out_of_room(const Heap &h, const Records &r) noexcept
{
    return (h.state.marking || h.state.sweeping) && detail::allocated(h.state) >= r.room_end;
}

}  // namespace

#if defined(SNAKEHEAD_GC_GENERATIONAL)
namespace {
/* -- generations --------------------------------------------------------------------
 *
 * SNAKEHEAD_GC_GENERATIONAL: most objects die young. At a safe point the young that live are copied beside the old, all at
 * once (moving.inc). What follows is the collection of the whole heap, which moves nothing, and that of the young where
 * nothing may move (SNAKEHEAD_GC_MOVE=0, to tell whether a fault is of the moving). A mark stays set after its cycle: the
 * object is old. A cycle that is not of the whole heap marks from the roots and from the old objects that were stored into
 * since the last (changed()), and sweeps the pages that cells were taken of since. All of it is in steps:
 *
 * - **What is made while a mark is under way** comes from pages that hold nothing the cycle is about (made_since), so the sweep
 *   passes them by, whatever is dead in them: the next cycle's to find. Such an object is not marked, or it would be old
 *   before its time. It is traced, once a step has found it built: what it refers to may be referred to by nothing else.
 *   Later stores into it shade what they store, as any.
 * - **An old object that refers to one of those** is noted, by the store or by the trace that came to it, and is traced again in the
 *   next cycle.
 * - **A whole cycle** first clears the marks, some pages a step; until its mark begins, nobody reads them.
 * The roots are traced as a mark begins and again as it ends, uncut, as in the collector without generations. */
using Phase = Generations::Phase;

/* The text of a report, without the C library's streams (docs/design/output.md) */
struct Report {
    std::string text;
    Report &put(std::string_view s)
    {
        text += s;
        return *this;
    }
    Report &put(std::uint64_t n) { return put(std::string_view(std::to_string(n))); }
    /* x, of no sign, with so many digits after the point */
    Report &put(double x, int digits)
    {
        std::uint64_t unit = 1;
        for (int i = 0; i < digits; ++i)
            unit *= 10;
        const auto n = static_cast<std::uint64_t>(x * static_cast<double>(unit) + 0.5);
        const std::string rest = std::to_string(n % unit);
        put(n / unit).put(".");
        text.append(static_cast<std::size_t>(digits) - rest.size(), '0');
        return put(std::string_view(rest));
    }
};

void report_generations() noexcept
{
    const Heap &h = detail::the_default_heap.heap;
    if (h.records == nullptr)
        return;
    const Records &r = *h.records;
    const Generations &g = r.gen;
    Report out;
    const auto mb = [](auto bytes) { return static_cast<double>(bytes) / 1e6; };
    const auto ms = [](auto ns) { return static_cast<double>(ns) / 1e6; };
    out.put("GC generational: allocated ").put(mb(detail::allocated(h.state)), 1).put(" MB, cycles ").put(g.parts).put(" young and ").put(g.wholes);
    out.put(" whole, survived ").put(mb(g.survived), 1).put(" of ").put(mb(g.given), 1).put(" MB, live ").put(mb(r.totals.live_bytes), 1);
    out.put(" MB, pages ").put(r.pages.size()).put("; mark ").put(ms(g.mark_ns), 1).put(" ms, sweep ").put(ms(g.sweep_ns), 1);
    out.put(" ms, longest step ").put(ms(g.longest_ns), 3).put(" ms, longest finish ").put(ms(g.finish_ns), 3).put(" ms, ended at once ").put(g.forced);
    out.put("; stores noted ").put(g.noted).put(", old holders ").put(g.held).put("\n");
    out.put("GC moving: ").put(g.moves).put(" collections of the young, ").put(g.moved).put(" objects moved, ").put(mb(g.moved_bytes), 1);
    out.put(" MB; left where they are for a root ").put(g.rooted).put(", as C has the address ").put(g.loose).put("; ").put(ms(g.move_ns), 1);
    out.put(" ms, the longest ").put(ms(g.longest_move_ns), 3).put(" ms\n");
    snakehead::detail::write_whole(true, out.text);
}

double number_of(const char *name, double otherwise) noexcept
{
    const char *text = std::getenv(name);
    return text == nullptr || *text == '\0' ? otherwise : std::atof(text);
}

void open_generations(Heap &h) noexcept
{
    if (&h != &detail::the_default_heap.heap)
        return;
    Generations &g = h.records->gen;
    g.nursery = static_cast<std::uint64_t>(number_of("SNAKEHEAD_GC_NURSERY", 8) * 1048576);
    g.old_from = static_cast<std::uint64_t>(number_of("SNAKEHEAD_GC_OLD_FROM", 8) * 1048576);
    g.on = g.nursery != 0;  /* (0: collected as without generations) */
    h.state.generational = g.on;
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    g.moving = g.on && number_of("SNAKEHEAD_GC_MOVE", 1) != 0;
#endif
    if (std::getenv("SNAKEHEAD_GC_REPORT") != nullptr)
        std::atexit(report_generations);
}

std::uint64_t cycle_after(const Heap &h, const Records &r) noexcept
{
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    if (r.gen.moving)
        return r.gen.nursery;
#endif
    return r.totals.live_bytes >= r.gen.old_from ? r.gen.nursery : std::max(mark_after(h, r), std::uint64_t{1024});
}

/* No run and no free cell is allocation's any more: their pages are among the young. */
void drop_runs(Heap &h, Records &r) noexcept
{
    for (std::size_t k = 0; k < size_classes; ++k) {
        h.state.classes[k] = detail::SizeClass{};
        r.runs_at[k] = {};
    }
}

void begin_mark(Heap &h, Records &r) noexcept
{
    Generations &g = r.gen;
    detail::State &s = h.state;
    drop_runs(h, r);
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    for (auto &to : g.to)
        to = {};   /* (listed again as they are swept) */
#endif
    r.sweep_number += 1;
    note_stores(h, r, s);
    g.holders.clear();
    if (g.whole)
        g.stored.clear();
    else
        g.holders.swap(g.stored);
    g.cycle.clear();
    g.cycle_larges.clear();
    if (g.whole) {
        for (PageHeader *pg : g.young)
            pg->handed = 0;
        g.young.clear();
        g.young_larges.clear();
        for (auto &pages : r.partial_pages) {
            for (PageHeader *pg : pages)
                pg->listed = 0;
            pages.clear();
        }
#if defined(SNAKEHEAD_GC_GENERATIONAL)
        for (auto &pages : g.sparse) {
            for (PageHeader *pg : pages)
                pg->listed = 0;
            pages.clear();
        }
#endif
        g.cycle = r.pages;
        for (const auto &[a, l] : r.larges)
            g.cycle_larges.push_back(a);
    } else {
        g.cycle.swap(g.young);
        g.cycle_larges.swap(g.young_larges);
#if defined(SNAKEHEAD_DEBUG) || defined(SNAKEHEAD_GC_STRESS)
        for (const PageHeader *pg : g.cycle)
            if (pg->listed == 1) {   /* (allocation would take cells of it that the sweep then frees) */
                snakehead::detail::write_whole(true, "fatal error: a page that the cycle is to sweep waits for allocation\n");
                std::abort();
            }
#endif
    }
    g.runs.clear();
    g.next = 0;
    g.seen.assign(4096, 0);
    g.phase = Phase::marking;
    r.grey.clear();
    r.log.clear();
    r.log_closed = false;
    r.log_turn = true;
    r.log_idle = false;
    r.log_laps = 0;
    r.started_anew = 0;
    log_point(h, r);
    s.partial = nullptr;
    r.root_passes = 0;
    r.promoted_in_mark = false;
    r.keep_snapshot = r.keep_final_done = false;
    r.keep_cursor = 0;
    r.unreached.clear();
    detail::set_marking(h, true);
    s.mark_asked = false;
    Tracer t = marker(h);
    mark_roots(h, r, t);
    g.saw_new = false;
}

void begin_cycle(Heap &h, Records &r, bool whole) noexcept
{
    Generations &g = r.gen;
    const std::uint64_t floor = std::max(g.live_at_whole, std::uint64_t{8} << 20);
    g.whole = whole || r.totals.live_bytes < g.old_from || static_cast<double>(r.totals.live_bytes) >= (1.0 + pace().times) * static_cast<double>(floor);
    g.began = detail::allocated(h.state);
    g.given += g.began - r.allocated_at_cycle;
    r.allocated_at_cycle = g.began;
    r.in_use = r.totals.live_bytes + g.nursery;
    r.room = std::max(g.nursery, r.totals.live_bytes) / 2;
    r.room_end = g.began + r.room;
    g.next = 0;
    if (g.whole)
        g.phase = Phase::clearing;
    else
        begin_mark(h, r);
}

/* p, in an object that was stored into since the last cycle: an old one is traced again. (Its mark stays: allocation may be in its
 * page meanwhile, where an object without a mark is one just made. The same few are noted again and again, a list that grows
 * among them: the table passes by those it has seen lately.) */
void trace_holder(Heap &h, Records &r, const void *p) noexcept
{
    if (detail::entry_of(p) != h.state.id)
        return;  /* (in a frame, or static: a root) */
    const Cell c = cell_of(p);
    if (c.index >= c.page->cells || (c.page->mark[c.word()] & c.bit()) == 0)
        return;
    const auto cell = reinterpret_cast<std::uintptr_t>(c.page) + page_header + c.index * std::size_t{c.page->cell};
    std::uintptr_t &seen = r.gen.seen[(cell >> 4) * 0x9e3779b97f4a7c15ULL >> 52];
    if (seen == cell)
        return;
    seen = cell;
    std::size_t shift = (c.page->shifted[c.word()] & c.bit()) != 0 ? header_after_vtable : 0;
    if (c.page->kind != detail::PageKind::small) {
        const auto large = r.larges.find(cell);
        if (large == r.larges.end())
            return;
        shift = large->second.offset;
    }
    r.gen.held += 1;
    r.grey.push(reinterpret_cast<Object *>(cell + shift));
}

/* The objects made since the mark began and not traced yet, up to `most`. How many; fewer: all of them. */
std::uint64_t trace_new(Heap &h, Records &r, Tracer &t, std::uint64_t most) noexcept
{
    Generations &g = r.gen;
    std::uint64_t n = 0;
    while (!g.new_larges.empty() && n < most) {
        auto *cell = reinterpret_cast<char *>(g.new_larges.back());
        g.new_larges.pop_back();
        if (const auto large = r.larges.find(reinterpret_cast<std::uintptr_t>(cell)); large != r.larges.end()) {
            g.reached_larges += large->second.size;
            t.mark(reinterpret_cast<const Object *>(cell + large->second.offset));
        }
        ++n;
    }
    /* (the ones left are those that allocation is in: one for each class at most) */
    for (std::size_t i = 0; i < g.runs.size() && n < most;) {
        Generations::Run &run = g.runs[i];
        const detail::SizeClass &c = h.state.classes[run.cell / alignment - 1];
        char *const end = c.limit == run.end && c.cursor != c.limit ? c.cursor : run.end;
        for (; run.at < end && n < most; run.at += run.cell, ++n) {
            const Cell at = cell_of(run.at);
            const bool shifted = (at.page->shifted[at.word()] & at.bit()) != 0;
            trace_whole(reinterpret_cast<Object *>(run.at + (shifted ? header_after_vtable : 0)), t);
        }
        if (run.at == run.end) {
            run = g.runs.back();
            g.runs.pop_back();
        } else {
            ++i;
        }
    }
    g.saw_new = false;
    return n;
}

void begin_sweep(Heap &h, Records &r) noexcept
{
    Generations &g = r.gen;
    (void)h;
    for (PageHeader *pg : g.young)
        pg->handed = made_before;
    g.runs.clear();
    g.next = g.next_large = 0;
    g.live = g.objects = 0;
    g.phase = Phase::sweeping;
    r.spare_cap = std::max({r.totals.live_bytes / 4, g.nursery, spare_floor});
}

/* A page with fewer free cells than this part of it waits for a whole cycle: its runs are short, and what is freed there
 * later makes them longer. */
constexpr std::uint32_t least_free = 2;

void sweep_young(Records &r, PageHeader *pg) noexcept
{
    Generations &g = r.gen;
    if (pg->listed == 2 || pg->swept == r.sweep_number)
        return;  /* (vacant, or taken since the mark began) */
    std::uint64_t taken = 0;
    for (std::size_t w = 0; w < bitmap_words; ++w) {
        const std::uint64_t kept = pg->alloc[w] & pg->mark[w];
#if SNAKEHEAD_GC_POISON || defined(SNAKEHEAD_GC_ASAN)
        for (std::uint64_t dead = pg->alloc[w] & ~kept; dead != 0; dead &= dead - 1) {
            char *cell = reinterpret_cast<char *>(pg) + page_header + (w * 64 + static_cast<std::size_t>(std::countr_zero(dead))) * pg->cell;
            unpoison(cell, pg->cell);
            fill_freed(cell, pg->cell);
        }
#endif
        pg->alloc[w] = kept;
        pg->mark[w] = kept;
        pg->shifted[w] &= kept;
        taken += static_cast<std::uint64_t>(std::popcount(kept));
    }
    pg->swept = r.sweep_number;
    pg->handed = 0;
    g.live += (g.whole ? taken : taken - pg->used) * pg->cell;
    g.objects += g.whole ? taken : taken - pg->used;
    pg->used = static_cast<std::uint32_t>(taken);
    if (taken == 0 && pg->listed == 0) {
        pg->listed = 2;
        r.vacant.push_back(pg);
    } else if (taken == 0 && pg->listed == 1) {
        pg->listed = 4;   /* (vacate_listed()) */
        r.emptied += 1;
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    } else if (g.moving) {
        if (pg->listed == 0 && taken <= pg->cells / 4) {
            pg->listed = 1;
            g.sparse[pg->cell / alignment - 1].push_back(pg);
        } else if (taken < pg->cells)
            list_page(r, pg);
#endif
    } else if (taken < pg->cells && (g.whole || (pg->cells - taken) * least_free >= pg->cells))
        list_page(r, pg);
}

void sweep_young_large(Records &r, std::uintptr_t a) noexcept
{
    const auto it = r.larges.find(a);
    if (it == r.larges.end())
        return;  /* (released) */
    const Cell c = cell_of(reinterpret_cast<void *>(a));
    if ((c.page->mark[c.word()] & c.bit()) != 0) {
        r.gen.live += it->second.size;
        r.gen.objects += 1;
        return;
    }
    c.page->alloc[c.word()] &= ~c.bit();
    give_spare(r, reinterpret_cast<void *>(a), it->second.size);
    r.larges.erase(it);
}

/* The next part of the cycle under way, some microseconds of it. */
Status cycle_slice(Heap &h, Records &r, Tracer &t) noexcept
{
    Generations &g = r.gen;
    detail::State &s = h.state;
    switch (g.phase) {
    case Phase::idle:
        break;
    case Phase::clearing: {
        for (int n = 0; n < 16 && g.next < r.pages.size(); ++n) {
            PageHeader *pg = r.pages[g.next++];
            std::memset(pg->mark, 0, sizeof pg->mark);
        }
        if (g.next < r.pages.size())
            break;
        for (const auto &[a, l] : r.larges) {
            const Cell c = cell_of(reinterpret_cast<void *>(a));
            c.page->mark[c.word()] &= ~c.bit();
        }
        begin_mark(h, r);
        break;
    }
    case Phase::marking: {
        std::uint64_t objects = 0, marks = 0;
        bool cut = false;
        if (g.next < g.holders.size()) {
            for (int n = 0; n < 128 && g.next < g.holders.size(); ++n)
                trace_holder(h, r, g.holders[g.next++]);
            break;
        }
        if (!r.log.empty()) {
            drain_log(h, r, t, 256);
            if (g.saw_new)
                g.saw_new = false;
            break;
        }
        if (s.partial != nullptr || !r.grey.empty()) {
            drain_slice(h, r, t, 64, 256, &objects, &marks, &cut);
            break;
        }
        if (trace_new(h, r, t, 64) != 0 || grey_left(h, r))
            break;
        KeepBudget b;
        b.objects = 256;
        b.marks = 1024;
        const std::int64_t before = steady_now(nullptr);
        r.in_box = true;
        const Status st = end_mark(h, r, b);
        r.in_box = false;
        g.saw_new = false;
        g.finish_ns = std::max(g.finish_ns, steady_now(nullptr) - before);
        r.allocated_at_cycle = g.began;
        if (st != Status::ok)
            return st;
        if (!s.marking)
            begin_sweep(h, r);
        break;
    }
    case Phase::sweeping: {
        if (g.next < g.cycle.size()) {
            for (int n = 0; n < 4 && g.next < g.cycle.size(); ++n)
                sweep_young(r, g.cycle[g.next++]);
            break;
        }
        if (g.next_large < g.cycle_larges.size()) {
            for (int n = 0; n < 8 && g.next_large < g.cycle_larges.size(); ++n)
                sweep_young_large(r, g.cycle_larges[g.next_large++]);
            break;
        }
        if (g.whole && !g.trimmed) {
            g.trimmed = true;   /* (once a cycle) */
            r.totals.live_bytes = g.live;
            vacate_listed(r);
            spare_pages(h, r);
        }
        /* (all of them, or a program that lets go of large objects faster keeps ever more) */
        if (!r.leaving.empty() || !r.stale.empty()) {
            if (r.leaving.empty() && trim_stale(r))
                break;
            free_stale(r, 2);
            break;
        }
        g.trimmed = false;
        if (g.whole)
            r.totals.live_bytes = g.live_at_whole = g.live;
        else
            r.totals.live_bytes += g.live;
        r.totals.live_objects = (g.whole ? 0 : r.totals.live_objects) + g.objects;
        r.totals.live_bytes += g.reached_larges;
        g.reached_larges = 0;
        g.survived += g.live;
        (g.whole ? g.wholes : g.parts) += 1;
        r.totals.pages = r.pages.size();
        g.phase = Phase::idle;
        release_empty_blocks(r.blocks, r.block_pages, &r.empty_blocks);
        break;
    }
    }
    return Status::ok;
}

#if defined(SNAKEHEAD_GC_GENERATIONAL)
#include "moving.inc"
#endif

/* As plan_within(). */
void plan_generations(Heap &h, Records &r) noexcept
{
    detail::State &s = h.state;
    if (r.gen.phase == Phase::idle) {
        detail::set_step_at(s, r.allocated_at_cycle + cycle_after(h, r));
    } else {
        const std::uint64_t used = detail::allocated(s) - r.gen.began;
        std::uint64_t quantum = within_quantum;
        for (std::uint64_t late = r.room / 4; quantum > least_quantum && used > late; late *= 2)
            quantum /= 2;
        detail::set_step_at(s, detail::allocated(s) + quantum);
    }
    detail::settle_step(s);
}

Status step_generations(Heap &h, Records &r, std::int64_t ns) noexcept
{
    Generations &g = r.gen;
    detail::State &s = h.state;
    Tracer t = marker(h);
    Status st = Status::ok;
    const std::int64_t start = steady_now(nullptr);
    std::int64_t now = start;
    if (g.phase == Phase::idle && (s.mark_asked || detail::allocated(s) - r.allocated_at_cycle >= cycle_after(h, r))) {
#if defined(SNAKEHEAD_GC_GENERATIONAL)
        if (g.moving) {
            move_young(h, r);
            if (s.mark_asked || whole_due(r))
                begin_cycle(h, r, true);
        } else
#endif
            begin_cycle(h, r, s.mark_asked);
    }
    if (g.phase != Phase::idle) {
        /* what is allocated uses up the room of the cycle, and buys its part of the work, as owed_ns() */
        const double part = static_cast<double>(detail::allocated(s) - std::max(r.allocated_at_step, g.began)) / static_cast<double>(r.room);
        const double owed = part * static_cast<double>(g.whole ? r.in_use : g.nursery) * 0.5;
        ns = std::max(ns, static_cast<std::int64_t>(std::min(owed, 1e12)));
        const bool late = detail::allocated(s) >= r.room_end;
        g.forced += late ? 1 : 0;
        while (g.phase != Phase::idle && st == Status::ok) {
            const bool sweeps = g.phase == Phase::sweeping;
            st = cycle_slice(h, r, t);
            const std::int64_t after = steady_now(nullptr);
            (sweeps ? g.sweep_ns : g.mark_ns) += after - now;
            now = after;
            if (!late && now - start >= ns)
                break;
        }
    }
    r.allocated_at_step = detail::allocated(s);
    g.longest_ns = std::max(g.longest_ns, now - start);
    plan_generations(h, r);
    return st;
}

Status collect_whole(Heap &h, Records &r) noexcept
{
    Generations &g = r.gen;
    Tracer t = marker(h);
    Status st = Status::ok;
    while (g.phase != Phase::idle && st == Status::ok)
        st = cycle_slice(h, r, t);
    if (st == Status::ok)
        begin_cycle(h, r, true);
    while (g.phase != Phase::idle && st == Status::ok)
        st = cycle_slice(h, r, t);
    free_stale(r, -1);
    plan_generations(h, r);
    return st;
}
}  // namespace
#endif

Status collect_within(std::int64_t ns) noexcept
{
    Heap &h = *detail::current;
    if (h.state.unrooted_frames != 0)
        return Status::not_idle;
    Records &r = records(h);
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    if (r.gen.on)
        return step_generations(h, r, ns);
#endif
    return r.test_mode ? collect_step() : fine_box(h, r, ns);
}

Status collect_paced(std::int64_t ns) noexcept
{
    Heap &h = *detail::current;
    if (h.state.unrooted_frames != 0)
        return Status::not_idle;
    Records &r = records(h);
    if (r.test_mode)
        return collect_step();
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    if (r.gen.on)
        return step_generations(h, r, ns);
#endif
    r.paced = true;
    const Status st = fine_box(h, r, std::max(ns, owed_ns(h, r)));
    r.paced = false;
    return st;
}

void cut_steps(bool cut) noexcept
{
    detail::cut_wanted.store(cut, std::memory_order_seq_cst);
}

void postpone_step() noexcept
{
    Heap &h = *detail::current;
    if (h.state.to_step >= 0 && !records(h).test_mode)
        detail::set_step_at(h.state, detail::allocated(h.state) + within_quantum);
    decline_step();
}

Status collect_step() noexcept
{
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    if (Records &r = records(*detail::current); r.gen.on)
        return detail::current->state.unrooted_frames != 0 ? Status::not_idle : step_generations(*detail::current, r, 100'000);
#endif
    const Status st = step_once();
    if (st != Status::not_idle)
        plan_step(*detail::current, records(*detail::current));
    return st;
}

namespace {

Status step_once() noexcept
{
    Heap &h = *detail::current;
    detail::State &s = h.state;
    if (s.unrooted_frames != 0)
        return Status::not_idle;
    Records &r = records(h);
    const std::uint64_t since_step = detail::allocated(s) - r.allocated_at_step;
    r.allocated_at_step = detail::allocated(s);
    /* a part of the promotion walk, if any waits */
    if (walk_pending(h, r)) [[unlikely]]
        walk_some(h, r, r.test_mode ? 1 : 256, 1024);
    if (s.sweeping) {
        /* A few pages: about one per 4 KiB allocated since the last step, at least 16. */
        /* doubled every 16 steps of one sweep, as a mark's budget is */
        std::int64_t pages = since_step / 4096 > 16 ? static_cast<std::int64_t>(since_step / 4096) : 16;
        if (!r.test_mode) {
            pages <<= (r.sweep_steps / 16 < 24 ? r.sweep_steps / 16 : 24);
            r.sweep_steps += 1;
        }
        sweep_some(h, r, r.test_mode ? 1 : pages);
        return Status::ok;
    }
    if (!s.marking) {
        if (!mark_due(h, r))
            return Status::ok;
        start_mark(h, r);
    }
    Tracer t = marker(h);
    /* Paced by allocation: about one object traced per 16 bytes allocated, at least 256. A finish
     * that hands kept objects over leaves the mark open; the step goes on with what is left
     * of its budget, tracing what they reach and handing over the next ones (one finish a
     * step kept the mark open a step per dropped generator), but runs at most one pass over the
     * roots and the rescans (the finish's long part). */
    std::uint64_t budget = r.test_mode ? 1 : (since_step / 16 > 256 ? since_step / 16 : 256);
    /* What the program allocates meanwhile is grey too (new objects, and what the barrier logs
     * for their fields), and may outrun that: the budget doubles every 16 steps of one mark, up
     * to the whole heap's worth at once. */
    if (!r.test_mode) {
        const std::uint32_t doublings = r.mark_steps / 16 < 24 ? r.mark_steps / 16 : 24;
        budget <<= doublings;
        r.mark_steps += 1;
    }
    std::uint64_t logged = 0;
    std::uint64_t traced = 0;
    for (;;) {
        const std::uint64_t n = drain(h, r, t, static_cast<std::int64_t>(budget));
        logged += r.drain_logged;
        traced += r.drain_traced;
        budget -= n < budget ? n : budget;
        if (grey_left(h, r))
            break;
        KeepBudget b;
        b.objects = budget;
        b.marks = unbounded;
        const Status st = finish_mark(h, r, b);
        if (!s.marking || st != Status::ok)
            return st;
        traced += budget - b.objects;
        budget = b.objects;
        if (budget == 0 || b.retraced)
            break;
    }
    log_lap(h, r, logged, traced);
    return Status::ok;
}

}  // namespace

Object *take_kept() noexcept
{
    auto &kept = records(*detail::current).kept;
    if (kept.empty())
        return nullptr;
    Object *o = kept.back();
    kept.pop_back();
    return o;
}

std::size_t kept_count() noexcept
{
    return records(*detail::current).kept.size();
}

Object *next_keeper(std::size_t &cursor) noexcept
{
    const auto &rs = records(*detail::current).rescans;
    while (cursor < rs.size()) {
        Object *o = rs[cursor++];
        const Type *type = o->type;
        if (type != nullptr && type->keep != nullptr && type->keep(o))
            return o;
    }
    return nullptr;
}

Status collect() noexcept
{
    Heap &h = *detail::current;
    if (h.state.unrooted_frames != 0)
        return Status::not_idle;
    Records &r = records(h);
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    if (r.gen.on)
        return collect_whole(h, r);
#endif
    if (h.state.id != 0)
        walk_all(h, r);
    sweep_some(h, r, -1);  /* a sweep under way first */
    if (h.state.sweeping)
        return Status::ok;  /* (it waits for other mutators' acknowledgement: nothing more now) */
    if (!h.state.marking)
        start_mark(h, r);
    Status st = Status::ok;
    /* A finish that handed over kept objects leaves the mark open for the steps to trace
     * what they reach; repeat until it ends. */
    while (h.state.marking) {
        Tracer t = marker(h);
        drain(h, r, t, -1);
        KeepBudget b;
        b.objects = unbounded;
        b.marks = unbounded;
        st = finish_mark(h, r, b);
    }
    sweep_some(h, r, -1);
    return st;
}

namespace {

/* A class's cells not handed out yet (from its cursor to its limit) onto its
 * free list, as a sweep frees cells: so that adopt_heap() keeps them. */
template <class C>
void free_rest(C &c, std::size_t cell) noexcept
{
    while (c.cursor != nullptr && static_cast<std::size_t>(c.limit - c.cursor) >= cell) {
        char *p = c.limit - cell;
        c.limit = p;
        unpoison(p, cell);
        *reinterpret_cast<void **>(p) = c.free;
        c.free = p;
        fill_freed(p + sizeof(void *), cell - sizeof(void *));
    }
    c.cursor = c.limit = nullptr;
}

/* The last cell of a free list (null: empty). */
void *tail_of(void *p) noexcept
{
    if (p == nullptr)
        return nullptr;
    while (*static_cast<void **>(p) != nullptr)
        p = *static_cast<void **>(p);
    return p;
}

/* The free list `head` .. `tail` (tail found when null) in front of `*into`. */
void splice(void **into, void *head, void *tail) noexcept
{
    if (head == nullptr)
        return;
    if (tail == nullptr)
        tail = tail_of(head);
    *static_cast<void **>(tail) = *into;
    *into = head;
}

/* The side table names `id` as the heap of n pages from pg (the bits besides
 * the id kept: the pages after a run's first stay continuations). */
void retag(PageHeader *pg, std::size_t n, std::uint16_t id) noexcept
{
    const std::size_t first = (reinterpret_cast<std::uintptr_t>(pg) - detail::space_base.load(std::memory_order_relaxed)) / page_size;
    for (std::size_t i = 0; i < n; ++i) {
        auto&& e = side_entry(first + i);   // (a reference where there is no atomic_ref)
        const std::uint16_t old = e.load(std::memory_order_relaxed);
        e.store(static_cast<std::uint16_t>((old & ~id_mask) | id), std::memory_order_release);
    }
}

/* Every object of a page marked (adopted during a mark). */
void mark_all(PageHeader *pg) noexcept
{
    for (std::size_t w = 0; w < bitmap_words; ++w)
        pg->mark[w] = pg->alloc[w];
}

/* seal_heap(): what holds no object goes back to the range now, on the thread
 * that used the heap, instead of going over to the heap that adopts it, which
 * would keep it (a program that never collects never gives it back): the spares,
 * the pages of medium cells with no cell taken, and the pages of small cells
 * with no object. Called once the sweep is done. */
void trim_sealed(Heap &h, Records &r) noexcept
{
    retire_runs(h, r);
    for (auto &[size, blocks] : r.spares)
        for (void *p : blocks) {
            r.stale.push_back({p, size});
            r.stale_bytes += size;
        }
    r.spares.clear();
    r.reusable_bytes = 0;
    free_stale(r, -1);
    release_empty_blocks(r.blocks, r.block_pages, &r.empty_blocks);
    const auto empty = [](const PageHeader *pg) noexcept {
        if (pg->bits.load(std::memory_order_acquire) != nullptr)
            return false;
        for (std::size_t w = 0; w < bitmap_words; ++w)
            if (pg->alloc[w] != 0)
                return false;
        return true;
    };
    bool any = false;
    for (const PageHeader *pg : r.pages)
        any = any || empty(pg);
    if (!any)
        return;
    for (std::size_t k = 0; k < size_classes; ++k) {
        detail::SizeClass &c = h.state.classes[k];
        void **link = &c.free;
        while (*link != nullptr) {
            void *cell = *link;
            if (empty(detail::page_of(cell)))
                *link = *static_cast<void **>(cell);
            else
                link = static_cast<void **>(cell);
        }
        if (c.limit != nullptr && empty(detail::page_of(c.limit - 1)))
            c.cursor = c.limit = nullptr;
    }
    for (auto &v : r.partial_pages)
        v.erase(std::remove_if(v.begin(), v.end(), empty), v.end());
    std::size_t kept = 0;
    for (PageHeader *pg : r.pages) {
        if (empty(pg))
            release_pages(pg, 1, false);
        else
            r.pages[kept++] = pg;
    }
    r.pages.resize(kept);
    r.vacant.clear();  /* (all of them empty: gone) */
    r.sweep_next = r.sweep_end = kept;
    r.totals.pages = kept;
}

}  // namespace

Status seal_heap() noexcept
{
    Heap &h = *detail::current;
    if (h.state.unrooted_frames != 0)
        return Status::not_idle;
    if (h.records == nullptr)
        return Status::ok;  /* nothing was ever allocated in it */
    Status st = collect();
    if (st != Status::ok)
        return st;
    Records &r = *h.records;
    sweep_some(h, r, -1);
    trim_sealed(h, r);
    for (std::size_t k = 0; k < size_classes; ++k) {
        free_rest(h.state.classes[k], (k + 1) * alignment);
        r.free_tail[k] = tail_of(h.state.classes[k].free);
    }
    for (std::size_t k = 0; k < medium_classes; ++k) {
        free_rest(r.blocks[k], medium_cell(k));
        r.block_tail[k] = tail_of(r.blocks[k].free);
    }
    r.sealed = true;
    return Status::ok;
}

Status adopt_heap(Heap &from) noexcept
{
    Heap &h = *detail::current;
    if (&from == &h)
        return Status::not_idle;
    if (from.records == nullptr)
        return Status::ok;  /* nothing to adopt */
    Records &f = *from.records;
    detail::State &fs = from.state;
    if (fs.marking || fs.sweeping || fs.unrooted_frames != 0 || f.root_list.next != &f.root_list ||
        !f.root_tracers.empty())
        return Status::not_idle;
    Records &r = records(h);
    detail::State &s = h.state;
    if (s.id == 0 || fs.id == 0)
        return Status::out_of_memory;  /* (no id: a heap the side table cannot name) */
    const bool sealed = f.sealed;
    retire_runs(from, f);  /* (sealed: again, as it may have allocated since) */
    if (!sealed) {
        for (std::size_t k = 0; k < size_classes; ++k)
            free_rest(fs.classes[k], (k + 1) * alignment);
        for (std::size_t k = 0; k < medium_classes; ++k)
            free_rest(f.blocks[k], medium_cell(k));
    }
    const bool marking = s.marking;
    /* the pages: the side table names this heap, their sweep is this heap's last
     * (so a sweep under way does not judge them), and during a mark their
     * objects are marked */
    for (PageHeader *pg : f.pages) {
        retag(pg, 1, s.id);
        pg->swept = r.sweep_number;
        if (marking)
            mark_all(pg);
    }
    for (PageHeader *pg : f.block_pages) {
        retag(pg, 1, s.id);
        pg->swept = r.sweep_number;
        if (marking)
            mark_all(pg);
    }
    for (auto &[a, l] : f.larges) {
        if (l.size > medium_max) {
            PageHeader *pg = detail::page_of(reinterpret_cast<void *>(a));
            retag(pg, pg->run_pages, s.id);
            pg->swept = r.sweep_number;
            if (marking)
                mark_all(pg);
        }
        r.larges[a] = Large{l.size, l.offset, r.sweep_number};
    }
    r.pages.insert(r.pages.end(), f.pages.begin(), f.pages.end());
    r.block_pages.insert(r.block_pages.end(), f.block_pages.begin(), f.block_pages.end());
    r.vacant.insert(r.vacant.end(), f.vacant.begin(), f.vacant.end());
    f.vacant.clear();
    /* the free cells: each list in front of this heap's */
    for (std::size_t k = 0; k < size_classes; ++k) {
        splice(&s.classes[k].free, fs.classes[k].free, sealed ? f.free_tail[k] : nullptr);
        fs.classes[k] = detail::SizeClass{};
        r.partial_pages[k].insert(r.partial_pages[k].end(), f.partial_pages[k].begin(), f.partial_pages[k].end());
        f.partial_pages[k].clear();
    }
    for (std::size_t k = 0; k < medium_classes; ++k) {
        splice(&r.blocks[k].free, f.blocks[k].free, sealed ? f.block_tail[k] : nullptr);
        f.blocks[k] = detail::BlockClass{};
    }
    /* the spares, and the stale ones on their way back: a run's pages named this
     * heap too (else a spare taken for a large object here keeps the job heap's id,
     * and the mark passes it by), and the spares kept under this heap's cap */
    for (auto &[size, blocks] : f.spares)
        for (void *p : blocks) {
            if (size > medium_max) {
                PageHeader *pg = detail::page_of(p);
                retag(pg, pg->run_pages, s.id);
            }
            if (r.reusable_bytes + size <= r.spare_cap) {
                r.spares[size].push_back(p);
                r.reusable_bytes += size;
            } else {
                r.stale.push_back({p, size});
                r.stale_bytes += size;
            }
        }
    for (auto &[p, size] : f.stale) {
        if (size > medium_max) {
            PageHeader *pg = detail::page_of(p);
            retag(pg, pg->run_pages, s.id);
        }
        r.stale.push_back({p, size});
        r.stale_bytes += size;
    }
    r.empty_blocks += f.empty_blocks;
    r.rescans.insert(r.rescans.end(), f.rescans.begin(), f.rescans.end());
    r.finalizables.insert(r.finalizables.end(), f.finalizables.begin(), f.finalizables.end());
    r.kept.insert(r.kept.end(), f.kept.begin(), f.kept.end());
    r.ids.take(f.ids);  /* (different memory: no key is in both) */
    r.totals.live_objects += f.totals.live_objects;
    r.totals.live_bytes += f.totals.live_bytes;
    r.totals.pages = r.pages.size();
    owner(s.id).content.store(true, std::memory_order_relaxed);
    /* `from` is empty: destroying it gives back its id alone */
    f.pages.clear();
    f.block_pages.clear();
    f.larges.clear();
    f.spares.clear();
    f.stale.clear();
    f.rescans.clear();
    f.finalizables.clear();
    f.kept.clear();
    f.ids.clear();
    f.reusable_bytes = f.stale_bytes = 0;
    f.empty_blocks = 0;
    f.totals = Stats{};
    f.sealed = false;
    return Status::ok;
}

void set_test_mode(bool on) noexcept
{
    Heap &h = *detail::current;
    Records &r = records(h);
    r.test_mode = on;
}

Stats stats() noexcept
{
    const Records &r = records(*detail::current);
    Stats st = r.totals;
    st.spare_bytes = r.reusable_bytes + r.stale_bytes;
    return st;
}

/* -- time-boxed collection ------------------------------------------------------- */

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
    if (mine.slice_larges == 0)
        mine.slice_larges = 1;
    if (mine.slice_frees == 0)
        mine.slice_frees = 1;
    if (mine.log_entries == 0)
        mine.log_entries = 1;
    /* (written so that NaN fails the test and takes the safe end) */
    if (!(mine.heap_limit >= 1.0))
        mine.heap_limit = 1.0;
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
#if defined(SNAKEHEAD_GC_GENERATIONAL)
    if (r.gen.on) {
        const std::int64_t before = steady_now(nullptr);
        const Status done = step_generations(h, r, std::max<std::int64_t>(deadline_ns - before, 0));
        rep.used_ns = steady_now(nullptr) - before;
        rep.idle = r.gen.phase == detail::Generations::Phase::idle;
        if (report != nullptr)
            *report = rep;
        return done;
    }
#endif
    const std::int64_t start = read_clock(r);
    rep.box_ns = saturating_add(deadline_ns, start == int64_min ? int64_max : -start);
    /* what collect_step() paces by starts from here */
    r.allocated_at_step = detail::allocated(s);
    Tracer t = marker(h);
    Status st = Status::ok;
    std::int64_t now = start;
    r.in_box = true;
    bool first = r.paced;  /* (a paced step does something, however late the clock says it is) */
    while ((now < deadline_ns || first || (r.paced && out_of_room(h, r))) &&
           !(r.within && detail::cut_wanted.load(std::memory_order_relaxed))) {
        first = false;
        std::uint64_t done = 0;
        std::uint64_t marks = 0;
        if (walk_pending(h, r)) [[unlikely]] {
            /* a slice of the promotion walk */
            done = walk_some(h, r, r.settings.slice_objects, r.settings.slice_marks);
            rep.objects_walked += done;
        } else if (s.sweeping) {
            if (!sweep_open(h, r))
                break;  /* (waits for other mutators' acknowledgement) */
            /* a few stale spares back to the system (each free may wait on the
             * system allocator: their own small budget), then a slice of large
             * objects while any are left, else of pages */
            const auto released = r.within && trim_stale(r) ? 0 : static_cast<std::uint64_t>(free_stale(r, r.settings.slice_frees));
            rep.spares_released += released;
            if (released > rep.most_released_in_slice)
                rep.most_released_in_slice = static_cast<std::uint32_t>(released);
            std::uint64_t freed = 0;
            const auto larges = static_cast<std::uint64_t>(sweep_larges(r, r.settings.slice_larges, &freed));
            if (larges > 0) {
                rep.larges_swept += larges;
                rep.larges_freed += freed;
                if (larges > rep.most_larges_in_slice)
                    rep.most_larges_in_slice = static_cast<std::uint32_t>(larges);
            } else {
                const std::size_t before = r.sweep_next;
                for (std::uint32_t k = 0; k < r.settings.slice_pages && r.sweep_next < r.sweep_end; ++k)
                    sweep_page(h, r, r.pages[r.sweep_next++]);
                done = r.sweep_next - before;
                rep.pages_swept += done;
            }
            end_sweep(h, r);
        } else if (s.marking && !r.log.empty() &&
                   (r.log_turn || (r.grey.empty() && s.partial == nullptr))) {
            /* a slice of the barrier's log; the next slice, of this box or of the next, is
             * the grey objects' if any wait, so that a log the stores keep full does not
             * hold the trace up (log_lap() is what makes sure of it) */
            marks = drain_log(h, r, t, r.settings.slice_marks);
            rep.log_marked += marks;
            r.log_turn = false;
        } else if (s.marking && grey_left(h, r)) {
            bool cut = false;
            r.log_turn = true;
            drain_slice(h, r, t, r.settings.slice_objects, r.settings.slice_marks, &done, &marks, &cut);
            rep.objects_traced += done;
            rep.references_marked += marks;
            rep.pieces += cut ? 1 : 0;
        } else if (s.marking) {
            /* uncut: the mark's finish, then the sweep's start. A finish that hands over kept
             * objects traces what they reach within a slice's budget and leaves the mark
             * open: the next slices trace the rest, a later finish hands over the next ones, and
             * a later pass ends it. Every finish counts in the report. */
            KeepBudget b;
            b.objects = r.settings.slice_objects;
            b.marks = r.settings.slice_marks;
            st = end_mark(h, r, b);
            const std::int64_t finished = read_clock(r);
            rep.finishes += 1;
            rep.objects_handed_over += b.handed;
            rep.finish_mark_ns += finished - now;
            if (finished - now > rep.longest_finish_ns)
                rep.longest_finish_ns = finished - now;
            if (s.marking) {
                now = finished;
                if (st != Status::ok)
                    break;
                continue;
            }
            start_sweep(h, r);
            const std::int64_t swept = read_clock(r);
            rep.finished_mark = true;
            rep.sweep_start_ns = swept - finished;
            now = swept;
            if (st != Status::ok)
                break;
            continue;
        } else if (mark_due(h, r)) {
            if (r.within && take_back_some(h, 4)) {
                now = read_clock(r);
                continue;
            }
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
    r.in_box = false;
    log_lap(h, r, rep.log_marked, rep.objects_traced + rep.pieces);
    rep.log_closed = r.log_closed;
    rep.used_ns = now - start;
    rep.idle = !s.sweeping && !s.marking && !mark_due(h, r) && !walk_pending(h, r);
    /* (a deadline already past is a box of 0, not an overrun) */
    rep.overrun = rep.used_ns > saturating_add(rep.box_ns > 0 ? rep.box_ns : 0, r.settings.overrun_margin_ns);
    if (report != nullptr)
        *report = rep;
    return st;
}

std::uint64_t allocated_bytes() noexcept
{
    const detail::State &s = detail::current->state;
    std::uint64_t ahead = 0;   /* (what the runs count of cells that no object was made in yet) */
    for (const detail::SizeClass &c : s.classes)
        ahead += static_cast<std::uint64_t>(c.limit - c.cursor);
    return detail::allocated(s) - ahead;
}

std::uint64_t allocated_since_mark() noexcept
{
    return detail::allocated(detail::current->state) - records(*detail::current).allocated_at_cycle;
}

bool over_heap_limit() noexcept
{
    const Heap &h = *detail::current;
    const Records &r = records(*detail::current);
    if (own_pressure(h, r) > 1.0)
        return true;
    /* the shared heap over its limit L_s, while its cycle waits for this heap's mark (N5) */
    return owes_mark(h) && pressure_of_shared() > 1.0;
}

double heap_pressure() noexcept
{
    const Heap &h = *detail::current;
    const Records &r = records(*detail::current);
    const double own = own_pressure(h, r);
    if (owes_mark(h)) {
        const double of_shared = pressure_of_shared();
        return own > of_shared ? own : of_shared;
    }
    return own;
}

LogStats log_stats() noexcept
{
    const Records &r = records(*detail::current);
    LogStats st = r.log_stats;
    /* (every chunk under the top one is full; the top one's count is the cursor's) */
    const detail::State &s = detail::current->state;
    if (!r.log.empty())
        st.entries = (r.log.chunks - 1) * chunk_items +
                     (r.log_closed ? r.log.top->count : static_cast<std::size_t>(s.log_cursor - r.log.top->items));
    return st;
}

}  // namespace snakehead::gc

#include "world.inc"
#endif
