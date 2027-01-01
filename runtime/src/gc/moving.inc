// SPDX-License-Identifier: MIT
/* -- moving the young -----------------------------------------------------------------
 *
 * docs/design/moving_young.md: what the generational collector does with the young, part of gc.cpp. What is made goes into empty pages, one object after
 * another. A collection of the young, at a safe point and uncut, copies the ones that live into pages of old objects and
 * leaves the pages empty:
 *
 * - **What a root refers to stays where it is** (and is old from then on): the program's variables are copied into the slots of the
 *   shadow stack and never read back, so nothing may change under them. All roots are traced before anything moves.
 * - **Everything else young that is reached is copied**, and the field it was reached through changed: a trace gives each field's
 *   address (Tracer::edge()). The copy's address stays in the old one's header, with the lowest bit set.
 * - The old objects that were stored into are traced as in the collection that moves nothing.
 * - Large objects, and those the collector has a list of (with a finalizer, generators), stay.
 * The whole heap is collected as without moving. */

/* Room for a copy in a cell of class k; null: no memory. */
char *old_cell(Heap &h, Records &r, std::size_t k) noexcept
{
    auto &to = r.gen.to[k];
    const std::size_t cell = (k + 1) * alignment;
    while (to.cursor == to.limit) {
        if (to.page != nullptr) {
            const std::size_t from = find_cell(to.page->alloc, to.next, to.page->cells, false);
            const std::size_t end = find_cell(to.page->alloc, from, to.page->cells, true);
            to.next = end;
            if (from != end) {
                char *cells = reinterpret_cast<char *>(to.page) + page_header;
                to.cursor = cells + from * cell;
                to.limit = cells + end * cell;
                set_cells(to.page->alloc, from, end - from);
                set_cells(to.page->mark, from, end - from);
                to.page->used += static_cast<std::uint32_t>(end - from);
                break;
            }
        }
        auto &pages = r.partial_pages[k];
        PageHeader *pg;
        if (!pages.empty()) {
            pg = pages.back();
            pages.pop_back();
            pg->listed = 0;
        } else {
            if (!r.vacant.empty()) {
                pg = r.vacant.back();
                r.vacant.pop_back();
            } else {
                pg = take_page(h.state.id);
                if (pg == nullptr)
                    return nullptr;
                r.pages.push_back(pg);
            }
            init_page(pg, detail::PageKind::small, cell, 1, r.sweep_number);
        }
        to.page = pg;
        to.next = 0;
    }
    char *const p = to.cursor;
    to.cursor += cell;
    return p;
}

/* What is left of each run is free again. */
void close_old_runs(Records &r) noexcept
{
    for (auto &to : r.gen.to) {
        if (to.cursor != to.limit) {
            const Cell at = cell_of(to.cursor);
            const std::size_t end = at.index + static_cast<std::size_t>(to.limit - to.cursor) / at.page->cell;
            for (std::size_t i = at.index; i < end; ++i) {
                at.page->alloc[i >> 6] &= ~(std::uint64_t{1} << (i & 63));
                at.page->mark[i >> 6] &= ~(std::uint64_t{1} << (i & 63));
            }
            at.page->used -= static_cast<std::uint32_t>(end - at.index);
            to.next = at.index;
        }
        to.cursor = to.limit = nullptr;
    }
}

/* The young cell that a is in, if any, stays where it is if it is reached (Generations::stay). */
bool hold_cell(const Heap &h, Generations &g, std::uintptr_t a) noexcept
{
    if (detail::entry_of(reinterpret_cast<const void *>(a)) != h.state.id)
        return false;
    const std::uintptr_t base = a & ~(page_size - 1);
    auto *pg = reinterpret_cast<PageHeader *>(base);
    if (pg->kind != detail::PageKind::small || a < base + page_header)
        return false;
    const std::size_t i = detail::cell_index(pg, a - base - page_header);
    if (i >= pg->cells || (pg->alloc[i >> 6] >> (i & 63) & 1) == 0 || (pg->mark[i >> 6] >> (i & 63) & 1) != 0)
        return false;
    pg->held_cells = 1;
    g.stay.push_back(base + page_header + i * pg->cell);
    return true;
}

