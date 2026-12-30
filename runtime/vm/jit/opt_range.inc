// SPDX-License-Identifier: MIT
// Part of opt.inc's Unit: the range of each int, and the tests that it makes needless (an EXPERIMENT:
// docs/design/typed-bytecode.md).
//
// Two sources, alone or together. `range`: the unit's own analysis, from what branches show, with a guard before the loop
// for what comes into it. `notes`: ranges that the compiler wrote into the bytecode, in NOPs. A note is never believed: of
// what comes into the loop it is tested once before it, and that a round keeps to it is proven here, or the note is let go of.

// A bound pair of an int's own value (not its word's); lo > hi: nothing yet
struct Span {
    std::int64_t lo = 1, hi = 0;
    bool none() const { return lo > hi; }
    bool within(const Span& o) const { return none() || (lo >= o.lo && hi <= o.hi); }
    bool operator==(const Span&) const = default;
};
struct Note { Span span; int kind = 0; };
std::map<std::uint32_t, Note> of_register;                               // the whole function's, by register
std::map<std::pair<std::uint32_t, std::uint32_t>, Span> at_head;         // a loop's, by its head and the register
std::vector<Span> spans, guards;
std::uint32_t needless = 0;

// Bx of a NOP: 1 the register's range in the whole function, 2 the kind of the list in it (<< 2), 3 its range at the head of the loop that begins
// here. A range: 6 bits for the lower bound, 0 or -(2 ** (n - 1)), and 6 above them for the upper one, 2 ** n - 1
void read_notes()
{
    std::vector<std::pair<std::uint32_t, Span>> pending;
    for (std::uint32_t pc = 0; pc < fn->ncode; pc += 1 + words_after(static_cast<Op>(fn->code[pc] & 0xff))) {
        const std::uint32_t ins = fn->code[pc], x = ins >> 16;
        if ((ins & 0xff) != NOP) {
            for (const auto& [r, s] : pending)
                at_head[{pc, r}] = s;
            pending.clear();
            continue;
        }
        const std::uint32_t low = x >> 2 & 63, high = x >> 8 & 63;
        const Span s{low == 0 ? 0 : -(std::int64_t{1} << std::min(low - 1, 62u)), (std::int64_t{1} << std::min(high, 62u)) - 1};
        if ((x & 3) == 1)
            of_register[opA(ins)].span = s;
        else if ((x & 3) == 2)
            of_register[opA(ins)].kind = static_cast<int>(x >> 2);
        else if ((x & 3) == 3)
            pending.push_back({opA(ins), s});
    }
}

static Span whole(T ty)
{
    return ty == T::B ? Span{0, 1} : ty == T::H ? Span{-(std::int64_t{1} << 47), (std::int64_t{1} << 47) - 1} : Span{-(std::int64_t{1} << 62), (std::int64_t{1} << 62) - 1};
}
static bool counts(T ty) { return ty == T::I || ty == T::H || ty == T::B; }
static Span joined(Span x, Span y) { return x.none() ? y : y.none() ? x : Span{std::min(x.lo, y.lo), std::max(x.hi, y.hi)}; }
Span span(int v) const { return val(v).op == V::ki ? Span{val(v).imm >> (val(v).ty == T::H ? 16 : 1), val(v).imm >> (val(v).ty == T::H ? 16 : 1)} : spans[static_cast<std::size_t>(v)]; }

