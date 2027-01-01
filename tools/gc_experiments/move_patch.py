def sub(s,a,b):
    assert s.count(a)>=1,a[:90]; return s.replace(a,b,1)
h=open('runtime/include/snakehead/gc/gc.hpp').read()
h=sub(h,'''#if defined(SNAKEHEAD_GC_MINI)
    void edge_at(void *field, const Object *o) noexcept;''','''#if defined(SNAKEHEAD_GC_MINI) || defined(SNAKEHEAD_GC_MOVE)
    void edge_at(void *field, const Object *o) noexcept;''')
h=sub(h,'''    std::uint64_t shifted[bitmap_words];
''','''    std::uint64_t shifted[bitmap_words];
#if defined(SNAKEHEAD_GC_MOVE)
    std::uint64_t moved[bitmap_words];  /* (an experiment: the cell's first word is where its object went) */
#endif
''')
open('runtime/include/snakehead/gc/gc.hpp','w').write(h)
d=open('runtime/include/snakehead/dict.hpp').read()
d=sub(d,'#if !defined(SNAKEHEAD_GC_MINI) && !defined(SNAKEHEAD_VM_BORDER)\n    if constexpr (requires { hashes_by_identity(key); })','#if !defined(SNAKEHEAD_GC_MINI) && !defined(SNAKEHEAD_VM_BORDER) && !defined(SNAKEHEAD_GC_MOVE)\n    if constexpr (requires { hashes_by_identity(key); })')
open('runtime/include/snakehead/dict.hpp','w').write(d)
g=open('runtime/src/gc/gc.cpp').read()
g=sub(g,'''    bool empty() const noexcept { return live == 0; }
''','''    bool empty() const noexcept { return live == 0; }
    bool has(std::uintptr_t key) const noexcept
    {
        if (live == 0)
            return false;
        for (std::size_t i = place(key); slots[i].key != 0; i = (i + 1) & (slots.size() - 1))
            if (slots[i].key == key && slots[i].number != 0)
                return true;
        return false;
    }
''')
g=sub(g,'''    std::vector<PageHeader *> young_pages;
''','''    std::vector<PageHeader *> young_pages;
    /* SNAKEHEAD_GC_MOVE (an experiment): what only fields refer to is copied out of the young pages. */
    bool moving = false;
    bool moves = false;
    detail::SizeClass old_run[size_classes];
    struct { PageHeader *page = nullptr; std::size_t next = 0; } old_at[size_classes];
    std::vector<PageHeader *> old_pages[size_classes];
    std::uint64_t moved_objects = 0, moved_bytes = 0, stayed = 0, stale = 0;
''')
g=sub(g,'''void Tracer::mark(const Object *o) noexcept
{''','''#if defined(SNAKEHEAD_GC_MOVE)
namespace {
/* A cell for an object that is copied: from the holes of old pages, else a page of its own. */
char *old_cell(Heap &h, Records &r, std::size_t k) noexcept
{
    const std::size_t cell = (k + 1) * alignment;
    detail::SizeClass &c = r.old_run[k];
    while (c.cursor == c.limit) {
        auto &at = r.old_at[k];
        if (at.page != nullptr) {
            const std::size_t from = find_cell(at.page->alloc, at.next, at.page->cells, false);
            const std::size_t to = find_cell(at.page->alloc, from, at.page->cells, true);
            at.next = to;
            if (from != to) {
                char *cells = reinterpret_cast<char *>(at.page) + page_header;
                c.cursor = cells + from * cell;
                c.limit = cells + to * cell;
                break;
            }
        }
        if (!r.old_pages[k].empty()) {
            at.page = r.old_pages[k].back();
            r.old_pages[k].pop_back();
            at.page->listed = 0;
        } else {
            PageHeader *pg;
            if (!r.vacant[k].empty()) {
                pg = r.vacant[k].back();
                r.vacant[k].pop_back();
            } else if ((pg = vacant_of_another(r)) == nullptr) {
                pg = take_page(h.state.id);
                if (pg == nullptr)
                    std::abort();
                r.pages.push_back(pg);
            }
            init_page(pg, detail::PageKind::small, cell, 1, r.sweep_number);
            at.page = pg;
        }
        at.next = 0;
    }
    char *p = c.cursor;
    c.cursor += cell;
    return p;
}
}  // namespace

void Tracer::edge_at(void *field, const Object *o) noexcept
{
    if (mode_ != Mode::mark || !heap_->records->moving) {
        mark(o);
        return;
    }
    if (detail::entry_of(o) != heap_->state.id) {
        mark(o);
        return;
    }
    PageHeader *pg = detail::page_of(o);
    if (pg->kind != detail::PageKind::small) {
        mark(o);
        return;
    }
    const auto a = reinterpret_cast<std::uintptr_t>(o), cells = reinterpret_cast<std::uintptr_t>(pg) + page_header;
    if (a < cells)
        return;
    const std::size_t i = detail::cell_index(pg, a - cells), w = i >> 6;
    const std::uint64_t bit = std::uint64_t{1} << (i & 63);
    if (i >= pg->cells || (pg->alloc[w] & bit) == 0 || (pg->mark[w] & bit) != 0)
        return;
    ++marks_;
    char *from = reinterpret_cast<char *>(cells + i * pg->cell);
    char *to;
    if ((pg->moved[w] & bit) != 0) {
        to = *reinterpret_cast<char **>(from);
    } else {
        Records &r = *heap_->records;
        const std::size_t shift = (pg->shifted[w] & bit) != 0 ? header_after_vtable : 0;
        auto *was = reinterpret_cast<Object *>(from + shift);
        const Type *type = was->type;
        if (type == nullptr || type->rescan || type->finalize != nullptr || r.ids.has(reinterpret_cast<std::uintptr_t>(was))) {
            r.stayed += 1;
            mark(o);
            return;
        }
        to = old_cell(*heap_, r, pg->cell / alignment - 1);
        std::memcpy(to, from, pg->cell);
        const Cell c = cell_of(to);
        c.page->alloc[c.word()] |= c.bit();
        c.page->mark[c.word()] |= c.bit();
        if (shift != 0)
            c.page->shifted[c.word()] |= c.bit();
        c.page->used += 1;
        *reinterpret_cast<char **>(from) = to;
        pg->moved[w] |= bit;
        r.moved_objects += 1;
        r.moved_bytes += pg->cell;
        if (type->trace != nullptr || type->trace_range != nullptr)
            r.grey.push(reinterpret_cast<Object *>(to + shift));
    }
    std::uintptr_t word;
    std::memcpy(&word, field, sizeof word);
    word += static_cast<std::uintptr_t>(to - from);
    std::memcpy(field, &word, sizeof word);
}
#endif

void Tracer::mark(const Object *o) noexcept
{''')
g=sub(g,'''    pg->mark[i >> 6] |= bit;
    /* one push''','''#if defined(SNAKEHEAD_GC_MOVE)
    if (h.records->moving) {
        if ((pg->moved[i >> 6] & bit) != 0) [[unlikely]] {
            h.records->stale += 1;   /* (a value that nothing can rewrite) */
            return;
        }
    }
#endif
    pg->mark[i >> 6] |= bit;
    /* one push''')