#if defined(__GLIBC__)   /* (where the stack ends, and whose a frame is: a means of looking for faults, SNAKEHEAD_GC_MOVE_SCAN) */
#if defined(__clang__)
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wreserved-identifier"
#endif
extern "C" void *__libc_stack_end;
#if defined(__clang__)
#pragma clang diagnostic pop
#endif

/* The young cells that a word of this thread's stack may refer to, which no root does: they are left where they are if
 * they are reached. Nothing is kept alive for such a word. (Not part of a build that is to be exact in this too: it says which
 * references the program holds in no slot, and what it would take to need no such slot.) */
/* SNAKEHEAD_GC_MOVE_WHO=1, with the scan: whose frames hold what no root does, by return address, at the program's end. */
struct Holders {
    bool on = std::getenv("SNAKEHEAD_GC_MOVE_WHO") != nullptr;
    std::vector<std::pair<std::uintptr_t, void *>> frames;       /* the frame's end, its code */
    std::map<std::uintptr_t, void *> of_cell;
    std::map<void *, std::uint64_t> counts;
    void *at(std::uintptr_t a) const noexcept
    {
        for (const auto &[end, ip] : frames)
            if (a < end)
                return ip;
        return nullptr;
    }
};
Holders &holders_found() noexcept
{
    static Holders found;
    return found;
}
void report_holders() noexcept
{
    for (const auto &[ip, n] : holders_found().counts) {
        Dl_info where{};
        (void)dladdr(ip, &where);
        std::fprintf(stderr, "GC who: %llu 0x%llx %s\n", (unsigned long long)n,
                     (unsigned long long)(reinterpret_cast<std::uintptr_t>(ip) - reinterpret_cast<std::uintptr_t>(where.dli_fbase)), where.dli_sname != nullptr ? where.dli_sname : "?");
    }
}
void find_frames() noexcept
{
    Holders &w = holders_found();
    static const int once = std::atexit(report_holders);
    (void)once;
    w.frames.clear();
    w.of_cell.clear();
    _Unwind_Backtrace([](_Unwind_Context *c, void *to) {
        static_cast<Holders *>(to)->frames.emplace_back(_Unwind_GetCFA(c), reinterpret_cast<void *>(_Unwind_GetIP(c)));
        return _URC_NO_REASON;
    }, &w);
}

#if defined(__clang__) || defined(__GNUC__)
__attribute__((noinline, no_sanitize("address")))
#endif
void hold_for_stack(Heap &h, Records &r) noexcept
{
    Generations &g = r.gen;
    if (holders_found().on)
        find_frames();
    std::jmp_buf registers;
    (void)setjmp(registers);
    std::uintptr_t place = 0;
    const auto one = [&](std::uintptr_t a) {
        if (hold_cell(h, g, a) && holders_found().on)
            holders_found().of_cell.emplace(g.stay.back(), holders_found().at(place));
    };
    std::uintptr_t before = 0;
    for (auto a = reinterpret_cast<std::uintptr_t>(&registers) & ~std::uintptr_t{7}; a < reinterpret_cast<std::uintptr_t>(__libc_stack_end); a += 8) {
        const std::uintptr_t w = *reinterpret_cast<const std::uintptr_t *>(a);
        if (w == before)
            continue;
        before = w;
        place = a;
        one(w);
        one(w - 1);
    }
    g.loose_cells += g.stay.size();
}
#else
void hold_for_stack(Heap &, Records &) noexcept {}
#endif

void drain_moving(Records &r, Tracer &t) noexcept
{
    while (!r.grey.empty())
        trace_whole(r.grey.pop(), t);
}

/* Where o, an object of the heap with no mark, was moved; null: nowhere. */
Object *moved_to(const Object *o) noexcept
{
    const auto word = reinterpret_cast<std::uintptr_t>(static_cast<const Type *>(o->type));
    return (word & 1) != 0 ? reinterpret_cast<Object *>(word - 1) : nullptr;
}

