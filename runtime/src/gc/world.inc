// SPDX-License-Identifier: MIT
/*
 * A program's threads as regions (shared.hpp, "threads"): the shared cycle of a
 * stopped world, a region's end, the objects' lock bytes. Part of gc.cpp, which
 * includes it.
 *
 * Nothing here stops, starts or waits for a thread: that is the runtime's
 * (src/threads.cpp). What this file does it does on the calling thread.
 */

namespace snakehead::gc {

namespace {

/* The mark under way in a region, if any, forgotten: it began before the shared
 * cycle, and shaded nothing for it. The marks set so far are cleared; the
 * promotion walk and the kept objects stay as they are. */
void abandon_mark(Heap &h, Records &r) noexcept
{
    if (!h.state.marking)
        return;
    for (PageHeader *pg : r.pages)
        std::memset(pg->mark, 0, sizeof pg->mark);
    for (PageHeader *pg : r.block_pages)
        std::memset(pg->mark, 0, sizeof pg->mark);
    for (auto &[a, l] : r.larges)
        if (l.size > medium_max) {
            PageHeader *pg = detail::page_of(reinterpret_cast<void *>(a));
            std::memset(pg->mark, 0, sizeof pg->mark);
        }
    detail::set_marking(h, false);
    h.state.partial = nullptr;
}

/* The current heap's mark, whole, for the shared cycle under way: collect()
 * without its last sweep. A sweep under way ends first (its marks are the last
 * mark's). */
Status mark_region(Heap &h) noexcept
{
    Records &r = records(h);
    abandon_mark(h, r);
    walk_all(h, r);
    sweep_some(h, r, -1);
    start_mark(h, r);
    Status st = Status::ok;
    while (h.state.marking) {
        Tracer t = marker(h);
        drain(h, r, t, -1);
        KeepBudget b;
        b.objects = unbounded;
        b.marks = unbounded;
        st = finish_mark(h, r, b);
    }
    /* its sweep is its own thread's, soon */
    detail::set_step_at(h.state, detail::allocated(h.state));
    return st;
}

std::atomic<bool> g_sweeper{false};

/* The region's mark for the cycle under way, ended here: the one its steps are partway
 * through, if it is for this cycle, or a whole one. */
Status end_region_mark(Heap &h) noexcept
{
    Records &r = records(h);
    if (!h.state.marking || r.mark_cycle != g_cycle.load(std::memory_order_acquire))
        return mark_region(h);
    Status st = Status::ok;
    while (h.state.marking) {
        Tracer t = marker(h);
        drain(h, r, t, -1);
        KeepBudget b;
        b.objects = unbounded;
        b.marks = unbounded;
        st = finish_mark(h, r, b);
    }
    detail::set_step_at(h.state, detail::allocated(h.state));
    return st;
}

/* fn on each region in turn, its heap current and its frames taken as rooted. */
using RegionFn = Status (*)(Heap &h, std::uint32_t *count) noexcept;
Status each_region(Region *regions, RegionFn fn, std::uint32_t *count) noexcept
{
    Status st = Status::ok;
    for (Region *r = regions; r != nullptr; r = r->next) {
        Heap *const outer = enter_heap(*r->heap);
        /* (a frame that holds references in no root is the caller's to refuse) */
        const std::uint32_t frames = r->heap->state.unrooted_frames;
        /* (of a host's thread that is outside it is 0, and is not written: the thread asks for it as it enters, before it waits
         * for the stop's end) */
        if (frames != 0)
            r->heap->state.unrooted_frames = 0;
        if (r->enter != nullptr)
            r->enter(r->data);
        const Status one = fn(*r->heap, count);
        if (st == Status::ok)
            st = one;
        if (r->leave != nullptr)
            r->leave(r->data);
        if (frames != 0)
            r->heap->state.unrooted_frames = frames;
        leave_heap(outer);
    }
    return st;
}

/* The regions' part of each stop, for each_region(). */
Status mark_whole(Heap &h, std::uint32_t *) noexcept { return mark_region(h); }
Status forget_mark(Heap &h, std::uint32_t *) noexcept
{
    abandon_mark(h, records(h));
    detail::set_step_at(h.state, detail::allocated(h.state));
    return Status::ok;
}
/* (`owed` counts the regions whose mark was made here) */
Status end_if_owed(Heap &h, std::uint32_t *owed) noexcept
{
    if (!region_owes_mark(h))
        return Status::ok;
    *owed += 1;
    return end_region_mark(h);
}

std::atomic<LockWaitFn> g_lock_wait{nullptr};
std::atomic<LockWakeFn> g_lock_wake{nullptr};

bool take_lock(std::atomic<LockWord> &b) noexcept
{
    LockWord was = b.load(std::memory_order_relaxed);
    if (was == lock_open)
        return false;   /* (opened just now: the next look at it needs no lock) */
    if ((was & lock_state) == lock_lent) {
        /* (a tracer's, while a cycle marks: whom it is lent to has not used it so since the stop that began the cycle) */
        if (!b.compare_exchange_strong(was, lock_held, std::memory_order_acquire, std::memory_order_relaxed))
            return false;
        std::atomic<LockWord> &note = lock_note(b);
        const LockWord kept = note.load(std::memory_order_relaxed);
        note.store(kept & note_returns, std::memory_order_relaxed);
        b.fetch_or(count_after(kept), std::memory_order_relaxed);
        return true;
    }
    return (was & lock_state) == lock_free && b.compare_exchange_strong(was, was | lock_held, std::memory_order_acquire, std::memory_order_relaxed);
}

/* (The count stays: who takes a lock here changes nothing in the object, and a read of it without the
 * lock that is under way holds.) */
void drop_lock(std::atomic<LockWord> &b) noexcept
{
    const LockWord free = b.load(std::memory_order_relaxed) & ~lock_state;
    if ((b.exchange(free, std::memory_order_release) & lock_state) == lock_waited)
        if (const LockWakeFn wake = g_lock_wake.load(std::memory_order_acquire))
            wake(b);
}

/* The tracers' pool: a byte like an object's, held for as long as a chunk changes hands. */
void lock_pool(Shared &s) noexcept
{
    while (!take_lock(s.pool)) {
        if (const LockWaitFn wait = g_lock_wait.load(std::memory_order_acquire)) {
            wait(s.pool);
            return;
        }
    }
}
void unlock_pool(Shared &s) noexcept { drop_lock(s.pool); }

/* Every page with bits that a cycle marks in, once each. */
using PageFn = void (*)(PageHeader *pg, bool *missed) noexcept;
void each_bits_page(PageFn fn, bool *missed) noexcept
{
    std::uint32_t id = first_heap_id;
    while (Owner *w = next_owner(&id)) {
        lock_owner(*w);
        for (PageHeader *pg : w->bits_pages)
            fn(pg, missed);
        unlock_owner(*w);
    }
    Shared &s = shared();
    lock_space(s);
    for (PageHeader *pg : s.pages)
        if (pg != nullptr)
            fn(pg, missed);
    for (PageHeader *pg : s.block_pages)
        if (pg != nullptr)
            fn(pg, missed);
    for (PageHeader *pg : s.runs)
        if (pg != nullptr)
            fn(pg, missed);
    unlock_space(s);
}

/* verify_shared_mark(): a page's marks set aside, and compared with the full mark's. */
void set_marks_aside(PageHeader *pg, bool *) noexcept
{
    Bits *b = bits_of(pg);
    b->saved = static_cast<std::uint64_t *>(std::malloc(bitmap_words * sizeof(std::uint64_t)));
    if (b->saved == nullptr)
        std::abort();
    for (std::size_t i = 0; i < bitmap_words; ++i)
        b->saved[i] = b->smark[i].exchange(0, std::memory_order_acq_rel);
}
void compare_marks(PageHeader *pg, bool *missed) noexcept
{
    Bits *b = bits_of(pg);
    if (b->saved == nullptr)
        return;  /* (bits made since, for a region-bound object) */
    const bool all = (detail::side_entry(page_index(pg)).load(std::memory_order_acquire) & id_mask) == shared_id;
    for (std::size_t i = 0; i < bitmap_words; ++i) {
        const std::uint64_t reached = b->smark[i].fetch_or(b->saved[i], std::memory_order_acq_rel);
        const std::uint64_t of = all ? pg->alloc[i] : b->shared[i].load(std::memory_order_acquire);
        if ((reached & of & ~b->saved[i]) != 0)
            *missed = true;
    }
    std::free(b->saved);
    b->saved = nullptr;
}

/* Test mode: the full stop's mark, and whether all it reaches was marked by the one that
 * ran beside the threads. The marks are the two together afterwards. */
bool verify_shared_mark(Region *regions, Status *st) noexcept
{
    Shared &s = shared();
    bool missed = false;
    each_bits_page(&set_marks_aside, &missed);
    std::uint32_t id = first_heap_id;
    while (Owner *w = next_owner(&id)) {
        lock_owner(*w);
        w->reached.clear();
        unlock_owner(*w);
    }
    trace_shared_roots(s);
    *st = each_region(regions, &mark_whole, nullptr);
    do {
        shared_collect_until(INT64_MAX);
        gather_grey(s);
    } while (!s.grey.empty());
    each_bits_page(&compare_marks, &missed);
    return !missed;
}

}  // namespace

void several_threads_are(bool several) noexcept { detail::several_threads.store(several, std::memory_order_release); }

void set_lock_waits(LockWaitFn wait, LockWakeFn wake) noexcept
{
    g_lock_wait.store(wait, std::memory_order_release);
    g_lock_wake.store(wake, std::memory_order_release);
}

bool region_owes_mark(const Heap &heap) noexcept
{
    return owes_mark(heap) && owner(heap.state.id).content.load(std::memory_order_relaxed);
}

void shade_overwritten(const Object *o, void *) noexcept
{
    if (!SNAKEHEAD_GC_MUT(51))
        shade_if_shared(o);
}

namespace {

/* The cell p points into, where a cycle marks it: false when it is no shared object's. */
bool shared_cell(const void *p, Cell *c, Bits **b) noexcept
{
    std::uint16_t e = detail::entry_of(p);
    if ((e & cont_bit) != 0) {
        std::size_t i = page_index(detail::page_of(p));
        while (i > 0 && (detail::side_entry(i).load(std::memory_order_relaxed) & cont_bit) != 0)
            --i;
        p = reinterpret_cast<const void *>(detail::space_base.load(std::memory_order_relaxed) +
                                           (std::uintptr_t{i} << 16) + page_header);
        e = detail::side_entry(i).load(std::memory_order_relaxed);
    }
    if (e != shared_id && !heap_entry(e))
        return false;
    *c = cell_of(p);
    *b = bits_of(c->page);
    return *b != nullptr && test_bit((*b)->shared, *c);
}
Object *object_in(const Cell &c, const Bits *b) noexcept
{
    return reinterpret_cast<Object *>(const_cast<char *>(cell_start(c)) + (test_bit(b->offset, c) ? header_after_vtable : 0));
}

std::atomic<Partway *> &begun_chain(const Object *o) noexcept
{
    return shared().begun[(reinterpret_cast<std::uintptr_t>(o) / alignment * 0x9e3779b97f4a7c15u) >> 54];
}
static_assert(begun_chains == std::size_t{1} << (64 - 54));

/* Where the array o is partway traced (its lock held, its bit of `begun` set). */
Partway *partway_of(const Object *o) noexcept
{
    Partway *p = begun_chain(o).load(std::memory_order_acquire);
    while (p != nullptr && p->object != o)
        p = p->chained;
    return p;
}

/* before_change(), or, when `begun`, nothing unless the object's trace is partway. */
void shade_whole(const void *p, bool begun) noexcept
{
    Cell c;
    Bits *b;
    if (!shared_cell(p, &c, &b) || test_bit(b->traced, c) || (begun && !test_bit(b->begun, c)) || SNAKEHEAD_GC_MUT(52))
        return;
    Heap &h = *detail::current;
    records(h);
    Object *const o = object_in(c, b);
    detail::Stack grey;
    SharedTrace ctx{&grey, is_unscanned(o)};
    Tracer t(h, Tracer::Mode::shared, &ctx);
    trace_whole(o, t);
    b->traced[c.word()].fetch_or(c.bit(), std::memory_order_acq_rel);
    if (grey.empty())
        return;
    Owner &w = owner(h.state.id);
    lock_owner(w);
    w.grey.take_all(grey);
    unlock_owner(w);
}

}  // namespace

void before_change(const void *p) noexcept { shade_whole(p, false); }

std::size_t shared_mark_reached(const void *p) noexcept
{
    Cell c;
    Bits *b;
    if (!shared_cell(p, &c, &b) || test_bit(b->traced, c) || SNAKEHEAD_GC_MUT(55))
        return trace_done;
    if (!test_bit(b->begun, c))
        return 0;
    const Partway *at = partway_of(object_in(c, b));
    return at != nullptr ? at->from : 0;
}

void shared_mark_again(const void *p) noexcept
{
    Cell c;
    Bits *b;
    if (!shared_cell(p, &c, &b) || test_bit(b->traced, c) || !test_bit(b->begun, c) || SNAKEHEAD_GC_MUT(56))
        return;
    Partway *at = partway_of(object_in(c, b));
    if (at == nullptr || at->anew >= anew_most) {
        shade_whole(p, true);
        return;
    }
    at->anew += 1;
    at->from = 0;
}

void shared_mark_begin(Region *regions) noexcept
{
    drain_all_released(shared());
    shared_boundary_begin(true);
    (void)each_region(regions, &forget_mark, nullptr);
}

namespace {

/* The most chunks of grey objects one tracer keeps to itself (what it takes from the pool
 * at a time is one). */
constexpr std::size_t own_most = 2;

void push_partway(Partway **list, Partway *p) noexcept
{
    p->next = *list;
    *list = p;
}

/* The array o, whose trace was cut for the first time in this mark (its lock held). */
Partway *begin_partway(Object *o) noexcept
{
    auto *p = static_cast<Partway *>(std::malloc(sizeof(Partway)));
    if (p == nullptr)
        std::abort();
    p->next = nullptr;
    p->object = o;
    p->from = 0;
    p->anew = 0;
    std::atomic<Partway *> &chain = begun_chain(o);
    p->chained = chain.load(std::memory_order_relaxed);
    while (!chain.compare_exchange_weak(p->chained, p, std::memory_order_release, std::memory_order_relaxed)) {
    }
    return p;
}

/* A tracer's list back to the pool (its lock held). */
void give_partway(Shared &s, Partway *list) noexcept
{
    while (list != nullptr) {
        Partway *p = list;
        list = p->next;
        p->next = s.partway;
        s.partway = p;
    }
}

/* A share of the pool into a tracer's own: false when it is empty. */
bool take_share(Shared &s, detail::Stack *grey, Partway **partway) noexcept
{
    lock_pool(s);
    bool any = true;
    if (s.partway != nullptr) {
        Partway *p = s.partway;
        s.partway = p->next;
        p->next = *partway;
        *partway = p;
    } else {
        if (s.grey.empty())
            gather_grey(s);
        any = !s.grey.empty();
        if (any)
            grey->take_chunk(s.grey);
    }
    unlock_pool(s);
    return any;
}

}  // namespace

bool shared_mark_some(std::uint32_t objects, std::uint64_t marks) noexcept
{
    Shared &s = shared();
    if (s.phase.load(std::memory_order_acquire) != SharedPhase::marking)
        return true;
    detail::Stack grey;          /* this tracer's own */
    detail::Stack busy;          /* in the middle of an operation: tried again later */
    Partway *partway = nullptr;
    Partway *stalled = nullptr;  /* (the same, partway traced) */
    SharedTrace ctx{&grey, false};
    Tracer t(*detail::current, Tracer::Mode::shared, &ctx);
    lock_pool(s);
    s.tracers += 1;
    unlock_pool(s);
    while (objects != 0 && t.marks() < marks) {
        Object *o;
        Partway *at = nullptr;   /* (its trace was begun) */
        if (partway != nullptr) {
            at = partway;
            partway = at->next;
            o = at->object;
        } else if (!grey.empty()) {
            o = grey.pop();
        } else {
            if (!take_share(s, &grey, &partway))
                break;
            continue;
        }
        --objects;
        const Type *type = o->type;
        if (type == nullptr || (type->trace == nullptr && type->trace_range == nullptr))
            continue;
        const Cell c = cell_of(o);
        Bits *b = bits_of(c.page);
        if (type->by_words && type->trace_range == nullptr && !type->own_lock) {
            /* (who shades it puts it on a stack once, so nobody asks whether it was traced) */
            ctx.parent_unscanned = is_unscanned(o);
            type->trace(o, t);
            if (grey.chunks > own_most) {
                lock_pool(s);
                while (grey.chunks > 1)
                    s.grey.take_chunk(grey);
                unlock_pool(s);
            }
            continue;
        }
        if (test_bit(b->traced, c))
            continue;
        std::atomic<LockWord> &lock = type->own_lock ? *detail::own_lock(o) : b->locks[c.index];
        const bool open = lock.load(std::memory_order_acquire) == lock_open;
        if (!open && !take_lock(lock)) {
            if (at != nullptr)
                push_partway(&stalled, at);
            else
                busy.push(o);
            continue;
        }
        if (!test_bit(b->traced, c)) {
            /* (promoted, and its promoter not through with what it refers to: that one's to shade) */
            ctx.parent_unscanned = is_unscanned(o);
            std::size_t next = trace_done;
            if (type->trace_range != nullptr)
                next = type->trace_range(o, t, at != nullptr ? at->from : 0, marks > t.marks() ? marks - t.marks() : 1);
            else
                type->trace(o, t);
            if (next == trace_done)
                b->traced[c.word()].fetch_or(c.bit(), std::memory_order_acq_rel);
            else {
                if (at == nullptr)
                    at = begin_partway(o);
                at->from = next;
                b->begun[c.word()].fetch_or(c.bit(), std::memory_order_acq_rel);
                push_partway(&partway, at);
            }
        }
        if (!open)
            drop_lock(lock);
        if (grey.chunks > own_most) {
            lock_pool(s);
            while (grey.chunks > 1)
                s.grey.take_chunk(grey);
            unlock_pool(s);
        }
    }
    lock_pool(s);
    s.grey.take_all(grey);
    s.grey.take_all(busy);
    give_partway(s, partway);
    give_partway(s, stalled);
    s.tracers -= 1;
    if (s.partway == nullptr && s.grey.empty())
        gather_grey(s);
    const bool done = s.partway == nullptr && s.grey.empty() && s.tracers == 0;
    unlock_pool(s);
    grey.trim(0);
    busy.trim(0);
    return done;
}

Status shared_mark_end(Region *regions, std::uint64_t marks, bool verify, bool *ended, std::uint32_t *in_stop) noexcept
{
    *ended = false;
    *in_stop = 0;
    std::uint32_t owed = 0;
    const Status st = each_region(regions, &end_if_owed, &owed);
    *in_stop = owed;
    if (st != Status::ok)
        return st;
    if (!shared_mark_some(~std::uint32_t{0}, marks))
        return Status::ok;
    if (verify) {
        Status full = Status::ok;
        const bool all = verify_shared_mark(regions, &full);
        if (full != Status::ok)
            return full;
        if (!all)
            return Status::mark_missed;
    }
    end_boundary(shared(), true);
    *ended = !detail::shared_marking.load(std::memory_order_acquire);
    return Status::ok;
}

Status collect_stopped(Region *regions) noexcept
{
    Shared &s = shared();
    drain_all_released(s);
    while (s.partway != nullptr) {  /* (of concurrent marking, which this ends) */
        Partway *p = s.partway;
        s.partway = p->next;
        s.grey.push(p->object);
    }
    shared_boundary_begin(true);
    const Status st = each_region(regions, &mark_whole, nullptr);
    while (shared_marking()) {
        shared_collect_until(INT64_MAX);
        end_boundary(s, true);
    }
    return st;
}

std::uint64_t shared_allocated() noexcept
{
    return g_counters.allocated_bytes.load(std::memory_order_relaxed) +
           g_counters.promoted_bytes.load(std::memory_order_relaxed);
}

std::uint64_t promoted_from(const Heap &h) noexcept
{
    return h.records != nullptr ? h.records->promoted_bytes : 0;
}

std::uint64_t shared_since_cycle() noexcept
{
    return shared_allocated() - shared().at_cycle.load(std::memory_order_relaxed);
}

std::uint64_t shared_live() noexcept
{
    return g_counters.live_bytes.load(std::memory_order_relaxed);
}

bool shared_cycle_due() noexcept
{
    const Shared &s = shared();
    const std::uint64_t live = shared_live();
    const std::uint64_t floor = s.settings.floor_bytes;
    return shared_allocated() - s.at_cycle.load(std::memory_order_relaxed) >= (live > floor ? live : floor);
}

bool shared_sweep_pending() noexcept
{
    return shared().phase.load(std::memory_order_acquire) == SharedPhase::sweeping;
}

bool shared_sweep(std::uint32_t pages) noexcept
{
    if (!shared_sweep_pending())
        return true;
    if (g_sweeper.exchange(true, std::memory_order_acquire))
        return false;
    std::uint64_t swept = 0;
    const bool done = !shared_sweep_pending() || sweep_shared_some(shared(), pages, &swept);
    g_sweeper.store(false, std::memory_order_release);
    return done;
}

std::atomic<LockWord> *detail::lock_byte_slow(const void *p, std::uint16_t e) noexcept
{
    if ((e & cont_bit) != 0) {
        /* inside a run of pages after its first: the run's one object */
        std::size_t i = page_index(detail::page_of(p));
        while (i > 0 && (detail::side_entry(i).load(std::memory_order_relaxed) & cont_bit) != 0)
            --i;
        p = reinterpret_cast<const void *>(detail::space_base.load(std::memory_order_relaxed) +
                                           (std::uintptr_t{i} << 16) + page_header);
        e = detail::side_entry(i).load(std::memory_order_relaxed);
    }
    if (e != shared_id && !heap_entry(e))
        return nullptr;
    const Cell c = cell_of(p);
    Bits *b = bits_of(c.page);
    if (b == nullptr || !test_bit(b->shared, c))
        return nullptr;
    const auto *o = reinterpret_cast<const Object *>(cell_start(c));  /* (one with its own lock has no vtable pointer) */
    if ((b->offset[c.word()].load(std::memory_order_acquire) & c.bit()) == 0 && o->type != nullptr && o->type->own_lock)
        return detail::own_lock(o);
    return &b->locks[c.index];
}

Status link_root_cell(RootCell *c) noexcept
{
    const Status st = link_root(&c->root);
    c->home.store(detail::current->state.id, std::memory_order_release);
    return st;
}

void release_root_cell(RootCell *c, bool own) noexcept
{
    const std::uint16_t home = c->home.load(std::memory_order_acquire);
    if (home == 0) {  /* its heap is gone */
        std::free(c);
    } else if (own && home == detail::current->state.id) {
        unlink_root(&c->root);
        std::free(c);
    } else {
        send_released(c);
    }
}

namespace {

/* (a Tracer::VisitFn) o is held by a root that becomes the shared space's. */
void publish_root(const Object *o, void *) noexcept
{
    if (detail::shared_marking.load(std::memory_order_acquire))
        shade_if_shared(o);
    (void)promote_from(o, true);
}

}  // namespace

void hand_over(Heap &heap) noexcept
{
    if (heap.records == nullptr)
        return;
    Records &r = *heap.records;
    detail::State &state = heap.state;
    if (state.id == 0) {
        detail::set_marking(heap, false);
        delete heap.records;
        heap.records = nullptr;
        return;
    }
    Heap *const outer = enter_heap(heap);
    abandon_mark(heap, r);
    walk_all(heap, r);
    Owner &w = owner(state.id);
    {
        /* (its pages leave the list the settling goes by) */
        lock_owner(w);
        for (PageHeader *pg : w.bits_pages)
            settle_page(w, pg);
        unlock_owner(w);
    }
    /* what a shared object refers to of what was bound to the region: data from now on */
    {
        {
            lock_owner(w);
            r.walk.assign(w.inbound.begin(), w.inbound.end());
            w.inbound.clear();
            w.added.clear();
            w.inbound_count.store(0, std::memory_order_relaxed);
            unlock_owner(w);
        }
        for (Object *o : r.walk)
            if (const Access a = promote_from(o, true); a != Access::ok && !is_local(o))
                detail::publish_refused(a, o);  /* (a local object stays the region's, and goes with it) */
        r.walk.clear();
    }
    Shared &s = shared();
    /* what its handles hold is any thread's, as they are; a cell another thread sends to
     * this region's queue from here on is sent on by whoever empties it */
    drain_released(w.released, state.id, false);
    {
        Tracer t(&publish_root, nullptr);
        for (const Root *n = r.root_list.next; n != &r.root_list; n = n->next)
            n->trace_root(n, t);
    }
    if (r.root_list.next != &r.root_list) {
        lock_space(s);
        for (Root *n = r.root_list.next; n != &r.root_list; n = n->next)
            reinterpret_cast<RootCell *>(n)->home.store(shared_id, std::memory_order_release);
        r.root_list.next->prev = s.cells.prev;
        s.cells.prev->next = r.root_list.next;
        r.root_list.prev->next = &s.cells;
        s.cells.prev = r.root_list.prev;
        r.root_list.next = r.root_list.prev = &r.root_list;
        unlock_space(s);
    }
    count_promoted(r);
    take_back_unreached(heap);
    /* the finalizers: of the unpromoted now, of the promoted at a shared cycle */
    state.in_finalizer = true;
    for (Object *o : r.finalizables) {
        if (promoted(o)) {
            lock_space(s);
            s.finalizables.push_back(o);
            unlock_space(s);
        } else {
            o->type->finalize(o);
        }
    }
    state.in_finalizer = false;
    /* the spares: no object's */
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
    std::vector<PageHeader *> &all = r.pages;
    for (PageHeader *pg : r.block_pages) {
        unpoison(pg, page_size);
        all.push_back(pg);
    }
    for (auto &[a, l] : r.larges)
        if (l.size > medium_max)
            all.push_back(detail::page_of(reinterpret_cast<void *>(a)));
    /* the region's grey objects of a shared cycle under way are the cycle's; the
     * record is free, and with it nothing names the pages but this list */
    detail::Stack grey;
    {
        lock_owner(w);
        grey.take_all(w.grey);
        w.queue.clear();
        w.queued.store(0, std::memory_order_relaxed);
        w.inbound.clear();  /* (what another region added since is promoted) */
        w.inbound_count.store(0, std::memory_order_relaxed);
        w.added.clear();
        w.reached.clear();
        w.bits_pages.clear();
        w.back_next = 0;
        unlock_owner(w);
    }
    for (PageHeader *pg : all) {
        Bits *b = bits_of(pg);
        bool live = false;
        if (b != nullptr)
            for (std::size_t i = 0; i < bitmap_words; ++i) {
                const std::uint64_t keep = pg->alloc[i] & b->shared[i].load(std::memory_order_acquire);
#if SNAKEHEAD_GC_POISON
                for (std::uint64_t d = pg->kind == detail::PageKind::run ? 0 : pg->alloc[i] & ~keep; d != 0; d &= d - 1)
                    fill_freed(reinterpret_cast<char *>(pg) + page_header +
                                   (i * 64 + static_cast<std::size_t>(std::countr_zero(d))) * pg->cell,
                               pg->cell);
#endif
                pg->alloc[i] = keep;
                pg->shifted[i] &= keep;
                pg->mark[i] = 0;
                live = live || keep != 0;
            }
        const bool run = pg->kind == detail::PageKind::run;
        if (!live) {
#if SNAKEHEAD_GC_POISON
            fill_freed_page(pg);
#endif
            if (b != nullptr)
                free_bits(pg);
            release_pages(pg, pg->run_pages, run, pg->used);
            continue;
        }
        for (std::size_t i = 0; i < bitmap_words; ++i)
            b->local[i].store(0, std::memory_order_relaxed);
        lock_space(s);
        /* (its marks of a shared cycle under way stay: the cycle's) */
        pg->handed = handed_whole;
        pg->held = 0;
        pg->listed = 0;
        pg->swept = s.sweep_number;
        const std::size_t index = page_index(pg);
        detail::side_entry(index).store(shared_id, std::memory_order_release);
        for (std::size_t i = 1; i < pg->run_pages; ++i)
            detail::side_entry(index + i).store(shared_id | cont_bit, std::memory_order_release);
        s.page_count += pg->run_pages;
        s.handed_pages += pg->run_pages;
        if (run)
            s.runs.push_back(pg);
        else if (pg->kind == detail::PageKind::block)
            s.block_pages.push_back(pg);
        else
            s.pages.push_back(pg);
        unlock_space(s);
    }
    if (!grey.empty()) {
        /* (any live record takes them: the cycle gathers every record's) */
        Heap &any = detail::the_default_heap.heap;
        (void)records(any);
        Owner &to = owner(any.state.id);
        lock_owner(to);
        to.grey.take_all(grey);
        unlock_owner(to);
    }
    w.tombstoned = w.cycled = false;
    w.untombstoned = 0;
    w.content.store(false, std::memory_order_relaxed);
    w.dead_pending.store(false, std::memory_order_relaxed);
    w.acked_cycle.store(0, std::memory_order_relaxed);
    w.phase.store(owner_free, std::memory_order_release);
    release_id(state.id);
    {
        lock_space(s);
        s.released_regions += 1;
        unlock_space(s);
    }
    detail::set_marking(heap, false);
    state = detail::State{};
    delete heap.records;
    heap.records = nullptr;
    leave_heap(outer);
}

}  // namespace snakehead::gc