g=sub(g,'''        pg->shifted[w] &= kept;
        taken +=''','''        pg->shifted[w] &= kept;
#if defined(SNAKEHEAD_GC_MOVE)
        static const bool fill = std::getenv("SNAKEHEAD_GC_FILL") != nullptr;
        if (fill)
            for (std::uint64_t gone = pg->moved[w]; gone != 0; gone &= gone - 1)
                std::memset(reinterpret_cast<char *>(pg) + page_header + (w * 64 + static_cast<std::size_t>(std::countr_zero(gone))) * pg->cell, 0xdb, pg->cell);
        pg->moved[w] = 0;
#endif
        taken +=''')
g=sub(g,'''    } else if ((pg->cells - taken) * 100 > pg->cells * (whole ? 0 : least_free()))
        list_page(r, pg);''','''    } else if ((pg->cells - taken) * 100 > pg->cells * (whole && !r.moves ? 0 : least_free()))
        list_page(r, pg);
    else if (r.moves && taken < pg->cells && !pg->listed) {
        pg->listed = 1;
        r.old_pages[pg->cell / alignment - 1].push_back(pg);
    }''')
g=sub(g,'''    mark_roots(h, r, t);
    took.roots +=''','''    mark_roots(h, r, t);
    if (whole && r.moves)   /* (every page is swept anew) */
        for (std::size_t k = 0; k < size_classes; ++k) {
            r.old_run[k] = {};
            r.old_at[k] = {};
            for (PageHeader *pg : r.old_pages[k])
                pg->listed = 0;
            r.old_pages[k].clear();
        }
    if (!whole && r.moves) {
        for (std::size_t i = 0; i < r.rescans.size(); ++i)
            if (is_marked(r, r.rescans[i]))
                trace_whole(r.rescans[i], t);
        r.moving = true;
    }
    took.roots +=''')
g=sub(g,'''        r.gen_quick = r.rescans.empty();''','''        r.moving = false;
        r.gen_quick = r.rescans.empty();''')
g=sub(g,'''        r.totals.live_bytes += live;
        took.survived += live;''','''        live += r.moved_bytes - r.moved_before;
        r.moved_before = r.moved_bytes;
        r.totals.live_bytes += live;
        took.survived += live;''')
g=sub(g,'''stayed = 0, stale = 0;''','''stayed = 0, stale = 0, moved_before = 0;''')
g=sub(g,'''        h.state.gen = h.records->gen;''','''        h.state.gen = h.records->gen;
        h.records->moves = std::getenv("SNAKEHEAD_GC_MOVES") != nullptr;''')
g=sub(g,'''    std::fprintf(stderr, "\\n");
}''','''    if (h.records->moves)
        std::fprintf(stderr, "; moved %llu, %.1f MB, stayed %llu, stale %llu", (unsigned long long)h.records->moved_objects, double(h.records->moved_bytes) / 1e6, (unsigned long long)h.records->stayed, (unsigned long long)h.records->stale);
    std::fprintf(stderr, "\\n");
}''')
open('runtime/src/gc/gc.cpp','w').write(g)