bool whole_due(const Records &r) noexcept
{
    const std::uint64_t floor = std::max(r.gen.live_at_whole, r.gen.old_from);
    return static_cast<double>(r.totals.live_bytes) >= (1.0 + pace().times) * static_cast<double>(floor);
}

void move_young(Heap &h, Records &r) noexcept
{
    Generations &g = r.gen;
    detail::State &s = h.state;
    const std::int64_t start = steady_now(nullptr);
    drop_runs(h, r);
    r.sweep_number += 1;
    note_stores(h, r, s);
    g.holders.clear();
    g.holders.swap(g.stored);
    g.cycle.clear();
    g.cycle_larges.clear();
    g.cycle.swap(g.young);
    g.cycle_larges.swap(g.young_larges);
    g.whole = false;
    g.live = g.objects = 0;
    g.seen.assign(4096, 0);
    r.grey.clear();
    {
        Tracer roots = marker(h);
        mark_roots(h, r, roots);
        g.rooted += roots.marks();
    }
    if (g.scan_stack)
        hold_for_stack(h, r);
    for (const std::uintptr_t a : g.still)   /* (each object was made since the last move, or is old: marked) */
        (void)hold_cell(h, g, a);
    g.still.clear();
    std::sort(g.stay.begin(), g.stay.end());
    g.stay.erase(std::unique(g.stay.begin(), g.stay.end()), g.stay.end());
    for (const void *p : g.holders)
        trace_holder(h, r, p);
    g.holders.clear();
    Tracer t(h, Tracer::Mode::move, nullptr);
    drain_moving(r, t);
    /* the generators: their fields change without the barrier; the unreached ones as at any mark's end */
    for (std::size_t i = 0; i < r.rescans.size(); ++i)
        if (is_marked(r, r.rescans[i])) {
            trace_whole(r.rescans[i], t);
            drain_moving(r, t);
        }
    for (Object *o : r.rescans) {
        const Type *type = o->type;
        if (is_marked(r, o) || type == nullptr || type->keep == nullptr || !type->keep(o))
            continue;
        r.kept.push_back(o);
        t.mark(o);
        drain_moving(r, t);
    }
    auto &rs = r.rescans;
    rs.erase(std::remove_if(rs.begin(), rs.end(), [&r](Object *o) { return !is_marked(r, o); }), rs.end());
    auto &fs = r.finalizables;
    s.in_finalizer = true;
    fs.erase(std::remove_if(fs.begin(), fs.end(), [&r](Object *o) {
        if (is_marked(r, o))
            return false;
        o->type->finalize(o);
        return true;
    }), fs.end());
    s.in_finalizer = false;
    r.ids.rekey([&r](std::uintptr_t key) -> std::uintptr_t {
        const auto *o = reinterpret_cast<const Object *>(key);
        return is_marked(r, o) ? key : reinterpret_cast<std::uintptr_t>(moved_to(o));
    });
    close_old_runs(r);
    if (verify_generations() && !verify_mark(h, r)) {
        std::fprintf(stderr, "GC moving: a reference to an object that was moved or not reached\n");
        std::abort();
    }
    r.spare_cap = std::max({r.totals.live_bytes / 4, g.nursery, spare_floor});
    for (PageHeader *pg : g.cycle) {
        pg->held_cells = 0;
        sweep_young(r, pg);
    }
    for (const std::uintptr_t a : g.cycle_larges)
        sweep_young_large(r, a);
    free_stale(r, -1);
    g.cycle.clear();
    g.cycle_larges.clear();
    g.stay.clear();
    release_empty_blocks(r.blocks, r.block_pages, &r.empty_blocks);
    const std::uint64_t now = detail::allocated(s);
    g.given += now - r.allocated_at_cycle;
    r.allocated_at_cycle = now;
    r.totals.live_bytes += g.live;
    r.totals.live_objects += g.objects;
    r.totals.pages = r.pages.size();
    r.totals.collections += 1;
    g.survived += g.live;
    g.parts += 1;
    g.moves += 1;
    const std::int64_t took = steady_now(nullptr) - start;
    g.move_ns += took;
    g.longest_move_ns = std::max(g.longest_move_ns, took);
}

}  // namespace

