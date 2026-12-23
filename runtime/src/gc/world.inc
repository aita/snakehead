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
    h.state.marking = false;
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
    h.state.step_at = h.state.allocated_bytes;
    return st;
}

std::atomic<bool> g_sweeper{false};

}  // namespace

Status collect_stopped(Region *regions) noexcept
{
    Status st = Status::ok;
    shared_boundary_begin(true);
    for (Region *r = regions; r != nullptr; r = r->next) {
        Heap::Scope here(*r->heap);
        /* (a frame that holds references in no root is the caller's to refuse) */
        const std::uint32_t frames = r->heap->state.unrooted_frames;
        r->heap->state.unrooted_frames = 0;
        if (r->enter != nullptr)
            r->enter(r->data);
        const Status one = mark_region(*r->heap);
        if (st == Status::ok)
            st = one;
        if (r->leave != nullptr)
            r->leave(r->data);
        r->heap->state.unrooted_frames = frames;
    }
    while (shared_marking()) {
        shared_collect_until(INT64_MAX);
        shared_boundary_end();
    }
    return st;
}

std::uint64_t shared_allocated() noexcept
{
    return g_counters.allocated_bytes.load(std::memory_order_relaxed) +
           g_counters.promoted_bytes.load(std::memory_order_relaxed);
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

std::atomic<std::uint8_t> *detail::lock_byte_slow(const void *p, std::uint16_t e) noexcept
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
    return &b->locks[c.index];
}

void hand_over(Heap &heap) noexcept
{
    if (heap.records == nullptr)
        return;
    Records &r = *heap.records;
    detail::State &state = heap.state;
    if (state.id == 0) {
        delete heap.records;
        heap.records = nullptr;
        return;
    }
    Heap::Scope here(heap);
    abandon_mark(heap, r);
    walk_all(heap, r);
    Owner &w = owner(state.id);
    /* what a shared object refers to of what was bound to the region: data from now on */
    {
        {
            std::lock_guard<std::mutex> g(w.lock);
            r.walk.assign(w.inbound.begin(), w.inbound.end());
            w.inbound.clear();
            w.added.clear();
            w.inbound_count.store(0, std::memory_order_relaxed);
        }
        for (Object *o : r.walk)
            (void)promote_from(o, true);  /* (a local object stays the region's, and goes with it) */
        r.walk.clear();
    }
    take_back_unreached(heap);
    Shared &s = shared();
    /* the finalizers: of the unpromoted now, of the promoted at a shared cycle */
    state.in_finalizer = true;
    for (Object *o : r.finalizables) {
        if (promoted(o)) {
            std::lock_guard<std::mutex> g(s.lock);
            s.finalizables.push_back(o);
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
    std::vector<Object *> &grey = r.walk;
    {
        std::lock_guard<std::mutex> g(w.lock);
        grey.swap(w.grey);
        w.queue.clear();
        w.queued.store(0, std::memory_order_relaxed);
        w.added.clear();
        w.reached.clear();
        w.bits_pages.clear();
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
        std::lock_guard<std::mutex> g(s.lock);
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
    }
    if (!grey.empty()) {
        /* (any live record takes them: the cycle gathers every record's) */
        Heap &any = detail::the_default_heap.heap;
        (void)records(any);
        Owner &to = owner(any.state.id);
        std::lock_guard<std::mutex> g(to.lock);
        to.grey.insert(to.grey.end(), grey.begin(), grey.end());
    }
    w.tombstoned = w.cycled = false;
    w.untombstoned = 0;
    w.content.store(false, std::memory_order_relaxed);
    w.dead_pending.store(false, std::memory_order_relaxed);
    w.acked_cycle.store(0, std::memory_order_relaxed);
    w.phase.store(owner_free, std::memory_order_release);
    release_id(state.id);
    {
        std::lock_guard<std::mutex> g(s.lock);
        s.released_regions += 1;
    }
    state = detail::State{};
    delete heap.records;
    heap.records = nullptr;
}

}  // namespace snakehead::gc
