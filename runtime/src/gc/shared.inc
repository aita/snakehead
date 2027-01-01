// SPDX-License-Identifier: MIT
/*
 * The shared heap, the store entry, promotion and a region's end (shared.hpp):
 * part of gc.cpp, which includes it.
 *
 * What is where:
 *
 * - **Bits.** A page's bits beside its allocation and mark bitmaps, made when
 *   the page first needs them (every page of the shared space has them): which
 *   cells are promoted (`shared`), which of those the walk has handled
 *   (`scanned`; a promotion is one atomic set of `shared`, so a promoted object
 *   reads as not scanned until the walk says otherwise), the shared cycle's
 *   mark (`smark`; for a region-bound or local object: reached by the cycle),
 *   which are local, and which promoted ones the last cycle found unreached
 *   (`dead`, until their region takes them back).
 * - **Owner.** One record per heap id, living on after the heap when the region
 *   ended with objects still referred to: the promotion queue, the grey objects
 *   its threads shaded for the shared cycle, the inbound set, the epoch its
 *   mutator acknowledged, and after its end its pages.
 * - **Shared.** The shared space's pages and the cycle's state. The cycle's
 *   tracing and sweep run on one thread at a time, at the boundary.
 *
 * Locks: an Owner's lock guards its queue, grey buffer, inbound sets and page
 * list; the Shared lock guards the shared space's page lists, its large
 * objects' cells and its registries. Neither is held while tracing, and they
 * nest only Shared inside none and Owner inside none (never one inside the
 * other).
 */

#include <unordered_set>