// what holds where the block k ends towards `slot`
void shown(const Block& k, int slot, int v, Span* s) const
{
    if (k.kind != 2 || k.test != V::cmpi || !counts(val(k.ta).ty) || !counts(val(k.tb).ty) || (k.ta != v && k.tb != v))
        return;
    Cond c = slot == 0 ? k.cond : inverse(k.cond);
    if (k.ta != v)
        c = turned(c);
    const Span o = span(k.ta == v ? k.tb : k.ta);
    if (o.none())
        return;
    if (c == LT || c == LE || c == EQ)
        s->hi = std::min(s->hi, o.hi - (c == LT ? 1 : 0));
    if (c == GT || c == GE || c == EQ)
        s->lo = std::max(s->lo, o.lo + (c == GT ? 1 : 0));
}
std::vector<std::vector<std::pair<int, int>>> ways;   // by block: the ends that go there
// v's range as a block reads it: by the branches on the way there
Span span_in(int v, int block) const
{
    Span s = span(v);
    if (val(v).op == V::ki)
        return s;
    for (int b = block; b > 0 && b != val(v).block; b = blocks[static_cast<std::size_t>(b)].idom)
        if (const auto& w = ways[static_cast<std::size_t>(b)]; w.size() == 1)
            shown(blocks[static_cast<std::size_t>(w[0].first)], w[0].second, v, &s);
    return s;
}
Span span_out(int v, int block, int slot) const
{
    Span s = span_in(v, block);
    shown(blocks[static_cast<std::size_t>(block)], slot, v, &s);
    return s;
}

// what an instruction makes, and whether it can leave the type (or fail its test)
Span made(const Val& v, bool* fits) const
{
    using Wide = __int128;
    const Span all = whole(v.ty);
    *fits = false;
    const auto in = [&](int x) { return span_in(x, v.block); };
    const auto cut = [&](Wide lo, Wide hi) {
        *fits = lo >= all.lo && hi <= all.hi;
        return Span{static_cast<std::int64_t>(std::clamp<Wide>(lo, all.lo, all.hi)), static_cast<std::int64_t>(std::clamp<Wide>(hi, all.lo, all.hi))};
    };
    const Span a = v.a >= 0 && counts(val(v.a).ty) ? in(v.a) : all, b = v.b >= 0 && counts(val(v.b).ty) ? in(v.b) : all;
    if ((v.a >= 0 && a.none()) || (v.b >= 0 && b.none()))
        return {};
    switch (v.op) {
    case V::add: return cut(Wide{a.lo} + b.lo, Wide{a.hi} + b.hi);
    case V::sub: return cut(Wide{a.lo} - b.hi, Wide{a.hi} - b.lo);
    case V::mul: {
        const Wide p[] = {Wide{a.lo} * b.lo, Wide{a.lo} * b.hi, Wide{a.hi} * b.lo, Wide{a.hi} * b.hi};
        return cut(*std::min_element(p, p + 4), *std::max_element(p, p + 4));
    }
    case V::neg: return cut(-Wide{a.hi}, -Wide{a.lo});
    case V::abs: return cut(a.lo > 0 ? a.lo : a.hi < 0 ? -Wide{a.hi} : 0, std::max(-Wide{a.lo}, Wide{a.hi}));
    case V::i2h: case V::h2i: return cut(a.lo, a.hi);
    case V::exact: *fits = a.lo >= -(std::int64_t{1} << 53) && a.hi <= std::int64_t{1} << 53; return all;
    case V::mod: return {0, std::max<std::int64_t>(0, a.lo >= 0 ? std::min(a.hi, b.hi - 1) : b.hi - 1)};
    case V::div:
        if (b.lo == b.hi && b.lo > 0) {
            const auto down = [&](std::int64_t x) { return x >= 0 ? x / b.lo : -((-x + b.lo - 1) / b.lo); };
            return {down(a.lo), down(a.hi)};
        }
        return a.hi < 0 ? all : Span{0, a.hi};   // (a negative one leaves)
    case V::and_:
        if (a.lo >= 0 || b.lo >= 0)
            return {0, a.lo < 0 ? b.hi : b.lo < 0 ? a.hi : std::min(a.hi, b.hi)};
        [[fallthrough]];
    case V::or_: case V::xor_: {
        const std::int64_t most = std::max({a.hi, b.hi, ~a.lo, ~b.lo});
        const auto end = static_cast<std::int64_t>(std::bit_ceil(static_cast<std::uint64_t>(most) + 1));
        return {a.lo >= 0 && b.lo >= 0 ? 0 : -end, end - 1};
    }
    case V::shr:
        if (b.lo == b.hi && b.lo >= 0 && b.lo < 63)
            return {a.lo >> b.lo, a.hi >> b.lo};
        return {std::min<std::int64_t>(a.lo, 0), std::max<std::int64_t>(a.hi, 0)};
    case V::small: return v.imm != 0 ? Span{0, (std::int64_t{1} << 30) - 1} : all;
    case V::size: return {0, std::int64_t{1} << 48};
    case V::idx: return {std::max<std::int64_t>(a.lo, 0), a.lo < 0 && a.lo == a.hi ? std::int64_t{1} << 48 : std::max<std::int64_t>(a.hi, 0)};
    case V::lde:
        switch (v.sh) {
        case 2: return {0, 1};
        case K_I8: return {-128, 127};
        case K_U8: return {0, 255};
        case K_I16: return {-32768, 32767};
        case K_U16: return {0, 65535};
        case K_I32: return {INT32_MIN, INT32_MAX};
        case K_U32: return {0, UINT32_MAX};
        default: return all;
        }
    default: return all;
    }
}