/* o, reached by what is no field: it stays. */
void mark_where_it_is(Heap &h, const Object *o) noexcept
{
    if (detail::entry_of(o) != h.state.id)
        return;
    const Cell c = cell_of(o);
    if (c.index >= c.page->cells || (c.page->alloc[c.word()] & c.bit()) == 0 || (c.page->mark[c.word()] & c.bit()) != 0)
        return;
    if (moved_to(o) != nullptr) {
        std::fprintf(stderr, "GC moving: an object that was moved is referred to by what is no field\n");
        std::abort();
    }
    c.page->mark[c.word()] |= c.bit();
    h.records->grey.push(const_cast<Object *>(o));
}

void Tracer::move_edge(void *field, const Object *o) noexcept
{
    ++marks_;
    Heap &h = *heap_;
    if (detail::entry_of(o) != h.state.id)
        return;
    const auto a = reinterpret_cast<std::uintptr_t>(o);
    const std::uintptr_t base = a & ~(page_size - 1);
    auto *pg = reinterpret_cast<PageHeader *>(base);
    const std::size_t i = detail::cell_index(pg, a - base - page_header);
    const std::uint64_t bit = std::uint64_t{1} << (i & 63);
    if (i >= pg->cells || (pg->alloc[i >> 6] & bit) == 0 || (pg->mark[i >> 6] & bit) != 0)
        return;
    Records &r = *h.records;
    Generations &g = r.gen;
    Object *to = moved_to(o);
    if (to == nullptr) {
        const Type *type = o->type;
        const std::uintptr_t cell = base + page_header + i * std::size_t{pg->cell};
        bool stays = pg->kind != detail::PageKind::small || type == nullptr || type->finalize != nullptr || type->rescan || type->stays;
        if (pg->held_cells != 0 && !stays && std::binary_search(g.stay.begin(), g.stay.end(), cell)) {
            g.loose += 1;
#if defined(__GLIBC__)
            if (holders_found().on)
                holders_found().counts[holders_found().of_cell[cell]] += 1;
#endif
            stays = true;
        }
        char *const room = stays ? nullptr : old_cell(h, r, pg->cell / alignment - 1);
        if (room == nullptr) {
            pg->mark[i >> 6] |= bit;
            r.grey.push(const_cast<Object *>(o));
            return;
        }
        std::memcpy(room, reinterpret_cast<const void *>(cell), pg->cell);
        to = reinterpret_cast<Object *>(room + (a - cell));
        if (a != cell) {
            const Cell c = cell_of(room);
            c.page->shifted[c.word()] |= c.bit();
        }
        replace_type(const_cast<Object *>(o)->type, reinterpret_cast<const Type *>(reinterpret_cast<std::uintptr_t>(to) | 1));
        if (type->moved != nullptr)
            type->moved(to, static_cast<std::ptrdiff_t>(reinterpret_cast<std::uintptr_t>(to) - a));
        if (type->trace != nullptr || type->trace_range != nullptr)
            r.grey.push(to);
        g.moved += 1;
        g.moved_bytes += pg->cell;
        g.live += pg->cell;
        g.objects += 1;
    }
    std::uintptr_t v;
    std::memcpy(&v, field, sizeof v);
    v += reinterpret_cast<std::uintptr_t>(to) - a;
    std::memcpy(field, &v, sizeof v);
}

/* As mark_as(): the field may hold the address of an object that was released. */
void Tracer::move_as(void *field, const Object *o, const Type *t) noexcept
{
    const auto a = reinterpret_cast<std::uintptr_t>(o);
    const std::uintptr_t cells = (a & ~(page_size - 1)) + page_header;
    if (detail::entry_of(o) != heap_->state.id || a < cells)
        return;
    const Cell c = cell_of(o);
    if (c.index >= c.page->cells || a != cells + c.index * std::size_t{c.page->cell} || (c.page->alloc[c.word()] & c.bit()) == 0)
        return;
    const Object *const to = moved_to(o);
    if ((to != nullptr ? to : o)->type == t)
        move_edge(field, o);
}

namespace {