namespace snakehead::gc {

namespace detail {

struct Bits {
    /* T7's locks, a word for each cell: first, where lock_byte() (shared.hpp) looks for them */
    std::atomic<LockWord> locks[page_size / least_cell];
    std::atomic<std::uint64_t> shared[bitmap_words];
    std::atomic<std::uint64_t> scanned[bitmap_words];
    std::atomic<std::uint64_t> smark[bitmap_words];
    std::atomic<std::uint64_t> local[bitmap_words];
    std::atomic<std::uint64_t> dead[bitmap_words];
    /* concurrent marking (world.inc): what the object refers to was shaded for
     * the cycle under way, by its trace or before its first change; written
     * under the object's lock byte */
    std::atomic<std::uint64_t> traced[bitmap_words];
    /* and an array's trace is partway: before its elements move, asked how far (shared_mark_reached()) */
    std::atomic<std::uint64_t> begun[bitmap_words];
    /* a promoted object's header is after a vtable pointer (PageHeader::shifted
     * is its owner's alone to read) */
    std::atomic<std::uint64_t> offset[bitmap_words];
    /* the last ended mark (g_marks) this page's bits were settled for: smark and
     * traced cleared, dead made of them (settle_page(); under the owner's lock) */
    std::atomic<std::uint64_t> settled;
    /* test mode (verify_shared_mark()): smark, set aside */
    std::uint64_t *saved;
};

static_assert(offsetof(Bits, locks) == 0);

constinit std::atomic<bool> shared_marking{false};
constinit std::atomic<bool> several_threads{true};

#if defined(SNAKEHEAD_GC_MUTANTS)
int mutant = 0;
int mutant2 = 0;
void (*store_hook)() noexcept = nullptr;
void (*local_store_hook)() noexcept = nullptr;

void run_local_store_hook() noexcept
{
    void (*hook)() noexcept = local_store_hook;
    local_store_hook = nullptr;
    hook();
}
#endif

}  // namespace detail

namespace {

using detail::Bits;
using detail::cont_bit;
using detail::first_heap_id;

/* A part of the design left out, for the tests that show each part is needed
 * (tests/test_gc_promotion.cpp; the numbers are the model's). */
#if defined(SNAKEHEAD_GC_MUTANTS)
#define SNAKEHEAD_GC_MUT(n) (detail::mutant == (n) || detail::mutant2 == (n))
#else
#define SNAKEHEAD_GC_MUT(n) false
#endif

constexpr std::uint64_t idle_epoch = ~std::uint64_t{0};

/* PageHeader::handed of a page a thread's end handed over (hand_over()): its free
 * cells are nobody's to allocate, and the page goes back once nothing in it is
 * live. */
constexpr std::uint8_t handed_whole = 2;

enum : std::uint8_t { owner_free = 0, owner_live = 1, owner_ended = 2 };

struct Owner {
    std::mutex lock;
    std::atomic<std::uint8_t> phase{owner_free};
    std::atomic<std::uint32_t> tag{0};
    /* the epoch its mutator acknowledged last (idle: none is running) */
    std::atomic<std::uint64_t> ack{idle_epoch};
    /* the shared cycle its last finished mark began in */
    std::atomic<std::uint64_t> acked_cycle{0};
    std::atomic<bool> apart{false};            /* State::apart: no cycle waits for its marks */
    /* whether the heap ever held anything a mark could find a shared object through */
    std::atomic<bool> content{false};
    std::atomic<bool> dead_pending{false};
    std::atomic<std::size_t> queued{0};        /* queue.size() */
    std::atomic<std::size_t> inbound_count{0}; /* inbound.size() */
    /* under the lock: */
    std::vector<Object *> queue;               /* promoted, for the walk */
    detail::Stack grey;                        /* shaded for the shared cycle by its threads */
    std::unordered_set<Object *> inbound;      /* region-bound and local objects shared objects refer to */
    std::unordered_set<Object *> added;        /* into inbound since the cycle under way started */
    std::vector<Object *> reached;             /* of them, what the cycle under way reached */
    std::vector<PageHeader *> bits_pages;      /* its pages that have Bits */
    std::atomic<RootCell *> released{nullptr};  /* its roots other threads let go of (T6) */
    std::size_t settle_next = 0;               /* of them, how far the last mark's settling is */
    std::size_t back_next = 0;                 /* and how far take_back_some() is (0: at none) */
    /* after its end (the boundary's thread only): */
    std::vector<PageHeader *> ended_pages;
    std::uint64_t end_cycle = 0;               /* the cycle counter at its end */
    std::uint64_t release_epoch = 0;
    std::uint64_t untombstoned = 0;            /* references into it the cycle under way could not overwrite */
    bool tombstoned = false;                   /* a cycle begun after its end finished with none left */
    bool cycled = false;                       /* a cycle begun after its end finished */
};

std::atomic<Owner *> g_owners[detail::id_mask + 1];

Owner &owner(std::uint16_t id) noexcept
{
    return *g_owners[id].load(std::memory_order_acquire);
}

/* A record's lock, taken and let go by hand. */
void lock_owner(Owner &w) noexcept { w.lock.lock(); }
void unlock_owner(Owner &w) noexcept { w.lock.unlock(); }

/* The acknowledgement: the epoch, and the mutators that said they are running. */
constinit std::atomic<std::uint64_t> g_epoch{1};
constinit std::atomic<std::uint32_t> g_mutators{0};
/* The shared cycles started so far. */
constinit std::atomic<std::uint64_t> g_cycle{0};
/* The marks whose bits are to be settled, or were (settle_page()). */
constinit std::atomic<std::uint64_t> g_marks{0};
/* The shared cycles whose mark has ended: at each, the pages the heaps were
 * allocating from go back to the shared space (for its sweep), and a heap that
 * finds the count changed forgets the cells it held. */
constinit std::atomic<std::uint64_t> g_shared_stamp{0};

struct Counters {
    std::atomic<std::uint64_t> allocated_bytes{0};
    std::atomic<std::uint64_t> promoted_bytes{0};
    std::atomic<std::uint64_t> promoted_at_store{0};
    std::atomic<std::uint64_t> promoted_by_walk{0};
    std::atomic<std::uint64_t> promoted_by_load{0};
    std::atomic<std::uint64_t> promoted_overwritten{0};
    std::atomic<std::uint64_t> demoted_objects{0};
    std::atomic<std::uint64_t> inbound_added{0};
    std::atomic<std::uint64_t> tombstones{0};
    std::atomic<std::uint64_t> mixed_pages{0};
    std::atomic<std::uint64_t> violations{0};
    std::atomic<std::uint64_t> raced_stores{0};
    std::atomic<std::uint64_t> live_bytes{0};
    std::atomic<std::uint64_t> live_objects{0};
};
constinit Counters g_counters;

enum class SharedPhase : std::uint8_t { idle, marking, sweeping };

/* An array partway traced by the concurrent marking, and the element it goes on from: a
 * list's node. */
struct Partway {
    Partway *next;      /* in the pool, or in a tracer's own list */
    Partway *chained;   /* in Shared::begun, until the mark ends */
    Object *object;
    std::size_t from;           /* (under the object's lock, as the next) */
    std::uint32_t anew;         /* how many times it was started anew */
};
/* How many times in one mark the trace of an array may start anew (mark_again()). */
inline constexpr std::uint32_t anew_most = 4;
inline constexpr std::size_t begun_chains = 1024;

struct Shared {
    std::mutex lock;
    /* the shared space (under the lock) */
    std::vector<PageHeader *> pages;        /* small cells */
    std::vector<PageHeader *> block_pages;  /* medium cells */
    std::vector<PageHeader *> runs;
    std::vector<PageHeader *> avail[size_classes];  /* small pages with free cells no heap holds */
    detail::BlockClass blocks[medium_classes];
    std::vector<Object *> finalizables;
    std::vector<std::pair<RootTracerFn, void *>> root_tracers;
    Root cells{&cells, &cells, nullptr};    /* the RootCells of ended threads (read in a stop) */
    std::atomic<RootCell *> released{nullptr};
    std::vector<std::uint16_t> ended;       /* owners waiting for their pages' release */
    std::uint64_t page_count = 0;
    SharedSettings settings;
    /* the cycle (the boundary's thread) */
    std::atomic<SharedPhase> phase{SharedPhase::idle};
    detail::Stack grey;
    /* concurrent marking (shared_mark_some()), where several threads trace: grey is their
     * pool, under this lock, with the arrays partway traced and where each goes on */
    std::atomic<LockWord> pool{lock_free};
    Partway *partway = nullptr;
    /* every array partway traced in this mark, by its address: where a change finds how far its trace is */
    std::atomic<Partway *> begun[begun_chains] = {};
    std::uint32_t tracers = 0;
    std::uint64_t sweep_number = 0;
    std::size_t sweep_next = 0;     /* over pages, then block_pages, then runs */
    std::uint64_t sweep_objects = 0;
    std::uint64_t sweep_bytes = 0;
    std::atomic<std::uint64_t> promoted_live_objects{0};  /* at the last mark's end */
    std::atomic<std::uint64_t> promoted_live_bytes{0};
    std::atomic<bool> settling{false};        /* pages are left whose bits are the last mark's still */
    bool any_held = false;                    /* a heap took a page of `pages` to allocate from */
    std::atomic<std::uint64_t> at_cycle{0};   /* allocated and promoted bytes when the last mark ended */
    std::uint64_t cycles = 0;
    std::uint64_t handed_pages = 0;
    std::uint64_t released_regions = 0;
};

Shared &shared() noexcept
{
    /* never destroyed: heaps of static storage end after it would be */
    static Shared &s = *new Shared;
    return s;
}

void lock_space(Shared &s) noexcept { s.lock.lock(); }
void unlock_space(Shared &s) noexcept { s.lock.unlock(); }

/* h the current heap, until leave_heap() of what this gives. */
Heap *enter_heap(Heap &h) noexcept
{
    Heap *const outer = detail::current;
    detail::current = &h;
    return outer;
}
void leave_heap(Heap *outer) noexcept { detail::current = outer; }

thread_local Fault g_fault;

Access refuse(Access access, const Object *o, std::uint16_t id) noexcept
{
    g_fault = Fault{};
    g_fault.access = access;
    g_fault.heap = id;
    Owner *w = g_owners[id].load(std::memory_order_acquire);
    g_fault.tag = w != nullptr ? w->tag.load(std::memory_order_relaxed) : 0;
    g_fault.object = o;
    return access;
}

/* -- bits ------------------------------------------------------------------------ */

std::size_t page_index(const PageHeader *pg) noexcept
{
    return (reinterpret_cast<std::uintptr_t>(pg) - detail::space_base.load(std::memory_order_relaxed)) / page_size;
}

Bits *bits_of(const PageHeader *pg) noexcept
{
    return pg->bits.load(std::memory_order_acquire);
}

/* The page's bits, made now if it has none. `id` is the page's heap. */
Bits *ensure_bits(PageHeader *pg, std::uint16_t id) noexcept
{
    Bits *b = pg->bits.load(std::memory_order_acquire);
    if (b != nullptr)
        return b;
    auto *made = static_cast<Bits *>(std::calloc(1, sizeof(Bits)));
    if (made == nullptr)
        std::abort();  /* (as running out of memory for the records does) */
    made->settled.store(g_marks.load(std::memory_order_acquire), std::memory_order_relaxed);
    if (pg->bits.compare_exchange_strong(b, made, std::memory_order_acq_rel, std::memory_order_acquire)) {
        if (id != shared_id) {
            Owner &w = owner(id);
            std::lock_guard<std::mutex> g(w.lock);
            w.bits_pages.push_back(pg);
        }
        return made;
    }
    std::free(made);
    return b;
}

/* The page's promoted objects that a shared cycle found unreached are the region's own again. */
void take_back_page(PageHeader *pg) noexcept
{
    Bits *b = bits_of(pg);
    std::uint64_t n = 0;
    for (std::size_t i = 0; i < bitmap_words; ++i) {
        if (b->dead[i].load(std::memory_order_acquire) == 0)
            continue;
        const std::uint64_t d = b->dead[i].exchange(0, std::memory_order_acq_rel);
        if (d == 0)
            continue;
        b->scanned[i].fetch_and(~d, std::memory_order_acq_rel);
        b->shared[i].fetch_and(~d, std::memory_order_acq_rel);
        n += static_cast<std::uint64_t>(std::popcount(d));
    }
    if (n != 0)
        g_counters.demoted_objects.fetch_add(n, std::memory_order_relaxed);
}

/* After a mark's end, before the next: what the mark left in a page of a region becomes what it
 * says. The promoted objects it did not reach are marked for their region to take back,
 * and the mark's bits cleared. Page by page, outside the stop (settle_some()); a promotion
 * in a page not settled yet settles it first. (w is the page's owner, its lock held.) */
void settle_page(Owner &w, PageHeader *pg) noexcept
{
    Bits *b = bits_of(pg);
    const std::uint64_t mark = g_marks.load(std::memory_order_acquire);
    if (b->settled.load(std::memory_order_relaxed) == mark)
        return;
    std::uint64_t live = 0;
    bool any_dead = false;
    for (std::size_t i = 0; i < bitmap_words; ++i) {
        const std::uint64_t m = b->smark[i].load(std::memory_order_acquire);
        if (m != 0)
            b->smark[i].store(0, std::memory_order_relaxed);
        if (b->traced[i].load(std::memory_order_relaxed) != 0)
            b->traced[i].store(0, std::memory_order_relaxed);
        if (b->begun[i].load(std::memory_order_relaxed) != 0)
            b->begun[i].store(0, std::memory_order_relaxed);
        const std::uint64_t sh = b->shared[i].load(std::memory_order_acquire);
        if (sh == 0)
            continue;
        const std::uint64_t of = sh & ~b->dead[i].load(std::memory_order_acquire);
        if ((of & ~m) != 0) {
            b->dead[i].fetch_or(of & ~m, std::memory_order_acq_rel);
            any_dead = true;
        }
        live += static_cast<std::uint64_t>(std::popcount(of & m));
    }
    Shared &s = shared();
    s.promoted_live_objects.fetch_add(live, std::memory_order_relaxed);
    s.promoted_live_bytes.fetch_add(live * (pg->kind == detail::PageKind::run ? std::uint64_t{pg->run_pages} * page_size : pg->cell),
                                    std::memory_order_relaxed);
    if (any_dead && w.phase.load(std::memory_order_acquire) == owner_live)
        w.dead_pending.store(true, std::memory_order_release);
    b->settled.store(mark, std::memory_order_release);
}

/* T6's queues: many threads push, one takes all. */
void push_released(std::atomic<RootCell *> &queue, RootCell *c) noexcept
{
    RootCell *top = queue.load(std::memory_order_relaxed);
    do
        c->released = top;
    while (!queue.compare_exchange_weak(top, c, std::memory_order_release, std::memory_order_relaxed));
}

/* c, let go of, to the queue of where it is linked. */
void send_released(RootCell *c) noexcept
{
    const std::uint16_t home = c->home.load(std::memory_order_acquire);
    push_released(home >= first_heap_id ? owner(home).released : shared().released, c);
}

/* The queue emptied: the cells linked in the region `id` unlinked and freed; with every thread
 * stopped, all of them. One whose region ended meanwhile goes on to where it is now. */
void drain_released(std::atomic<RootCell *> &queue, std::uint16_t id, bool stopped) noexcept
{
    if (queue.load(std::memory_order_relaxed) == nullptr)
        return;
    RootCell *c = queue.exchange(nullptr, std::memory_order_acquire);
    while (c != nullptr) {
        RootCell *const next = c->released;
        if (stopped || c->home.load(std::memory_order_acquire) == id) {
            unlink_root(&c->root);
            std::free(c);
        } else {
            send_released(c);
        }
        c = next;
    }
}

/* Every queue, every thread stopped (the ones of ids no region has now as well). */
void drain_all_released(Shared &s) noexcept
{
    for (std::uint32_t id = first_heap_id; id <= id_mask; ++id) {
        Owner *w = g_owners[id].load(std::memory_order_acquire);
        if (w == nullptr)
            break;
        drain_released(w->released, 0, true);
    }
    drain_released(s.released, 0, true);
}

void free_bits(PageHeader *pg) noexcept
{
    std::free(pg->bits.exchange(nullptr, std::memory_order_acq_rel));
}

void forget_bits(PageHeader *pg) noexcept
{
    const std::uint16_t id = detail::side_entry(page_index(pg)).load(std::memory_order_acquire) & id_mask;
    if (id >= first_heap_id) {
        Owner &w = owner(id);
        std::lock_guard<std::mutex> g(w.lock);
        for (std::size_t i = 0; i < w.bits_pages.size(); ++i)
            if (w.bits_pages[i] == pg) {
                settle_page(w, w.bits_pages.back());  /* (it moves to where the settling may have been) */
                take_back_page(w.bits_pages.back());  /* (and take_back_some()) */
                w.bits_pages[i] = w.bits_pages.back();
                w.bits_pages.pop_back();
                break;
            }
    }
    free_bits(pg);
}

const char *cell_start(const Cell &c) noexcept
{
    return reinterpret_cast<const char *>(c.page) + page_header + c.index * std::size_t{c.page->cell};
}

bool test_bit(const std::atomic<std::uint64_t> *words, const Cell &c) noexcept
{
    return (words[c.word()].load(std::memory_order_acquire) & c.bit()) != 0;
}

/* The same, in the one order of the sequentially consistent operations (a
 * store's second look at its holder, against a promotion: shared.hpp). */
bool test_bit_ordered(const std::atomic<std::uint64_t> *words, const Cell &c) noexcept
{
    return (words[c.word()].load(std::memory_order_seq_cst) & c.bit()) != 0;
}

/* Whether the object o, in a heap's page, is promoted. */
bool promoted(const Object *o) noexcept
{
    const Cell c = cell_of(o);
    const Bits *b = bits_of(c.page);
    return b != nullptr && test_bit(b->shared, c);
}

bool region_bound(const Type *t) noexcept
{
    return t != nullptr && (t->region_bound || t->rescan);
}

/* Whether an entry is that of a page of a heap where objects start. */
bool heap_entry(std::uint16_t e) noexcept
{
    return (e & id_mask) >= first_heap_id && (e & cont_bit) == 0;
}

/* -- shading for the shared cycle ----------------------------------------------- */

/* An object whose type has no trace function: whoever marks it is done with it. */
bool refers_to_nothing(const Type *t) noexcept
{
    return t != nullptr && t->trace == nullptr && t->trace_range == nullptr;
}

/* w |= bits, and what was there: with one thread left (one_thread_left()) in two plain steps. */
std::uint64_t put_bits(std::atomic<std::uint64_t> &w, std::uint64_t bits, std::memory_order order) noexcept
{
    if (one_thread_left()) {
        const std::uint64_t was = w.load(std::memory_order_relaxed);
        w.store(was | bits, std::memory_order_release);
        return was;
    }
    return w.fetch_or(bits, order);
}

/* The same of a word that nobody else writes meanwhile: which of a region's cells are promoted, scanned, or have their header after a vtable
 * pointer. Where every store publishes (the store entry) a region's objects are promoted by its own thread, and taken back
 * by it, or by another while it is blocked; so two plain steps do, however many threads there are. Without the store entry
 * another region's thread may promote one as well. (Others read these words at any time, hence the release: what is said of an object is seen
 * by whoever got it from a store that came after.) */
std::uint64_t put_own_bits(std::atomic<std::uint64_t> &w, std::uint64_t bits) noexcept
{
#if defined(SNAKEHEAD_GC_STORE_ENTRY)
    const std::uint64_t was = w.load(std::memory_order_relaxed);
    w.store(was | bits, std::memory_order_release);
    return was;
#else
    return put_bits(w, bits, std::memory_order_seq_cst);
#endif
}

/* o is shared: marked for the cycle under way, and grey if this call marked it
 * (onto `direct`, the cycle's own stack, or else the calling thread's heap's
 * buffer, which the cycle takes at the boundary). */
void shade(const Object *o, detail::Stack *direct) noexcept
{
    const Cell c = cell_of(o);
    Bits *b = bits_of(c.page);
    if (b == nullptr)
        return;
    /* (marked already, as most are by the end of a mark: seen without the read-modify-write) */
    if ((b->smark[c.word()].load(std::memory_order_acquire) & c.bit()) != 0 ||
        (put_bits(b->smark[c.word()], c.bit(), std::memory_order_acq_rel) & c.bit()) != 0)
        return;
    if (refers_to_nothing(o->type))
        return;  /* (reached, and nothing in it to trace) */
    if (direct != nullptr) {
        direct->push(const_cast<Object *>(o));
        return;
    }
    Heap &h = *detail::current;
    records(h);
    Owner &w = owner(h.state.id);
    std::lock_guard<std::mutex> g(w.lock);
    w.grey.push(const_cast<Object *>(o));
}

bool inbound_keep(std::uint16_t id, const Object *x) noexcept;

/* Shades x if it is a shared object (W1's two halves, W2). */
void shade_if_shared(const Object *x, detail::Stack *direct = nullptr) noexcept
{
    const std::uint16_t e = detail::entry_of(x);
    if (e == shared_id)
        shade(x, direct);
    else if (heap_entry(e) && promoted(x))
        shade(x, direct);
    else if (heap_entry(e) && region_bound(x->type))  /* (what overwrites it may leave it in a frame alone) */
        (void)inbound_keep(e & id_mask, x);
}

/* -- promotion ------------------------------------------------------------------- */

void inbound_add(Owner &w, const Object *x) noexcept
{
    if (SNAKEHEAD_GC_MUT(16))
        return;
    std::lock_guard<std::mutex> g(w.lock);
    if (w.inbound.insert(const_cast<Object *>(x)).second) {
        w.inbound_count.store(w.inbound.size(), std::memory_order_release);
        g_counters.inbound_added.fetch_add(1, std::memory_order_relaxed);
    }
    if (detail::shared_marking.load(std::memory_order_acquire))
        w.added.insert(const_cast<Object *>(x));
}

/* x, region-bound and another region's (id), is held here: by a reference that was loaded from a
 * shared object, so x is in its region's inbound set, and stays there for the cycle under way.
 * False: it is not in the set (nor promoted since, its region having ended). */
bool inbound_keep(std::uint16_t id, const Object *x) noexcept
{
    Owner &w = owner(id);
    lock_owner(w);
    const bool there = w.inbound.count(const_cast<Object *>(x)) != 0;
    if (there && detail::shared_marking.load(std::memory_order_acquire) && !SNAKEHEAD_GC_MUT(54))
        w.added.insert(const_cast<Object *>(x));
    unlock_owner(w);
    return there || promoted(x) || detail::entry_of(x) == shared_id;
}

/* o, a data object in a page of the heap its entry e names, becomes shared, in
 * place: its bit set (once: whoever sets it posts the object to its owner's
 * queue), the page filter set, and while a cycle marks, the object shaded. */
/* The owner's walk, as a promoter: what it promotes of its own heap goes
 * straight onto its list (no lock: the list is the walk's own). */
struct WalkContext {
    std::vector<Object *> *list;
    std::uint16_t id;
};

/* The counts of what the thread's stores promoted, kept in its heap's records and brought to the counters all
 * threads share a few KiB at a time: an atomic addition costs as much as the rest of a small object's promotion. */
inline constexpr std::uint64_t count_at = 4096, count_marking = 1024;
void count_promoted(Records &r) noexcept
{
    g_counters.promoted_bytes.fetch_add(r.uncounted_bytes, std::memory_order_relaxed);
    g_counters.promoted_at_store.fetch_add(r.uncounted_objects, std::memory_order_relaxed);
    r.uncounted_bytes = 0;
    r.uncounted_objects = 0;
}

std::uint64_t bytes_of(const Cell &c) noexcept
{
    return c.page->kind == detail::PageKind::run ? std::uint64_t{c.page->run_pages} * page_size : c.page->cell;
}

/* o's bits for its promotion: whether this thread set them, and whether a cycle under way has o to trace yet. */
struct Promotion {
    bool won, grey;
};
SNAKEHEAD_GC_INLINE Promotion set_promoted(const Object *o, std::uint16_t id, const Cell &c, Bits *b) noexcept
{
    if (b->settled.load(std::memory_order_acquire) != g_marks.load(std::memory_order_acquire)) [[unlikely]] {
        Owner &w = owner(id);
        lock_owner(w);
        settle_page(w, c.page);
        unlock_owner(w);
    }
    /* shaded first: a cycle's mark that ends between the two sees the object
     * either not promoted yet or promoted and marked */
    bool grey = false;
    if (detail::shared_marking.load(std::memory_order_acquire) && !SNAKEHEAD_GC_MUT(8))
        grey = (put_bits(b->smark[c.word()], c.bit(), std::memory_order_acq_rel) & c.bit()) == 0;
    if (reinterpret_cast<const char *>(o) != cell_start(c))
        (void)put_own_bits(b->offset[c.word()], c.bit());
    else if ((b->offset[c.word()].load(std::memory_order_acquire) & c.bit()) != 0)
        b->offset[c.word()].fetch_and(~c.bit(), std::memory_order_acq_rel);
    const bool won = (put_own_bits(b->shared[c.word()], c.bit()) & c.bit()) == 0;
#if defined(SNAKEHEAD_GC_STORE_ENTRY)
    if (won) {
        if (o->type->on_share != nullptr)
            o->type->on_share(const_cast<Object *>(o));
        if (!o->type.may_be_shared())
            const_cast<Object *>(o)->type.set_shared();
    }
#endif
    if (won && !SNAKEHEAD_GC_MUT(6)) {
        detail::SideEntry entry = detail::side_entry(page_index(c.page));
        if ((entry.load(std::memory_order_seq_cst) & mixed_bit) == 0 &&
            (entry.fetch_or(mixed_bit, std::memory_order_seq_cst) & mixed_bit) == 0)
            g_counters.mixed_pages.fetch_add(1, std::memory_order_relaxed);
    }
    return {won, grey};
}

void promote(const Object *o, std::uint16_t e, std::atomic<std::uint64_t> Counters::*how,
             const WalkContext *walk = nullptr) noexcept
{
    const std::uint16_t id = e & id_mask;
#if defined(SNAKEHEAD_GC_STORE_ENTRY)
    if (detail::current->state.id != id) [[unlikely]]
        std::abort();  /* (put_own_bits(): a region's bits are its thread's to write) */
#endif
    const Cell c = cell_of(o);
    const auto [won, first] = set_promoted(o, id, c, ensure_bits(c.page, id));
    const bool grey = first && !refers_to_nothing(o->type);
    Owner &w = owner(id);
    /* Another region's promotion (a load check, a store into an unscanned
     * holder: the store entry that promotes one object at a time, which Snakehead's code does not use) is paired with the owner's stores that still take the object for
     * a local holder (shared.hpp, store()): the bits above are set, and what
     * the promoter reads of the object's fields comes after this fence. */
    if (detail::current->state.id != id)
        std::atomic_thread_fence(std::memory_order_seq_cst);
    const bool to_walk = won && walk != nullptr && walk->id == id;
    if (to_walk)
        walk->list->push_back(const_cast<Object *>(o));
    if ((won && !to_walk) || grey) {
        std::lock_guard<std::mutex> g(w.lock);
        if (won && !to_walk) {
            w.queue.push_back(const_cast<Object *>(o));
            w.queued.store(w.queue.size(), std::memory_order_release);
        }
        if (grey)
            w.grey.push(const_cast<Object *>(o));
    }
    if (!won)
        return;  /* promoted already (and posted by whoever did) */
    const std::uint64_t bytes = bytes_of(c);
    if (Heap &h = *detail::current; h.state.id == id) {
        Records &r = records(h);
        r.promoted_in_mark = true;  /* (read in a mark alone) */
        r.promoted_bytes += bytes;
        if (how == &Counters::promoted_at_store && walk != nullptr) {  /* (promote_graph()) */
            r.uncounted_bytes += bytes;
            r.uncounted_objects += 1;
            return;
        }
    }
    g_counters.promoted_bytes.fetch_add(bytes, std::memory_order_relaxed);
    (g_counters.*how).fetch_add(1, std::memory_order_relaxed);
}

/* x is referred to by a shared object (or was, by one not walked yet): if it is
 * an unpromoted object of a region, it is promoted, or, when region-bound or
 * local, put into its region's inbound set. What the walk does for each
 * reference of a promoted object, the store entry for the value it overwrites
 * in one not walked yet, and before_move() for all of them. */
void settle_ref(const Object *x, std::atomic<std::uint64_t> Counters::*how, const WalkContext *walk = nullptr) noexcept
{
    const std::uint16_t e = detail::entry_of(x);
    if (!heap_entry(e))
        return;
    const Cell c = cell_of(x);
    const Bits *b = bits_of(c.page);
    if (b != nullptr && test_bit(b->shared, c))
        return;
    Owner &w = owner(e & id_mask);
    if (w.phase.load(std::memory_order_acquire) != owner_live)
        return;
    if ((region_bound(x->type) && !SNAKEHEAD_GC_MUT(11)) || (b != nullptr && test_bit(b->local, c) && !SNAKEHEAD_GC_MUT(12))) {
        inbound_add(w, x);
        return;
    }
    promote(x, e, how, walk);
}

/* -- the store entry -------------------------------------------------------------- */

void trace_whole(Object *o, Tracer &t) noexcept;

/* Test mode: whether the graph of unpromoted data objects below
 * `value` holds no local object. If it does, the fault names the chain. */
bool graph_is_free_of_locals(Heap &h, const Object *value) noexcept
{
    std::vector<const Object *> stack{value};
    std::map<const Object *, const Object *> parent{{value, nullptr}};
    std::vector<const Object *> children;
    Tracer t(h, Tracer::Mode::collect, &children);
    while (!stack.empty()) {
        const Object *o = stack.back();
        stack.pop_back();
        children.clear();
        trace_whole(const_cast<Object *>(o), t);
        for (const Object *c : children) {
            const std::uint16_t e = detail::entry_of(c);
            if (!heap_entry(e) || (e & id_mask) != h.state.id || parent.count(c) != 0)
                continue;
            const Cell cc = cell_of(c);
            const Bits *b = bits_of(cc.page);
            if (b != nullptr && test_bit(b->shared, cc))
                continue;
            if (region_bound(c->type))
                continue;
            parent[c] = o;
            if (b != nullptr && test_bit(b->local, cc)) {
                refuse(Access::local_escape, c, h.state.id);
                std::vector<const Object *> chain;
                for (const Object *p = c; p != nullptr; p = parent[p])
                    chain.push_back(p);
                for (std::size_t i = 0; i < chain.size() && i < std::size(g_fault.chain); ++i)
                    g_fault.chain[i] = chain[chain.size() - 1 - i];
                g_fault.chain_length = static_cast<std::uint32_t>(
                    chain.size() < std::size(g_fault.chain) ? chain.size() : std::size(g_fault.chain));
                return false;
            }
            stack.push_back(c);
        }
    }
    return true;
}

/* A store taken as a local one found its holder promoted when it looked again
 * after its write (shared.hpp, store()): a shared store's barriers, after the
 * fact. The overwritten value is settled (the holder is not walked: the walk
 * is its owner's, this thread's) and, while a cycle marks, shaded; the stored
 * one likewise. A local or region-bound value stays its region's, in the
 * inbound set, as one below a promoted object does. */
void after_raced_store(const Object *holder, const Object *old, const Object *value) noexcept
{
    const Cell c = cell_of(holder);
    const Bits *b = bits_of(c.page);
    if (b == nullptr || !test_bit_ordered(b->shared, c))
        return;  /* (another object of its page was promoted) */
    g_counters.raced_stores.fetch_add(1, std::memory_order_relaxed);
    if (!SNAKEHEAD_GC_MUT(30))
        settle_ref(old, &Counters::promoted_overwritten);
    settle_ref(value, &Counters::promoted_at_store);
    if (detail::shared_marking.load(std::memory_order_acquire)) {
        shade_if_shared(old);
        shade_if_shared(value);
    }
}

/* A store into a region's own unshared object, a root, or anything outside the
 * heaps: the heap's barrier. Another region's unshared object is refused.
 * `holder` (null: none, a root) is looked at again after the write, as the
 * inline path does. */
Access store_local(Heap &h, Object *holder, Object **slot, Object *value) noexcept
{
    const std::uint16_t ve = detail::entry_of(value);
    if (heap_entry(ve) && (ve & id_mask) != h.state.id && !promoted(value))
        return refuse(Access::cross_region, value, ve & id_mask);
#if defined(SNAKEHEAD_GC_MUTANTS)
    if (detail::local_store_hook != nullptr)
        detail::run_local_store_hook();
#endif
    Object *old = detail::exchange_slot(slot, value);
    if (holder != nullptr && heap_entry(detail::entry_of(holder)) && !SNAKEHEAD_GC_MUT(32))
        after_raced_store(holder, old, value);
    if (h.state.marking) [[unlikely]]
        detail::log_store(h, value);
    return Access::ok;
}

/* A store into a shared holder (`unscanned`: a promoted one its region's walk
 * has not handled). */
Access store_into_shared(Heap &h, Object **slot, Object *value, bool unscanned) noexcept
{
    const std::uint16_t ve = detail::entry_of(value);
    if (heap_entry(ve) && !promoted(value)) {
        const std::uint16_t vid = ve & id_mask;
        if (vid != h.state.id)
            return refuse(Access::cross_region, value, vid);
        const Cell c = cell_of(value);
        const Bits *b = bits_of(c.page);
        if (region_bound(value->type) && !SNAKEHEAD_GC_MUT(11)) {
            inbound_add(owner(vid), value);
        } else if (b != nullptr && test_bit(b->local, c)) {
            g_fault = Fault{};
            refuse(Access::local_escape, value, vid);
            g_fault.chain[0] = value;
            g_fault.chain_length = 1;
            return Access::local_escape;
        } else if (!SNAKEHEAD_GC_MUT(1)) {
            if (records(h).test_mode && !graph_is_free_of_locals(h, value))
                return Access::local_escape;
            promote(value, ve, &Counters::promoted_at_store);
        }
    }
    const bool marking = detail::shared_marking.load(std::memory_order_acquire);
    if (unscanned || marking) {
        Object *old = detail::read_slot(slot, std::memory_order_acquire);
        /* the walk's deletion barrier: what an unscanned holder still refers to
         * is the walk's to promote, unless it is overwritten first */
        if (unscanned && !SNAKEHEAD_GC_MUT(30))
            settle_ref(old, &Counters::promoted_overwritten);
        if (marking) {  /* W1 */
            if (!SNAKEHEAD_GC_MUT(18))
                shade_if_shared(old);
            if (!SNAKEHEAD_GC_MUT(19))
                shade_if_shared(value);
        }
    }
#if defined(SNAKEHEAD_GC_MUTANTS)
    /* (a test's other store or load, between this store's read of the old value and its write) */
    if (detail::store_hook != nullptr) {
        void (*hook)() noexcept = detail::store_hook;
        detail::store_hook = nullptr;
        hook();
    }
#endif
    detail::write_slot(slot, value, std::memory_order_release);
    return Access::ok;
}

}  // namespace

const Fault &last_fault() noexcept
{
    return g_fault;
}

const char *access_text(Access a) noexcept
{
    switch (a) {
    case Access::ok:
        return "ok";
    case Access::local_escape:
        return "a local object cannot be stored in a shared object";
    case Access::cross_region:
        return "an object of another region that is not shared cannot be stored";
    case Access::other_region:
        return "the object belongs to another region";
    case Access::region_ended:
        return "the object's region has ended";
    }
    return "unknown";
}

Access detail::store_raced(Object *holder, Object *old, Object *value) noexcept
{
    Heap &h = *detail::current;
    after_raced_store(holder, old, value);
    if (h.state.marking) [[unlikely]]
        detail::log_store(h, value);
    return Access::ok;
}

Access detail::store_slow(Object *holder, Object **slot, Object *value, std::uint16_t he) noexcept
{
    Heap &h = *detail::current;
    if (h.state.id == 0) [[unlikely]]
        records(h);
    if (he == shared_id)
        return store_into_shared(h, slot, value, false);
    if (heap_entry(he)) {
        const std::uint16_t hid = he & id_mask;
        /* the page filter says the page may hold promoted objects (another
         * region's page: only a promoted object of it can be held here) */
        if ((he & mixed_bit) != 0 || hid != h.state.id) {
            const Cell c = cell_of(holder);
            const Bits *b = bits_of(c.page);
            if (b != nullptr && test_bit(b->shared, c))
                return store_into_shared(h, slot, value, !test_bit(b->scanned, c));
            if (hid != h.state.id)
                return refuse(Access::cross_region, holder, hid);
        }
        return store_local(h, holder, slot, value);
    }
    return store_local(h, nullptr, slot, value);
}

Access store_shared(Object **slot, Object *value) noexcept
{
    Heap &h = *detail::current;
    if (h.state.id == 0) [[unlikely]]
        records(h);
    return store_into_shared(h, slot, value, false);
}

Access detail::load_slow(const Object *value, std::uint16_t e) noexcept
{
    const std::uint16_t id = e & id_mask;
    if (id == tomb_id) {
        const std::uintptr_t offset = reinterpret_cast<std::uintptr_t>(value) -
                                      g_tomb_base.load(std::memory_order_relaxed);
        return refuse(Access::region_ended, nullptr, static_cast<std::uint16_t>(offset / alignment));
    }
    if ((e & cont_bit) != 0)
        return Access::ok;  /* (inside a run: no object's start) */
    const Cell c = cell_of(value);
    const Bits *b = bits_of(c.page);
    if (b != nullptr && test_bit(b->shared, c))
        return Access::ok;
    Owner &w = owner(id);
    if (w.phase.load(std::memory_order_acquire) != owner_live)
        return refuse(Access::region_ended, value, id);
    if ((region_bound(value->type) && !SNAKEHEAD_GC_MUT(11)) || (b != nullptr && test_bit(b->local, c) && !SNAKEHEAD_GC_MUT(12)))
        return refuse(Access::other_region, value, id);
    /* an unpromoted data object another region's promoted object still refers
     * to: promoted by its first user, and posted to its owner */
    promote(value, e, &Counters::promoted_by_load);
    return Access::ok;
}

void shade_carried(const Object *o) noexcept
{
    if (detail::shared_marking.load(std::memory_order_acquire))
        shade_if_shared(o);
}

void set_heap_tag(std::uint32_t tag) noexcept
{
    Heap &h = *detail::current;
    records(h);
    owner(h.state.id).tag.store(tag, std::memory_order_relaxed);
}

void mark_local(Object *o) noexcept
{
    const std::uint16_t e = detail::entry_of(o);
    if (!heap_entry(e))
        return;
    const Cell c = cell_of(o);
    ensure_bits(c.page, e & id_mask)->local[c.word()].fetch_or(c.bit(), std::memory_order_acq_rel);
}

bool is_local(const Object *o) noexcept
{
    if (!heap_entry(detail::entry_of(o)))
        return false;
    const Cell c = cell_of(o);
    const Bits *b = bits_of(c.page);
    return b != nullptr && test_bit(b->local, c);
}

bool is_shared(const Object *o) noexcept
{
    const std::uint16_t e = detail::entry_of(o);
    return e == shared_id || (heap_entry(e) && promoted(o));
}

bool is_unscanned(const Object *o) noexcept
{
    if (!heap_entry(detail::entry_of(o)))
        return false;
    const Cell c = cell_of(o);
    const Bits *b = bits_of(c.page);
    return b != nullptr && test_bit(b->shared, c) && !test_bit(b->scanned, c);
}

/* -- tracing in the other modes --------------------------------------------------- */

namespace {

struct SharedTrace {
    detail::Stack *grey;          /* where what it shades goes */
    bool parent_unscanned;
    const Object *parent = nullptr;  /* being traced; null: a root */
};

Object *tombstone(std::uint16_t id) noexcept
{
    return reinterpret_cast<Object *>(g_tomb_base.load(std::memory_order_relaxed) + std::size_t{id} * alignment);
}

std::atomic<ViolationFn> violation_fn{nullptr};

/* The shared cycle reached c, through `slot` when its holder's type traces by slots. */
void shared_visit(SharedTrace &ctx, Object **slot, const Object *c) noexcept
{
    const std::uint16_t e = detail::entry_of(c);
    if (e == shared_id) {
        shade(c, ctx.grey);
        return;
    }
    if (!heap_entry(e))
        return;
    const std::uint16_t id = e & id_mask;
    const Cell cc = cell_of(c);
    Bits *b = bits_of(cc.page);
    if (b != nullptr && test_bit(b->shared, cc)) {
        shade(c, ctx.grey);
        return;
    }
    Owner &w = owner(id);
    if (w.phase.load(std::memory_order_acquire) != owner_live) {
        /* a reference into an ended region: overwritten, so that the region's pages can go */
        if (slot != nullptr && !SNAKEHEAD_GC_MUT(29)) {
            detail::replace_slot(slot, const_cast<Object *>(c), tombstone(id));
            g_counters.tombstones.fetch_add(1, std::memory_order_relaxed);
        } else if (!SNAKEHEAD_GC_MUT(29)) {
            w.untombstoned += 1;
        }
        return;
    }
    /* below a promoted object not walked yet: the walk's to settle (promoted,
     * or into the inbound set), or whoever overwrites or loads the reference
     * first; until then the unscanned object, a root of its region's marks,
     * keeps it */
    if (ctx.parent_unscanned)
        return;
    if (region_bound(c->type) || (b != nullptr && test_bit(b->local, cc))) {
        /* its region's own: reached, for the inbound set's refresh */
        b = ensure_bits(cc.page, id);
        if ((b->smark[cc.word()].fetch_or(cc.bit(), std::memory_order_acq_rel) & cc.bit()) == 0) {
            std::lock_guard<std::mutex> g(w.lock);
            w.reached.push_back(const_cast<Object *>(c));
        }
        return;
    }
    /* an unpromoted data object below a walked one: never, if every store went
     * through the entry */
    g_counters.violations.fetch_add(1, std::memory_order_relaxed);
    if (const ViolationFn fn = violation_fn.load(std::memory_order_acquire))
        fn(ctx.parent, c);
}

}  // namespace

#if defined(SNAKEHEAD_GC_GENERATIONAL)
void mark_where_it_is(Heap &h, const Object *o) noexcept;   /* (gc.cpp, "moving the young") */
#endif
void Tracer::other(const Object *o) noexcept
{
    switch (mode_) {
    case Mode::mark:
    case Mode::barrier:  /* (mark() itself) */
        break;
    case Mode::settle:
        settle_ref(o, &Counters::promoted_by_walk, static_cast<const WalkContext *>(context_));
        break;
    case Mode::shared:
        shared_visit(*static_cast<SharedTrace *>(context_), nullptr, o);
        break;
    case Mode::collect:
#if defined(SNAKEHEAD_GC_STORE_ENTRY)
        if (o != nullptr && o->type.may_be_shared())
            break;  /* (Tracer::promotes()) */
#endif
        if (o != nullptr)
            static_cast<std::vector<const Object *> *>(context_)->push_back(o);
        break;
    case Mode::shade:
        shade_if_shared(o);
        break;
    case Mode::visit:
        if (o != nullptr)
            visit_(o, context_);
        break;
    case Mode::move:
#if defined(SNAKEHEAD_GC_GENERATIONAL)
        mark_where_it_is(*heap_, o);
#endif
        break;
    case Mode::update:  /* the mini collector's compaction alone: this collector never moves an object */
        break;
    }
}

void Tracer::slot(Object **slot) noexcept
{
    Object *o = detail::read_slot(slot, std::memory_order_acquire);
    if (mode_ == Mode::shared) {
        ++marks_;
        shared_visit(*static_cast<SharedTrace *>(context_), slot, o);
        return;
    }
    mark(o);
}

namespace {

/* -- a region's side: the walk, its roots, the acknowledgements ------------------- */

/* What a region's marker does with an object not in a page of its own with no
 * promoted object. True: it is the heap's to mark and trace (unshared, or
 * promoted and not walked yet).
 *
 * Since the barrier logs (gc.hpp, shade()), a store during a mark reaches this
 * when the collector marks the log's entry, not inside the store: at the
 * latest at that mark's end. So the shared cycle's shade (W2) of a stored
 * shared object is as late as that, which the heap's acknowledgement of the
 * cycle waits for (it is given at a mark's end, after the log); and test
 * mode finds a store of another heap's object at the mark's end, not at the
 * store. That is early enough: what the heap's own objects refer to when its
 * mark ends is shaded by then, and what they are given later is a value its thread
 * loaded from a marked shared object, whose trace or whose change shades it
 * (shared.hpp, "the same cycle, marked while the threads run"). */
bool mark_elsewhere(Heap &h, const Object *o, std::uint16_t entry) noexcept
{
    const std::uint16_t id = entry & id_mask;
    if (id == shared_id) {
        if (detail::shared_marking.load(std::memory_order_acquire) && !SNAKEHEAD_GC_MUT(9))  /* W2 */
            shade(o, nullptr);
        return false;
    }
    if (!heap_entry(entry))
        return false;  /* a tombstone, or inside a run */
    const Cell c = cell_of(o);
    const Bits *b = bits_of(c.page);
    const bool is_promoted = b != nullptr && test_bit(b->shared, c);
    if (id != h.state.id) {
        if (is_promoted) {
            if (detail::shared_marking.load(std::memory_order_acquire) && !SNAKEHEAD_GC_MUT(9))
                shade(o, nullptr);
        } else {
            /* a region-bound object that came out of a shared one: its region keeps it while
             * something here refers to it */
            if (region_bound(type_beside(o->type)) && detail::shared_marking.load(std::memory_order_acquire) &&
                inbound_keep(id, o))
                return false;
            Records &r = records(h);
            if (r.test_mode)
                r.cross_heap = true;  /* an unshared object of another heap: a violation */
        }
        return false;
    }
    if (!is_promoted)
        return true;
    if (detail::shared_marking.load(std::memory_order_acquire) && !SNAKEHEAD_GC_MUT(9))  /* W2, for a promoted object */
        shade(o, nullptr);
    /* walked: all it refers to is shared, or in the inbound set. Not walked
     * yet: it still keeps unpromoted objects of this heap alive */
    return !test_bit(b->scanned, c) && !SNAKEHEAD_GC_MUT(10);
}

/* The roots promotion adds to a region's marks: the promoted objects not walked
 * yet (the queue, and what the walk took from it), and the inbound set. */
void mark_promotion_roots(Heap &h, Records &r, Tracer &t, bool at_end) noexcept
{
    if (h.state.id == 0)
        return;
    /* (the mutants: the unscanned objects are no roots at all; or only at a mark's start) */
    const bool unscanned_too = !SNAKEHEAD_GC_MUT(4) && !(at_end && SNAKEHEAD_GC_MUT(21));
    if (unscanned_too) {
        if (h.state.walk_partial != nullptr)
            t.mark(h.state.walk_partial);
        for (Object *o : r.walk)
            t.mark(o);
    }
    Owner &w = owner(h.state.id);
    if (w.queued.load(std::memory_order_acquire) == 0 && w.inbound_count.load(std::memory_order_acquire) == 0)
        return;
    std::vector<Object *> roots;
    {
        std::lock_guard<std::mutex> g(w.lock);
        if (unscanned_too)
            roots = w.queue;
        roots.insert(roots.end(), w.inbound.begin(), w.inbound.end());
    }
    for (Object *o : roots)
        t.mark(o);
}

bool walk_pending(const Heap &h, const Records &r) noexcept
{
    if (SNAKEHEAD_GC_MUT(40))  /* (a test's switch, not a part of the design: the walk held) */
        return false;
    return h.state.walk_partial != nullptr || !r.walk.empty() ||
           (h.state.id != 0 && owner(h.state.id).queued.load(std::memory_order_acquire) != 0);
}

void set_scanned(const Object *o) noexcept
{
    const Cell c = cell_of(o);
    /* (release: a store that then finds the holder scanned also finds what it referred to promoted) */
    (void)put_own_bits(bits_of(c.page)->scanned[c.word()], c.bit());
}

/* The walk: up to max_objects promoted objects of the heap, each one's
 * references settled and the object then marked scanned; an object traced in
 * pieces is left partway once max_marks references were handled. Returns the
 * objects finished. */
std::uint64_t walk_some(Heap &h, Records &r, std::uint64_t max_objects, std::uint64_t max_marks) noexcept
{
    Owner &w = owner(h.state.id);
    const WalkContext context{&r.walk, h.state.id};
    Tracer t(h, Tracer::Mode::settle, const_cast<WalkContext *>(&context));
    std::uint64_t n = 0;
    while (n < max_objects && t.marks() < max_marks) {
        Object *o;
        std::size_t from = 0;
        if (h.state.walk_partial != nullptr) {
            o = const_cast<Object *>(h.state.walk_partial);
            from = r.walk_next;
            h.state.walk_partial = nullptr;
        } else {
            if (r.walk.empty()) {
                if (w.queued.load(std::memory_order_acquire) == 0)
                    break;
                std::lock_guard<std::mutex> g(w.lock);
                r.walk.swap(w.queue);
                w.queued.store(0, std::memory_order_release);
            }
            o = r.walk.back();
            r.walk.pop_back();
        }
        const Type *type = o->type;
        if (!SNAKEHEAD_GC_MUT(3)) {
            if (type != nullptr && type->trace_range != nullptr) {
                const std::size_t next = type->trace_range(o, t, from, max_marks - t.marks());
                if (next != trace_done) {
                    h.state.walk_partial = o;
                    r.walk_next = next;
                    break;
                }
            } else if (type != nullptr && type->trace != nullptr) {
                type->trace(o, t);
            }
        }
        set_scanned(o);
        n += 1;
    }
    return n;
}

void walk_all(Heap &h, Records &r) noexcept
{
    while (walk_pending(h, r))
        walk_some(h, r, ~std::uint64_t{0}, ~std::uint64_t{0});
}

}  // namespace

bool detail::shared_at_slow(const void *p, std::uint16_t e) noexcept
{
    if ((e & id_mask) == shared_id)
        return true;
    if ((e & cont_bit) != 0) {
        /* inside a run of pages after its first: the run's first page holds the object */
        std::size_t i = (reinterpret_cast<std::uintptr_t>(p) - detail::space_base.load(std::memory_order_relaxed)) >> 16;
        while (i > 0 && (detail::side_entry(i).load(std::memory_order_relaxed) & cont_bit) != 0)
            --i;
        const std::uintptr_t first = detail::space_base.load(std::memory_order_relaxed) + (std::uintptr_t{i} << 16);
        return detail::shared_at_slow(reinterpret_cast<const void *>(first + page_header),
                                      detail::side_entry(i).load(std::memory_order_relaxed));
    }
    if (!heap_entry(e))
        return false;
    const Cell c = cell_of(p);
    const Bits *b = bits_of(c.page);
    return b != nullptr && test_bit(b->shared, c);
}

namespace {
std::atomic<PublishFaultFn> publish_fault{nullptr};
}  // namespace

void set_violation_fault(ViolationFn fn) noexcept
{
    violation_fn.store(fn, std::memory_order_release);
}

void set_publish_fault(PublishFaultFn fn) noexcept
{
    publish_fault.store(fn, std::memory_order_release);
}

void detail::publish_refused(Access access, const Object *value) noexcept
{
    if (const PublishFaultFn fn = publish_fault.load(std::memory_order_acquire))
        fn(access, value);
    std::abort();
}

void detail::publish_visit(const Object *o, void *) noexcept
{
    const Access a = promote_graph(o);
    if (a != Access::ok) [[unlikely]]
        publish_refused(a, o);
}

namespace {

/* promote_graph(); with `bound`, what is bound to the region is promoted as data
 * is (the region ends: hand_over()). */
Access promote_from(const Object *value, bool bound) noexcept
{
    Heap &h = *detail::current;
    {
        /* (most values are shared already, or refer to nothing else) */
        const std::uint16_t e = detail::entry_of(value);
        if (!heap_entry(e) || promoted(value))
            return Access::ok;
    }
    /* (the heap's own two lists, kept from one promotion to the next: nothing in here comes back to it) */
    std::vector<Object *> &list = records(h).to_enter;
    std::vector<const Object *> &children = records(h).referred;
    list.clear();
    /* (nor kept for good at the size that one large structure needed) */
    constexpr std::size_t kept_most = 4096;
    if (list.capacity() > kept_most)
        std::vector<Object *>().swap(list);
    if (children.capacity() > kept_most)
        std::vector<const Object *>().swap(children);
    const WalkContext context{&list, h.state.id};
    Tracer t(h, Tracer::Mode::collect, &children);
    /* x is referred to by a shared object: settled as the walk would settle it,
     * except that a data object goes onto `list`, to be entered here */
    auto consider = [&](const Object *x) -> Access {
        const std::uint16_t e = detail::entry_of(x);
        if (!heap_entry(e))
            return Access::ok;
        const std::uint16_t id = e & id_mask;
        const Cell c = cell_of(x);
        const Bits *b = bits_of(c.page);
        if (b != nullptr && test_bit(b->shared, c))
            return Access::ok;
        if (id != h.state.id) {
            /* (a generator of another thread's, on its way from one shared holder to another) */
            if (region_bound(x->type) && inbound_keep(id, x))
                return Access::ok;
            return refuse(Access::cross_region, x, id);
        }
        if (!bound && region_bound(x->type)) {
            inbound_add(owner(id), x);
            return Access::ok;
        }
        if (b != nullptr && test_bit(b->local, c))
            return refuse(Access::local_escape, x, id);
        promote(x, e, &Counters::promoted_at_store, &context);
        return Access::ok;
    };
    if (const Access a = consider(value); a != Access::ok)
        return a;
    while (!list.empty()) {
        Object *o = list.back();
        list.pop_back();
        if (o->type->trace == nullptr && o->type->trace_range == nullptr) {
            set_scanned(o);
            continue;
        }
        children.clear();
        trace_whole(o, t);
        for (const Object *x : children)
            if (const Access a = consider(x); a != Access::ok)
                return a;
        set_scanned(o);
    }
    return Access::ok;
}

}  // namespace

void publish_whole(const Object *o) noexcept
{
    const std::uint16_t e = detail::entry_of(o);
    if (!heap_entry(e) || promoted(o))
        return;
    Heap &h = *detail::current;
    std::vector<Object *> &list = records(h).to_enter;
    const WalkContext context{&list, h.state.id};
    promote(o, e, &Counters::promoted_at_store, &context);
    list.clear();  /* (nothing to walk) */
    set_scanned(o);
}

namespace {

#if defined(SNAKEHEAD_GC_STORE_ENTRY)
/* promote_alone() where nothing is to be made or settled first, as for nearly every object: no cycle marks, and its page has had a promoted one
 * since the last cycle. The same steps in the same order, each word of the page looked up once. False: nothing was done. */
SNAKEHEAD_GC_INLINE bool promote_quickly(Heap &h, const Object *value) noexcept
{
    /* (the page first: value may be null, or an object that is in no heap) */
    if (detail::entry_of(value) != (h.state.id | mixed_bit) || h.records == nullptr || detail::shared_marking.load(std::memory_order_acquire))
        return false;
    const Type *const type = value->type;
    if (type == nullptr || type->trace != nullptr || type->trace_range != nullptr || type->region_bound || type->rescan)
        return false;
    const std::uintptr_t a = reinterpret_cast<std::uintptr_t>(value);
    PageHeader *const pg = detail::page_of(value);
    Bits *const b = pg->bits.load(std::memory_order_acquire);
    if (b == nullptr || b->settled.load(std::memory_order_acquire) != g_marks.load(std::memory_order_acquire) ||
        pg->kind == detail::PageKind::run)
        return false;
    const std::size_t at = (a & (page_size - 1)) - page_header, index = detail::cell_index(pg, at), w = index >> 6;
    const std::uint64_t bit = std::uint64_t{1} << (index & 63);
    const std::uint64_t was = b->shared[w].load(std::memory_order_relaxed);
    if (((was | b->local[w].load(std::memory_order_acquire) | b->offset[w].load(std::memory_order_relaxed)) & bit) != 0 ||
        at != index * std::size_t{pg->cell})
        return false;
    b->shared[w].store(was | bit, std::memory_order_release);
    if (type->on_share != nullptr)
        type->on_share(const_cast<Object *>(value));
    if (!value->type.may_be_shared())
        const_cast<Object *>(value)->type.set_shared();
    b->scanned[w].store(b->scanned[w].load(std::memory_order_relaxed) | bit, std::memory_order_release);
    Records &r = *h.records;
    r.promoted_in_mark = true;
    r.promoted_bytes += pg->cell;
    r.uncounted_bytes += pg->cell;
    r.uncounted_objects += 1;
    return true;
}
#endif

/* promote_graph() of the thread's own object that refers to nothing, which most of what is stored is: no walk, no list.
 * False: value is no such object, or shared already. */
bool promote_alone(Heap &h, const Object *value) noexcept
{
    const std::uint16_t e = detail::entry_of(value);
    const std::uint16_t id = e & id_mask;
    if (!heap_entry(e) || id != h.state.id || !refers_to_nothing(value->type) || region_bound(value->type))
        return false;
    const Cell c = cell_of(value);
    Bits *const b = ensure_bits(c.page, id);
    if (test_bit(b->shared, c) || test_bit(b->local, c) || !set_promoted(value, id, c, b).won)
        return false;
    Records &r = records(h);
    const std::uint64_t bytes = bytes_of(c);
    r.promoted_in_mark = true;
    r.promoted_bytes += bytes;
    r.uncounted_bytes += bytes;
    r.uncounted_objects += 1;
    (void)put_own_bits(b->scanned[c.word()], c.bit());
    return true;
}

}  // namespace

Access promote_graph(const Object *value) noexcept
{
    /* (W1's half for the stored value: one shared already; promotion shades the rest) */
    Access a = Access::ok;
#if defined(SNAKEHEAD_GC_STORE_ENTRY)
    if (promote_quickly(*detail::current, value)) [[likely]] {
        if (detail::current->records->uncounted_bytes < count_at)
            return a;
    } else
#endif
    if (!promote_alone(*detail::current, value)) {
        if (detail::shared_marking.load(std::memory_order_acquire) && !SNAKEHEAD_GC_MUT(50)) [[unlikely]]
            shade_if_shared(value);
        a = promote_from(value, false);
    }
    /* a shared cycle is due: asked for at the storing thread's next safe point */
    if (Records *r = detail::current->records;
        r != nullptr && r->uncounted_bytes >= count_marking &&
        /* (while a cycle marks it is asked more often: the steps that this brings are what lets the marking keep up with
         * threads that promote much and allocate little else) */
        (r->uncounted_bytes >= count_at || detail::shared_marking.load(std::memory_order_relaxed))) {
        count_promoted(*r);
        if (shared_cycle_due()) [[unlikely]]
            detail::set_step_at(detail::current->state, 0);
    }
    return a;
}

namespace {

/* The same, `pages` of the heap's pages at a time, ahead of the mark's start. False: none is left. */
bool take_back_some(Heap &h, std::uint32_t pages) noexcept
{
    if (h.state.id == 0)
        return false;
    Owner &w = owner(h.state.id);
    if (w.back_next == 0 && !w.dead_pending.exchange(false, std::memory_order_acq_rel))
        return false;
    lock_owner(w);
    std::size_t at = w.back_next;
    for (; pages != 0 && at < w.bits_pages.size(); ++at, --pages)
        take_back_page(w.bits_pages[at]);
    w.back_next = at < w.bits_pages.size() ? at : 0;
    unlock_owner(w);
    return w.back_next != 0 || w.dead_pending.load(std::memory_order_acquire);
}

/* At a mark's start: the promoted objects of the heap the last shared cycle
 * found unreached are the heap's own again (this mark does not reach them
 * either, and the sweep frees them after their finalizers). */
void take_back_unreached(Heap &h) noexcept
{
    while (take_back_some(h, ~std::uint32_t{0})) {
    }
}

/* Whether the heap owes the shared cycle under way a mark begun after its start. */
bool owes_mark(const Heap &h) noexcept
{
    if (!detail::shared_marking.load(std::memory_order_relaxed) || h.state.id == 0 || h.state.apart)
        return false;
    return owner(h.state.id).acked_cycle.load(std::memory_order_acquire) != g_cycle.load(std::memory_order_acquire);
}

/* Whether every mutator that said it is running, but the heap `self`'s, has
 * passed a safe point since the epoch e. */
bool all_acknowledged(std::uint64_t e, std::uint16_t self) noexcept
{
    if (g_mutators.load(std::memory_order_seq_cst) == 0)
        return true;
    for (std::uint16_t id = first_heap_id; id <= id_mask; ++id) {
        Owner *w = g_owners[id].load(std::memory_order_acquire);
        if (w == nullptr)
            break;  /* (ids are given in order: none past the first never used) */
        if (id != self && w->ack.load(std::memory_order_seq_cst) < e)
            return false;
    }
    return true;
}

/* The acknowledgement gate (the model's finding 2): a sweep frees nothing
 * until every mutator that was running when its mark ended has passed a safe
 * point, so that a load check begun before the sweep cannot find its object
 * freed. True when the sweep may go on. */
bool sweep_open(Heap &h, Records &r) noexcept
{
    if (!r.sweep_gated)
        return true;
    if (!all_acknowledged(r.mark_epoch, h.state.id))
        return false;
    r.sweep_gated = false;
    return true;
}

double pressure_of_shared() noexcept
{
    Shared &s = shared();
    const std::uint64_t live = g_counters.live_bytes.load(std::memory_order_relaxed);
    const std::uint64_t floor = s.settings.floor_bytes;
    const std::uint64_t now = g_counters.allocated_bytes.load(std::memory_order_relaxed) +
                              g_counters.promoted_bytes.load(std::memory_order_relaxed);
    const std::uint64_t since = now - s.at_cycle.load(std::memory_order_relaxed);
    return static_cast<double>(live + since) / (s.settings.limit * static_cast<double>(live > floor ? live : floor));
}

/* -- the shared space's cells ------------------------------------------------------- */

void init_shared_page(Shared &s, PageHeader *pg) noexcept
{
    ensure_bits(pg, shared_id);
    s.page_count += pg->run_pages;
}

/* A page of the shared space with room for cells of class k, for the heap to
 * allocate from: one with free cells no heap holds, or a new one. Under the lock. */
bool sweep_shared_page(Shared &s, PageHeader *pg, bool taking) noexcept;

PageHeader *take_shared_page(Shared &s, std::size_t k) noexcept
{
    std::vector<PageHeader *> &avail = s.avail[k];
    if (!avail.empty()) {
        PageHeader *pg = avail.back();
        avail.pop_back();
        pg->listed = 0;
        /* a page the sweep under way has not passed is swept now (sweep on
         * take), so that what is allocated in it next is not that sweep's to free */
        if (s.phase.load(std::memory_order_relaxed) == SharedPhase::sweeping && pg->swept != s.sweep_number)
            sweep_shared_page(s, pg, true);
        return pg;
    }
    PageHeader *pg = take_page(shared_id);
    if (pg == nullptr)
        return nullptr;
    init_page(pg, detail::PageKind::small, (k + 1) * alignment, 1, s.sweep_number);
    init_shared_page(s, pg);
    s.pages.push_back(pg);
    return pg;
}

}  // namespace

Status allocate_shared(std::size_t bytes, void **out) noexcept
{
    Heap &h = *detail::current;
    Records &r = records(h);
    Shared &s = shared();
#if defined(SNAKEHEAD_GC_DEBUG)
    if (h.state.in_finalizer)
        return Status::in_finalizer;
#endif
    if (bytes == 0)
        bytes = 1;
    void *p;
    if (bytes > small_max) {
        std::lock_guard<std::mutex> g(s.lock);
        const std::size_t pages_before = s.block_pages.size();
        p = take_block(shared_id, s.blocks, s.block_pages, bytes, s.sweep_number);
        if (p == nullptr)
            return Status::out_of_memory;
        PageHeader *pg = detail::page_of(p);
        if (bytes > medium_max) {
            s.runs.push_back(pg);
            init_shared_page(s, pg);
        } else if (s.block_pages.size() != pages_before) {
            init_shared_page(s, pg);
        }
        const Cell c = cell_of(p);
        pg->alloc[c.word()] |= c.bit();
        /* born marked while a cycle marks (W4); and one made in a page the sweep
         * under way has not passed is not that sweep's to free */
        if ((detail::shared_marking.load(std::memory_order_acquire) && !SNAKEHEAD_GC_MUT(20)) ||
            (s.phase.load(std::memory_order_relaxed) == SharedPhase::sweeping && pg->swept != s.sweep_number))
            bits_of(pg)->smark[c.word()].fetch_or(c.bit(), std::memory_order_acq_rel);
    } else {
        const std::uint64_t stamp = g_shared_stamp.load(std::memory_order_acquire);
        if (r.shared_stamp != stamp) [[unlikely]] {
            for (std::size_t i = 0; i < size_classes; ++i) {
                r.shared_classes[i] = detail::SizeClass{};
                r.shared_held[i] = nullptr;
            }
            r.shared_stamp = stamp;
        }
        const std::size_t k = class_of(bytes);
        const std::size_t cell = (k + 1) * alignment;
        detail::SizeClass &c = r.shared_classes[k];
        if (c.free != nullptr) {
            p = c.free;
            c.free = *static_cast<void **>(p);
        } else if (static_cast<std::size_t>(c.limit - c.cursor) >= cell) {
            p = c.cursor;
            c.cursor += cell;
        } else {
            /* the page is full: back to the shared space, and another taken (the
             * only locked step), its free cells threaded now (sweep on take) */
            std::lock_guard<std::mutex> g(s.lock);
            c.cursor = c.limit = nullptr;
            while (c.free == nullptr) {
                if (r.shared_held[k] != nullptr)
                    r.shared_held[k]->held = 0;
                PageHeader *pg = take_shared_page(s, k);
                r.shared_held[k] = pg;
                if (pg == nullptr)
                    return Status::out_of_memory;
                pg->held = 1;
                s.any_held = true;
                char *cells = reinterpret_cast<char *>(pg) + page_header;
                for (std::size_t i = pg->cells; i-- > 0;) {
                    if ((pg->alloc[i >> 6] & (std::uint64_t{1} << (i & 63))) != 0)
                        continue;
                    void *cell_at = cells + i * cell;
                    unpoison(cell_at, cell);  /* (the collector's again: rule 5) */
                    *static_cast<void **>(cell_at) = c.free;
                    c.free = cell_at;
                }
            }
            p = c.free;
            c.free = *static_cast<void **>(p);
        }
        const Cell at = cell_of(p);
        at.page->alloc[at.word()] |= at.bit();
        if (detail::shared_marking.load(std::memory_order_acquire) && !SNAKEHEAD_GC_MUT(20))
            bits_of(at.page)->smark[at.word()].fetch_or(at.bit(), std::memory_order_acq_rel);
        std::memset(p, 0, bytes);
    }
    g_counters.allocated_bytes.fetch_add(bytes, std::memory_order_relaxed);
    owner(h.state.id).content.store(true, std::memory_order_relaxed);
    *out = p;
    return Status::ok;
}

Status adopt_shared(void *cell, Object *o) noexcept
{
    const auto offset = static_cast<std::size_t>(reinterpret_cast<char *>(o) - static_cast<char *>(cell));
    if (offset != 0) {
        if (offset != header_after_vtable)
            return Status::bad_layout;
        const Cell c = cell_of(cell);
        c.page->shifted[c.word()] |= c.bit();
    }
    const Type *t = o->type;
#if defined(SNAKEHEAD_GC_STORE_ENTRY)
    if (t->on_share != nullptr)
        t->on_share(o);
    o->type.set_shared();
#endif
#if defined(SNAKEHEAD_GC_DEBUG)
    if (region_bound(t))  /* a region-bound object lives in its region's heap */
        std::abort();
#endif
    if (t->finalize != nullptr) {
        Shared &s = shared();
        std::lock_guard<std::mutex> g(s.lock);
        s.finalizables.push_back(o);
    }
    return Status::ok;
}

Status add_shared_root_tracer(RootTracerFn fn, void *data) noexcept
{
    Shared &s = shared();
    std::lock_guard<std::mutex> g(s.lock);
    s.root_tracers.push_back({fn, data});
    return Status::ok;
}

void remove_shared_root_tracer(RootTracerFn fn, void *data) noexcept
{
    Shared &s = shared();
    std::lock_guard<std::mutex> g(s.lock);
    for (auto it = s.root_tracers.begin(); it != s.root_tracers.end(); ++it)
        if (it->first == fn && it->second == data) {
            s.root_tracers.erase(it);
            return;
        }
}

void detail::settle(const Object *o) noexcept
{
    const std::uint16_t e = detail::entry_of(o);
    bool is_shared_object = e == shared_id;
    bool unscanned = false;
    if (heap_entry(e)) {
        const Cell c = cell_of(o);
        const Bits *b = bits_of(c.page);
        if (b != nullptr && test_bit(b->shared, c)) {
            is_shared_object = true;
            unscanned = !test_bit(b->scanned, c);
        }
    }
    if (!is_shared_object)
        return;
    Heap &h = *detail::current;
    if (unscanned) {
        /* promoted and not walked: all it refers to is settled now, by whoever
         * is about to move its references (its owner's walk still marks it scanned) */
        Tracer t(h, Tracer::Mode::settle, nullptr);
        trace_whole(const_cast<Object *>(o), t);
    }
    if (detail::shared_marking.load(std::memory_order_acquire)) {
        /* W1's deletion half for every reference the moves may overwrite: the
         * shared objects it refers to are shaded now */
        Tracer t(h, Tracer::Mode::shade, nullptr);
        trace_whole(const_cast<Object *>(o), t);
    }
}

/* -- the shared cycle ----------------------------------------------------------------- */

namespace {

std::int64_t steady_now(void *) noexcept;

/* The owner in use at *id or after it (null: none), *id then past it. */
Owner *next_owner(std::uint32_t *id) noexcept
{
    while (*id <= id_mask) {
        Owner *w = g_owners[*id].load(std::memory_order_acquire);
        if (w == nullptr)
            return nullptr;  /* (ids are given in order: none past the first never used) */
        *id += 1;
        if (w->phase.load(std::memory_order_acquire) != owner_free)
            return w;
    }
    return nullptr;
}

/* The owners in use, in id order. */
template <class F>
void for_each_owner(F &&f) noexcept
{
    for (std::uint16_t id = first_heap_id; id <= id_mask; ++id) {
        Owner *w = g_owners[id].load(std::memory_order_acquire);
        if (w == nullptr)
            break;
        if (w->phase.load(std::memory_order_acquire) != owner_free)
            f(id, *w);
    }
}

bool cycle_due(Shared &s) noexcept
{
    /* an ended region waits for a cycle begun after its end */
    for (std::uint16_t id : s.ended)
        if (!owner(id).cycled)
            return true;
    const std::uint64_t live = g_counters.live_bytes.load(std::memory_order_relaxed);
    const std::uint64_t floor = s.settings.floor_bytes;
    const std::uint64_t base = live > floor ? live : floor;
    const std::uint64_t now = g_counters.allocated_bytes.load(std::memory_order_relaxed) +
                              g_counters.promoted_bytes.load(std::memory_order_relaxed);
    const std::uint64_t since = now - s.at_cycle.load(std::memory_order_relaxed);
    if (s.settings.hold)
        return static_cast<double>(live + since) > s.settings.hold_cap * static_cast<double>(base);
    return since >= base;
}

/* What the heaps' threads shaded, onto the cycle's stack. */
void gather_grey(Shared &s) noexcept
{
    for_each_owner([&s](std::uint16_t, Owner &w) {
        std::lock_guard<std::mutex> g(w.lock);
        s.grey.take_all(w.grey);
    });
}

/* Hands the pages of an ended region on: one with promoted objects still
 * reached to the shared space (its other cells free), the others back. */
void release_owner(Shared &s, std::uint16_t id, Owner &w) noexcept
{
    for (PageHeader *pg : w.ended_pages) {
        Bits *b = bits_of(pg);
        bool live = false;
        if (b != nullptr && !SNAKEHEAD_GC_MUT(15)) {
            for (std::size_t i = 0; i < bitmap_words; ++i) {
                const std::uint64_t keep = pg->alloc[i] & b->shared[i].load(std::memory_order_acquire) &
                                           ~b->dead[i].load(std::memory_order_acquire);
#if SNAKEHEAD_GC_POISON
                /* the region's own objects end with it (a live block page's free
                 * cells are filled below, as they are threaded) */
                if (pg->kind == detail::PageKind::small)
                    for (std::uint64_t d = pg->alloc[i] & ~keep; d != 0; d &= d - 1)
                        fill_freed(reinterpret_cast<char *>(pg) + page_header +
                                       (i * 64 + static_cast<std::size_t>(std::countr_zero(d))) * pg->cell,
                                   pg->cell);
#endif
                pg->alloc[i] = keep;
                pg->shifted[i] &= keep;
                pg->mark[i] = 0;
                live = live || keep != 0;
            }
        }
        const bool run = pg->kind == detail::PageKind::run;
        if (!live) {
#if SNAKEHEAD_GC_POISON
            fill_freed_page(pg);
#endif
            free_bits(pg);
            release_pages(pg, pg->run_pages, run, pg->used);
            continue;
        }
        /* a page of the shared space from now on: every object in it is shared and walked */
        for (std::size_t i = 0; i < bitmap_words; ++i) {
            b->dead[i].store(0, std::memory_order_relaxed);
            b->local[i].store(0, std::memory_order_relaxed);
            b->smark[i].store(0, std::memory_order_relaxed);
        }
        pg->handed = 1;
        pg->held = 0;
        pg->listed = 0;
        pg->swept = s.sweep_number;
        const std::size_t index = page_index(pg);
        detail::side_entry(index).store(shared_id, std::memory_order_release);
        for (std::size_t i = 1; i < pg->run_pages; ++i)
            detail::side_entry(index + i).store(shared_id | cont_bit, std::memory_order_release);
        std::lock_guard<std::mutex> g(s.lock);
        s.page_count += pg->run_pages;
        s.handed_pages += pg->run_pages;
        if (run) {
            s.runs.push_back(pg);
        } else if (pg->kind == detail::PageKind::block) {
            s.block_pages.push_back(pg);
            detail::BlockClass &c = s.blocks[medium_class(pg->cell)];
            char *cells = reinterpret_cast<char *>(pg) + page_header;
            for (std::size_t i = 0; i < pg->cells; ++i)
                if ((pg->alloc[i >> 6] & (std::uint64_t{1} << (i & 63))) == 0) {
                    char *cell_at = cells + i * pg->cell;
                    unpoison(cell_at, pg->cell);
                    *reinterpret_cast<void **>(cell_at) = c.free;
                    c.free = cell_at;
#if SNAKEHEAD_GC_POISON
                    fill_freed(cell_at + sizeof(void *), pg->cell - sizeof(void *));
#endif
                }
        } else {
            s.pages.push_back(pg);
            s.avail[pg->cell / alignment - 1].push_back(pg);
            pg->listed = 1;
        }
    }
    {
        std::lock_guard<std::mutex> g(w.lock);
        w.ended_pages.clear();
        w.bits_pages.clear();
        w.back_next = 0;
        w.queue.clear();
        w.grey.clear();
        w.inbound.clear();
        w.added.clear();
        w.reached.clear();
        w.queued.store(0, std::memory_order_relaxed);
        w.inbound_count.store(0, std::memory_order_relaxed);
    }
    w.tombstoned = w.cycled = false;
    w.untombstoned = 0;
    w.content.store(false, std::memory_order_relaxed);
    w.dead_pending.store(false, std::memory_order_relaxed);
    w.acked_cycle.store(0, std::memory_order_relaxed);
    w.phase.store(owner_free, std::memory_order_release);
    release_id(id);
    s.released_regions += 1;
}

/* The ended regions whose pages can go: a cycle begun after the end has
 * overwritten every reference into the region, and every mutator has passed a
 * safe point since (so no load check begun before that is still under way). */
void release_ended(Shared &s) noexcept
{
    for (std::size_t i = 0; i < s.ended.size();) {
        const std::uint16_t id = s.ended[i];
        Owner &w = owner(id);
        if (w.tombstoned && (SNAKEHEAD_GC_MUT(27) || all_acknowledged(w.release_epoch, 0))) {
            s.ended.erase(s.ended.begin() + static_cast<std::ptrdiff_t>(i));
            release_owner(s, id, w);
        } else {
            ++i;
        }
    }
}

/* Up to `budget` pages of the regions' settled. True when none is left. */
bool settle_some(Shared &s, std::uint64_t budget) noexcept
{
    bool done = true;
    std::uint32_t id = first_heap_id;
    while (Owner *w = next_owner(&id)) {
        lock_owner(*w);
        while (w->settle_next < w->bits_pages.size() && budget != 0) {
            settle_page(*w, w->bits_pages[w->settle_next]);
            w->settle_next += 1;
            budget -= 1;
        }
        done = done && w->settle_next >= w->bits_pages.size();
        unlock_owner(*w);
    }
    if (done)
        s.settling.store(false, std::memory_order_release);
    return done;
}

/* The mark's end, uncut: the finalizers of the unreached, the promoted objects
 * unreached marked for their regions to take back, the inbound sets refreshed,
 * the ended regions' state, and the sweep's start. `lazy`: the promoted objects'
 * part, which looks at every page with bits, is left to the sweep's steps. */
void finish_shared_mark(Shared &s, bool lazy) noexcept
{
    const std::uint64_t cycle = g_cycle.load(std::memory_order_acquire);
    detail::shared_marking.store(false, std::memory_order_seq_cst);
    /* finalizers: of the shared space's objects, and of ended regions' promoted ones */
    {
        std::vector<Object *> dead;
        {
            std::lock_guard<std::mutex> g(s.lock);
            std::size_t kept = 0;
            for (Object *o : s.finalizables) {
                const Cell c = cell_of(o);
                if (test_bit(bits_of(c.page)->smark, c))
                    s.finalizables[kept++] = o;
                else
                    dead.push_back(o);
            }
            s.finalizables.resize(kept);
        }
        Heap &h = *detail::current;
        const bool outer = h.state.in_finalizer;
        h.state.in_finalizer = true;
        for (Object *o : dead)
            o->type->finalize(o);
        h.state.in_finalizer = outer;
    }
    s.promoted_live_objects.store(0, std::memory_order_relaxed);
    s.promoted_live_bytes.store(0, std::memory_order_relaxed);
    /* the pages' bits: settled page by page, here or outside the stop */
    g_marks.fetch_add(1, std::memory_order_acq_rel);
    s.settling.store(true, std::memory_order_release);
    for_each_owner([cycle](std::uint16_t, Owner &w) {
        const bool live = w.phase.load(std::memory_order_acquire) == owner_live;
        std::lock_guard<std::mutex> g(w.lock);
        w.settle_next = 0;
        if (live) {
            /* the inbound set: what the cycle reached, and what was added since its start */
            std::unordered_set<Object *> next(w.reached.begin(), w.reached.end());
            if (!SNAKEHEAD_GC_MUT(28))
                next.insert(w.added.begin(), w.added.end());
            w.inbound.swap(next);
            w.inbound_count.store(w.inbound.size(), std::memory_order_release);
        } else if (w.end_cycle < cycle) {
            /* an ended region, and a cycle begun after its end */
            w.cycled = true;
            if (w.untombstoned == 0 && !w.tombstoned) {
                w.tombstoned = true;
                w.release_epoch = g_epoch.fetch_add(1, std::memory_order_seq_cst) + 1;
            }
        }
        w.reached.clear();
        w.added.clear();
    });
    if (!lazy)
        while (!settle_some(s, ~std::uint64_t{0})) {
        }
    std::lock_guard<std::mutex> g(s.lock);
    /* the pages the heaps were allocating from are the shared space's again */
    if (s.any_held)
        for (PageHeader *pg : s.pages)
            pg->held = 0;
    s.any_held = false;
    g_shared_stamp.fetch_add(1, std::memory_order_acq_rel);
    s.sweep_number += 1;
    s.sweep_next = 0;
    s.sweep_objects = 0;
    s.sweep_bytes = 0;
    s.at_cycle.store(g_counters.allocated_bytes.load(std::memory_order_relaxed) +
                         g_counters.promoted_bytes.load(std::memory_order_relaxed),
                     std::memory_order_relaxed);
    s.phase.store(SharedPhase::sweeping, std::memory_order_release);
}

/* One page of the shared space swept (under the lock): its unreached cells
 * free. Returns false when the page itself went back (the caller forgets it);
 * `taking`: a heap is taking the page, which stays and is not listed. */
bool sweep_shared_page(Shared &s, PageHeader *pg, bool taking) noexcept
{
    Bits *b = bits_of(pg);
    const bool fresh = pg->swept == s.sweep_number;  /* made, or handed over, during this sweep */
    pg->swept = s.sweep_number;
    std::uint64_t live = 0;
    const bool run = pg->kind == detail::PageKind::run;
    const std::uint64_t bytes = run ? std::uint64_t{pg->run_pages} * page_size : pg->cell;
    char *cells = reinterpret_cast<char *>(pg) + page_header;
    for (std::size_t i = 0; i < bitmap_words; ++i) {
        const std::uint64_t a = pg->alloc[i];
        const std::uint64_t m = b->smark[i].exchange(0, std::memory_order_acq_rel);
        b->traced[i].store(0, std::memory_order_relaxed);
        b->begun[i].store(0, std::memory_order_relaxed);
        /* (a page a heap is allocating from keeps its cells: they wait for a
         * cycle that finds the page given back) */
        std::uint64_t d = fresh || pg->held ? 0 : a & ~m;
        pg->alloc[i] = a & ~d;
        pg->shifted[i] &= ~d;
        live += static_cast<std::uint64_t>(std::popcount(a & ~d));
        if (pg->kind == detail::PageKind::block && pg->handed != handed_whole)
            while (d != 0) {
                const int bit = std::countr_zero(d);
                d &= d - 1;
                char *cell_at = cells + (i * 64 + static_cast<std::size_t>(bit)) * pg->cell;
                detail::BlockClass &c = s.blocks[medium_class(pg->cell)];
                unpoison(cell_at, pg->cell);  /* (the collector's again: rule 5) */
                *reinterpret_cast<void **>(cell_at) = c.free;
                c.free = cell_at;
                fill_freed(cell_at + sizeof(void *), pg->cell - sizeof(void *));
            }
#if SNAKEHEAD_GC_POISON
        /* (a small cell is threaded into a free list when a heap takes its page) */
        if (pg->kind == detail::PageKind::small || (pg->kind == detail::PageKind::block && pg->handed == handed_whole))
            while (d != 0) {
                const int bit = std::countr_zero(d);
                d &= d - 1;
                fill_freed(cells + (i * 64 + static_cast<std::size_t>(bit)) * pg->cell, pg->cell);
            }
#endif
    }
    if (taking)
        return true;  /* (the sweep's own pass counts the page when it reaches it) */
    s.sweep_objects += live;
    s.sweep_bytes += live * bytes;
    if (live == 0 && !pg->held && !fresh &&
        (run || pg->handed == handed_whole || (pg->kind == detail::PageKind::small && !pg->listed))) {
#if SNAKEHEAD_GC_POISON
        if (run)
            fill_freed_page(pg);  /* (a small page's cells were filled above) */
#endif
        s.page_count -= pg->run_pages;
        free_bits(pg);
        release_pages(pg, pg->run_pages, run, pg->used);
        return false;
    }
    if (pg->kind == detail::PageKind::small && !pg->held && !pg->listed && live < pg->cells &&
        pg->handed != handed_whole) {
        s.avail[pg->cell / alignment - 1].push_back(pg);
        pg->listed = 1;
    }
    return true;
}

/* Up to `budget` pages of the sweep. True when the sweep is done. */
bool sweep_shared_some(Shared &s, std::uint64_t budget, std::uint64_t *swept) noexcept
{
    if (s.settling.load(std::memory_order_acquire) && !settle_some(s, budget))
        return false;
    std::lock_guard<std::mutex> g(s.lock);
    std::vector<PageHeader *> *lists[] = {&s.pages, &s.block_pages, &s.runs};
    while (budget != 0) {
        std::size_t at = s.sweep_next;
        std::vector<PageHeader *> *list = nullptr;
        for (std::vector<PageHeader *> *l : lists) {
            if (at < l->size()) {
                list = l;
                break;
            }
            at -= l->size();
        }
        if (list == nullptr) {
            /* done: the pages that went back are dropped from the lists */
            for (std::vector<PageHeader *> *l : lists)
                l->erase(std::remove(l->begin(), l->end(), nullptr), l->end());
            g_counters.live_objects.store(s.sweep_objects + s.promoted_live_objects.load(std::memory_order_relaxed), std::memory_order_relaxed);
            g_counters.live_bytes.store(s.sweep_bytes + s.promoted_live_bytes.load(std::memory_order_relaxed), std::memory_order_relaxed);
            s.cycles += 1;
            s.phase.store(SharedPhase::idle, std::memory_order_release);
            return true;
        }
        PageHeader *&pg = (*list)[at];
        if (pg != nullptr && !sweep_shared_page(s, pg, false))
            pg = nullptr;
        s.sweep_next += 1;
        budget -= 1;
        *swept += 1;
    }
    return false;
}

}  // namespace

namespace {

void trace_shared_roots(Shared &s) noexcept
{
    std::vector<std::pair<RootTracerFn, void *>> tracers;
    {
        std::lock_guard<std::mutex> g(s.lock);
        tracers = s.root_tracers;
    }
    SharedTrace ctx{&s.grey, false};
    Tracer t(*detail::current, Tracer::Mode::shared, &ctx);
    for (auto &[fn, data] : tracers)
        fn(t, data);
    for (const Root *n = s.cells.next; n != &s.cells; n = n->next)
        n->trace_root(n, t);
}

}  // namespace

void shared_boundary_begin(bool force) noexcept
{
    Shared &s = shared();
    release_ended(s);
    if (s.phase.load(std::memory_order_acquire) != SharedPhase::idle)
        return;
    if (!force && !cycle_due(s))
        return;
    const std::uint64_t cycle = g_cycle.fetch_add(1, std::memory_order_seq_cst) + 1;
    for_each_owner([cycle](std::uint16_t, Owner &w) {
        std::lock_guard<std::mutex> g(w.lock);
        w.added.clear();
        w.reached.clear();
        w.untombstoned = 0;
        /* a heap that never held anything has nothing a mark could find */
        if (!w.content.load(std::memory_order_relaxed))
            w.acked_cycle.store(cycle, std::memory_order_release);
    });
    detail::shared_marking.store(true, std::memory_order_seq_cst);
    s.phase.store(SharedPhase::marking, std::memory_order_release);
    trace_shared_roots(s);
}

void shared_collect_until(std::int64_t deadline_ns, SharedBoxReport *report, ClockFn clock, void *clock_data) noexcept
{
    Shared &s = shared();
    SharedBoxReport rep;
    if (clock == nullptr)
        clock = &steady_now;
    const std::int64_t start = clock(clock_data);
    std::int64_t now = start;
    SharedTrace ctx{&s.grey, false};
    Tracer t(*detail::current, Tracer::Mode::shared, &ctx);
    while (now < deadline_ns) {
        const SharedPhase phase = s.phase.load(std::memory_order_acquire);
        if (phase == SharedPhase::marking) {
            if (s.grey.empty()) {
                gather_grey(s);
                if (s.grey.empty())
                    break;  /* what is left is the regions' marks (and the boundary's end) */
            }
            for (std::uint32_t n = 0; n < s.settings.slice_objects && !s.grey.empty(); ++n) {
                Object *o = s.grey.pop();
                ctx.parent_unscanned = is_unscanned(o);
                ctx.parent = o;
                trace_whole(o, t);
                rep.objects_traced += 1;
            }
        } else if (phase == SharedPhase::sweeping) {
            sweep_shared_some(s, s.settings.slice_pages, &rep.pages_swept);
        } else {
            break;
        }
        rep.slices += 1;
        now = clock(clock_data);
    }
    rep.used_ns = now - start;
    rep.marking = s.phase.load(std::memory_order_acquire) == SharedPhase::marking;
    rep.sweeping = s.phase.load(std::memory_order_acquire) == SharedPhase::sweeping;
    if (report != nullptr)
        *report = rep;
}

namespace {

void end_boundary(Shared &s, bool lazy) noexcept
{
    if (s.phase.load(std::memory_order_acquire) != SharedPhase::marking)
        return;
    gather_grey(s);
    if (!s.grey.empty())
        return;
    const std::uint64_t cycle = g_cycle.load(std::memory_order_acquire);
    bool acked = true;
    for_each_owner([&acked, cycle](std::uint16_t, Owner &w) {
        if (w.phase.load(std::memory_order_acquire) == owner_live && !w.apart.load(std::memory_order_relaxed) &&
            w.acked_cycle.load(std::memory_order_acquire) != cycle) {
            if (w.content.load(std::memory_order_relaxed))
                acked = false;
            else
                w.acked_cycle.store(cycle, std::memory_order_release);
        }
    });
    if (!acked)
        return;
    for (std::atomic<Partway *> &chain : s.begun)
        for (Partway *p = chain.exchange(nullptr, std::memory_order_acquire); p != nullptr;) {
            Partway *const next = p->chained;
            std::free(p);
            p = next;
        }
    finish_shared_mark(s, lazy);
}

}  // namespace

void shared_boundary_end() noexcept { end_boundary(shared(), false); }

SharedSettings shared_settings() noexcept
{
    Shared &s = shared();
    std::lock_guard<std::mutex> g(s.lock);
    return s.settings;
}

void set_shared_settings(const SharedSettings &given) noexcept
{
    Shared &s = shared();
    std::lock_guard<std::mutex> g(s.lock);
    SharedSettings &mine = s.settings;
    mine = given;
    if (!(mine.limit >= 1.0))
        mine.limit = 1.0;
    if (!(mine.hold_cap >= mine.limit))
        mine.hold_cap = mine.limit;
    if (mine.floor_bytes == 0)
        mine.floor_bytes = 1;
    if (mine.slice_objects == 0)
        mine.slice_objects = 1;
    if (mine.slice_pages == 0)
        mine.slice_pages = 1;
}

SharedStats shared_stats() noexcept
{
    if (Records *r = detail::current->records; r != nullptr)
        count_promoted(*r);
    Shared &s = shared();
    std::lock_guard<std::mutex> g(s.lock);
    SharedStats st;
    st.cycles = s.cycles;
    st.live_objects = g_counters.live_objects.load(std::memory_order_relaxed);
    st.live_bytes = g_counters.live_bytes.load(std::memory_order_relaxed);
    st.pages = s.page_count;
    st.allocated_bytes = g_counters.allocated_bytes.load(std::memory_order_relaxed);
    st.promoted_objects = g_counters.promoted_at_store.load(std::memory_order_relaxed) +
                          g_counters.promoted_by_walk.load(std::memory_order_relaxed) +
                          g_counters.promoted_by_load.load(std::memory_order_relaxed) +
                          g_counters.promoted_overwritten.load(std::memory_order_relaxed);
    st.promoted_bytes = g_counters.promoted_bytes.load(std::memory_order_relaxed);
    st.promoted_at_store = g_counters.promoted_at_store.load(std::memory_order_relaxed);
    st.promoted_by_walk = g_counters.promoted_by_walk.load(std::memory_order_relaxed);
    st.promoted_by_load = g_counters.promoted_by_load.load(std::memory_order_relaxed);
    st.promoted_overwritten = g_counters.promoted_overwritten.load(std::memory_order_relaxed);
    st.demoted_objects = g_counters.demoted_objects.load(std::memory_order_relaxed);
    st.inbound_added = g_counters.inbound_added.load(std::memory_order_relaxed);
    st.tombstones = g_counters.tombstones.load(std::memory_order_relaxed);
    st.ended_regions = s.ended.size();
    st.handed_pages = s.handed_pages;
    st.released_regions = s.released_regions;
    st.mixed_pages = g_counters.mixed_pages.load(std::memory_order_relaxed);
    st.violations = g_counters.violations.load(std::memory_order_relaxed);
    st.raced_stores = g_counters.raced_stores.load(std::memory_order_relaxed);
    return st;
}

double shared_pressure() noexcept
{
    return pressure_of_shared();
}

bool owes_shared_mark() noexcept
{
    return owes_mark(*detail::current);
}

bool shared_work() noexcept
{
    Shared &s = shared();
    if (s.phase.load(std::memory_order_acquire) != SharedPhase::idle)
        return true;
    std::lock_guard<std::mutex> g(s.lock);
    return !s.ended.empty() || cycle_due(s);
}

/* -- acknowledgement -------------------------------------------------------------------- */

void mutator_enter() noexcept
{
    Heap &h = *detail::current;
    records(h);
    Owner &w = owner(h.state.id);
    g_mutators.fetch_add(1, std::memory_order_seq_cst);
    w.ack.store(g_epoch.load(std::memory_order_seq_cst), std::memory_order_seq_cst);
}

void mutator_safepoint() noexcept
{
    Heap &h = *detail::current;
    if (h.state.id == 0)
        return;
    Owner &w = owner(h.state.id);
    if (w.ack.load(std::memory_order_relaxed) != idle_epoch)
        w.ack.store(g_epoch.load(std::memory_order_seq_cst), std::memory_order_seq_cst);
}

void mutator_leave() noexcept
{
    Heap &h = *detail::current;
    if (h.state.id == 0)
        return;
    Owner &w = owner(h.state.id);
    if (w.ack.exchange(idle_epoch, std::memory_order_seq_cst) != idle_epoch)
        g_mutators.fetch_sub(1, std::memory_order_seq_cst);
}

namespace {

/* -- a region's end --------------------------------------------------------------------- */

/* The heap's owner record at the heap's first use. */
void open_owner(Heap &h) noexcept
{
    const std::uint16_t id = h.state.id;
    if (id == 0)
        return;
    Owner *w = g_owners[id].load(std::memory_order_acquire);
    if (w == nullptr) {
        w = new Owner;
        g_owners[id].store(w, std::memory_order_release);
    }
    w->tag.store(0, std::memory_order_relaxed);
    w->ack.store(idle_epoch, std::memory_order_relaxed);
    w->apart.store(h.state.apart, std::memory_order_relaxed);
    w->phase.store(owner_live, std::memory_order_release);
}

/* The heap ends (its walk finished, its finalizers run). False: nothing of it
 * was ever shared, and its memory can go at once. True: its pages are the
 * owner record's now, kept until a shared cycle begun after this has
 * overwritten the references into it and the mutators have acknowledged. */
bool close_owner(Heap &h, Records &r) noexcept
{
    Owner &w = owner(h.state.id);
    Shared &s = shared();
    if (w.ack.exchange(idle_epoch, std::memory_order_seq_cst) != idle_epoch)
        g_mutators.fetch_sub(1, std::memory_order_seq_cst);
    {
        /* the shared pages it was allocating from are the shared space's again */
        std::lock_guard<std::mutex> g(s.lock);
        if (r.shared_stamp == g_shared_stamp.load(std::memory_order_acquire))
            for (PageHeader *&pg : r.shared_held)
                if (pg != nullptr) {
                    pg->held = 0;
                    pg = nullptr;
                }
    }
    bool keep = false;
    {
        std::lock_guard<std::mutex> g(w.lock);
        keep = !w.inbound.empty();
        for (PageHeader *pg : w.bits_pages) {
            const Bits *b = bits_of(pg);
            for (std::size_t i = 0; i < bitmap_words && !keep; ++i)
                keep = b->shared[i].load(std::memory_order_acquire) != 0;
        }
        if (SNAKEHEAD_GC_MUT(15))
            keep = false;
        if (!keep) {
            for (PageHeader *pg : w.bits_pages)
                free_bits(pg);
            w.bits_pages.clear();
            w.back_next = 0;
            w.queue.clear();
            w.grey.clear();
            w.inbound.clear();
            w.added.clear();
            w.reached.clear();
            w.queued.store(0, std::memory_order_relaxed);
            w.inbound_count.store(0, std::memory_order_relaxed);
            w.content.store(false, std::memory_order_relaxed);
            w.dead_pending.store(false, std::memory_order_relaxed);
            w.acked_cycle.store(0, std::memory_order_relaxed);
            w.phase.store(owner_free, std::memory_order_release);
            return false;
        }
        w.inbound.clear();
        w.inbound_count.store(0, std::memory_order_relaxed);
        w.ended_pages = r.pages;
        w.ended_pages.insert(w.ended_pages.end(), r.block_pages.begin(), r.block_pages.end());
        for (auto &[a, l] : r.larges)
            if (l.size > medium_max)
                w.ended_pages.push_back(detail::page_of(reinterpret_cast<void *>(a)));
        w.end_cycle = g_cycle.load(std::memory_order_acquire);
        w.tombstoned = w.cycled = false;
        w.untombstoned = 0;
        w.phase.store(owner_ended, std::memory_order_seq_cst);
    }
    {
        std::lock_guard<std::mutex> g(s.lock);
        s.ended.push_back(h.state.id);
    }
    if (SNAKEHEAD_GC_MUT(17)) {
        /* (the mutant: no cycle, no acknowledgement) */
        std::lock_guard<std::mutex> g(s.lock);
        s.ended.pop_back();
    }
    if (SNAKEHEAD_GC_MUT(17))
        release_owner(s, h.state.id, w);
    return true;
}

}  // namespace

}  // namespace snakehead::gc