void one_pass()
{
    bool fits = false;
    for (const Block& b : blocks)
        for (const int v : b.ins)
            if (val(v).op != V::ki && counts(val(v).ty))
                spans[static_cast<std::size_t>(v)] = made(val(v), &fits);
}
Span wider(Span was, Span now) const
{
    static constexpr int steps[] = {0, 8, 16, 24, 31, 47, 62};
    Span s = joined(was, now);
    if (s.lo < was.lo)
        for (const int n : steps)
            if (s.lo >= (n == 0 ? 0 : -(std::int64_t{1} << n))) {
                s.lo = n == 0 ? 0 : -(std::int64_t{1} << n);
                break;
            }
    if (s.hi > was.hi)
        for (const int n : steps)
            if (n != 0 && s.hi < std::int64_t{1} << n) {
                s.hi = (std::int64_t{1} << n) - 1;
                break;
            }
    return s;
}

void ranges()
{
    const bool own = opt.range, noted = opt.notes;
    ways.assign(blocks.size(), {});
    for (std::size_t b = 0; b < blocks.size(); b++)
        for (int s = 0; s < blocks[b].kind && blocks[b].kind != 3; s++)
            if (blocks[b].to[s] >= 0)
                ways[static_cast<std::size_t>(blocks[b].to[s])].push_back({static_cast<int>(b), s});
    std::vector<int> phis;
    for (const Block& b : blocks)
        for (const int p : b.phis)
            if (counts(val(p).ty))
                phis.push_back(p);

    // what comes into the unit: tested against its note, or against a power of two well above what it is now
    std::vector<std::pair<int, Span>> asked;
    for (const int v : blocks[0].ins) {
        const Val& x = val(v);
        if ((x.op != V::small && x.op != V::unbh) || val(x.a).op != V::entry)
            continue;
        const auto r = static_cast<std::uint32_t>(val(x.a).imm);
        const std::int64_t is = x.op == V::small ? R[r].i >> 1 : static_cast<std::int64_t>(R[r].u << 16) >> 16;
        Span is_in;
        if (const auto h = at_head.find({loop->pc, r}); noted && h != at_head.end())
            is_in = h->second;
        else if (const auto n = of_register.find(r); noted && n != of_register.end())
            is_in = n->second.span;
        if (is < is_in.lo || is > is_in.hi)
            is_in = {};
        if (own && loop->asked <= 2) {   // (once: a second compile is for one that came out of it)
            const std::uint64_t size = static_cast<std::uint64_t>(is < 0 ? -is : is);
            const int n = size < 1u << 16 ? 24 : size < 1u << 23 ? 31 : size < std::uint64_t{1} << 39 ? 46 : 0;
            const Span s{is < 0 ? -(std::int64_t{1} << n) : 0, (std::int64_t{1} << n) - 1};
            if (n != 0)
                is_in = is_in.none() ? s : Span{std::max(s.lo, is_in.lo), std::min(s.hi, is_in.hi)};
        }
        if (!is_in.none())
            asked.push_back({v, is_in});
    }
    for (auto& [v, s] : asked)   // (a note's may be wider than the type)
        s = {std::max(s.lo, whole(val(v).ty).lo), std::min(s.hi, whole(val(v).ty).hi)};

    std::map<int, Span> taken, most;   // the phis whose note is assumed; with the unit's own analysis, what a wider range stops at
    for (const int p : phis) {
        const auto r = static_cast<std::uint32_t>(val(p).imm);
        const Block& b = blocks[static_cast<std::size_t>(val(p).block)];
        if (!noted || b.loop < 0 || loops[static_cast<std::size_t>(b.loop)].head != val(p).block)
            continue;
        if (const auto h = at_head.find({b.pc, r}); h != at_head.end())
            (own ? most : taken)[p] = h->second;
        else if (const auto n = of_register.find(r); n != of_register.end() && !n->second.span.none())
            (own ? most : taken)[p] = n->second.span;
    }

    const auto comes = [&](int p) {
        Span s;
        const Block& b = blocks[static_cast<std::size_t>(val(p).block)];
        const auto k = static_cast<std::size_t>(std::find(b.phis.begin(), b.phis.end(), p) - b.phis.begin());
        for (const auto& [from, slot] : ways[static_cast<std::size_t>(val(p).block)]) {
            const int a = blocks[static_cast<std::size_t>(from)].args[slot][k];
            s = joined(s, counts(val(a).ty) ? span_out(a, from, slot) : whole(val(p).ty));
        }
        return s;
    };
    const auto start = [&] {
        spans.assign(vals.size(), Span{});
        for (const int p : phis)
            if (const auto t = taken.find(p); t != taken.end())
                spans[static_cast<std::size_t>(p)] = t->second;
            else if (!own)
                spans[static_cast<std::size_t>(p)] = whole(val(p).ty);
    };
    start();
    for (int round = 0;; round++) {
        one_pass();
        for (const auto& [v, s] : asked)
            spans[static_cast<std::size_t>(v)] = s;
        if (!asked.empty()) {   // (what the entry's block makes of them)
            bool fits = false;
            for (const int v : blocks[0].ins)
                if (counts(val(v).ty) && std::none_of(asked.begin(), asked.end(), [&](const auto& x) { return x.first == v; }))
                    spans[static_cast<std::size_t>(v)] = made(val(v), &fits);
        }
        bool changed = false, lost = false;
        for (const int p : phis) {
            Span& s = spans[static_cast<std::size_t>(p)];
            const Span c = comes(p);
            if (c.within(s) || (opt.believes && taken.contains(p)))
                continue;
            if (const auto t = taken.find(p); t != taken.end()) {   // (a round does not keep to it, or it is not shown)
                taken.erase(t);
                lost = true;
                continue;
            }
            const Span w = joined(s, c);
            s = round > 40 ? whole(val(p).ty) : wider(s, c);
            if (const auto m = most.find(p); m != most.end() && w.within(m->second))
                s = {std::max(s.lo, m->second.lo), std::min(s.hi, m->second.hi)};
            changed = true;
        }
        if (lost)
            start();
        else if (!changed)
            break;
    }

    std::vector<std::uint8_t> gone(vals.size(), 0);
    for (std::size_t b = 1; b < blocks.size(); b++)
        for (const int v : blocks[b].ins) {
            Val& x = val(v);
            bool fits = false;
            if (x.sure)
                continue;
            if (check_kind(x) == 1 || x.op == V::exact) {
                made(x, &fits);
                if (fits) {
                    x.sure = true;
                    x.state = -1;
                    needless++;
                }
            } else if ((x.op == V::mod || x.op == V::div) && val(x.a).op != V::ki) {
                const Span a = span_in(x.a, static_cast<int>(b));
                x.c_known = static_cast<std::uint8_t>((!a.none() && a.lo >= 0 ? 1 : 0) | (!a.none() && a.lo >= 0 && a.hi < std::int64_t{1} << 31 ? 2 : 0));
                needless += x.c_known != 0 ? 1 : 0;
            }
        }
    if (needless == 0)
        return;
    for (const auto& [v, s] : asked) {
        if (opt.believes)
            break;
        guards.push_back(s);
        vals.push_back({.op = V::inside, .a = v, .imm = static_cast<std::int64_t>(guards.size()) - 1, .state = loops[0].state, .block = 0});
        blocks[0].ins.push_back(static_cast<int>(vals.size()) - 1);
    }
}
