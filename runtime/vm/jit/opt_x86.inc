// SPDX-License-Identifier: MIT
// Part of opt.inc: a unit's machine code, x86-64 (System V). A linear scan over whole intervals, then one pass that
// writes the code. What a back end of MIR would take the place of.
//
// rdi and rsi stay the frame's registers and record, as in the stencils; rax, rcx, rdx, xmm0 and xmm1 are for within an
// instruction; the others hold values. What finds none is on the machine's stack.

struct X86 {
    enum { RAX, RCX, RDX, RBX, RSP, RBP, RSI, RDI, R8, R9, R10, R11, R12, R13, R14, R15 };
    enum CC : int { O = 0, NO = 1, Bl = 2, AE = 3, E = 4, NEq = 5, BE = 6, Ab = 7, S = 8, P = 10, NP = 11, L_ = 12, GE_ = 13, LE_ = 14, G_ = 15 };
    Unit& u;
    std::string why;
    std::vector<unsigned char> b;
    std::vector<int> loc;            // by value: a register, or -2 - a place on the stack; -1 none
    std::vector<int> from, to;
    std::vector<double> weight;
    std::vector<int> pos, block_from, block_to;
    int slots = 0;
    bool allocates = false;
    std::vector<int> saved;

    struct Fix { std::size_t at; int kind; std::int64_t to; int tail; };   // kind 0 a block, 1 a label, 2 an address
    std::vector<Fix> fixes;
    std::vector<std::int64_t> block_at, labels;
    std::map<int, int> stub;         // by state: its label
    struct EdgeStub { int label, block, slot; };
    std::vector<EdgeStub> edges;

    explicit X86(Unit& unit) : u(unit) {}
    const Val& val(int v) const { return u.val(v); }
    bool xmm(int v) const { return in_xmm(val(v).ty); }

    // -- bytes ---------------------------------------------------------------------------------------

    void byte(int x) { b.push_back(static_cast<unsigned char>(x)); }
    void d32(std::int64_t x) { for (int i = 0; i < 4; i++) byte(static_cast<int>(x >> (8 * i) & 0xff)); }
    void d64(std::uint64_t x) { for (int i = 0; i < 8; i++) byte(static_cast<int>(x >> (8 * i) & 0xff)); }
    // op: the opcode, 0x0f before it in its high byte; pfx 0, 0x66 or 0xf2; w: 64 bits
    void head(int pfx, bool w, int op, int reg, int index, int base, bool low = false)
    {
        if (pfx != 0)
            byte(pfx);
        const int rex = 0x40 | (w ? 8 : 0) | (reg >> 3) << 2 | (index >> 3) << 1 | base >> 3;
        if (rex != 0x40 || low)
            byte(rex);
        if (op > 0xff)
            byte(op >> 8);
        byte(op & 0xff);
    }
    void rr(int pfx, bool w, int op, int reg, int rm, bool low = false)
    {
        head(pfx, w, op, reg, 0, rm, low);
        byte(0xc0 | (reg & 7) << 3 | (rm & 7));
    }
    void rm(int pfx, bool w, int op, int reg, int base, std::int64_t disp, int index = -1, int scale = 0, bool low = false)
    {
        head(pfx, w, op, reg, index < 0 ? 0 : index, base, low);
        const int mod = disp == 0 && (base & 7) != RBP ? 0 : disp >= -128 && disp <= 127 ? 1 : 2;
        const bool sib = index >= 0 || (base & 7) == RSP;
        byte(mod << 6 | (reg & 7) << 3 | (sib ? 4 : base & 7));
        if (sib)
            byte(scale << 6 | (index < 0 ? 4 : index & 7) << 3 | (base & 7));
        if (mod == 1)
            byte(static_cast<int>(disp & 0xff));
        else if (mod == 2)
            d32(disp);
    }
    void rip(bool w, int op, int reg, const void* to, int tail)   // (tail: the bytes of the instruction behind the address)
    {
        head(0, w, op, reg, 0, 0);
        byte((reg & 7) << 3 | 5);
        fixes.push_back({b.size(), 2, static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(to)), tail});
        d32(0);
    }
    enum Alu { ADD, OR, ADC, SBB, AND, SUB, XOR, CMP };
    void alu(Alu o, int d, int s) { rr(0, true, o * 8 + 3, d, s); }
    void alu_i(Alu o, int d, std::int64_t k)
    {
        if (k >= -128 && k <= 127) {
            rr(0, true, 0x83, o, d);
            byte(static_cast<int>(k & 0xff));
        } else {
            rr(0, true, 0x81, o, d);
            d32(k);
        }
    }
    void mov(int d, int s) { if (d != s) rr(0, true, 0x8b, d, s); }
    void movi(int d, std::int64_t k)   // (the flags stay)
    {
        if (k >= 0 && k <= std::int64_t{UINT32_MAX}) {
            if (d > 7)
                byte(0x41);
            byte(0xb8 | (d & 7));
            d32(k);
        } else if (fits(k)) {
            rr(0, true, 0xc7, 0, d);
            d32(k);
        } else {
            byte(0x48 | d >> 3);
            byte(0xb8 | (d & 7));
            d64(static_cast<std::uint64_t>(k));
        }
    }
    static bool fits(std::int64_t k) { return k >= INT32_MIN && k <= INT32_MAX; }
    void shift(int how, int d, int n) { if (n != 0) { rr(0, true, 0xc1, how, d); byte(n); } }   // 4 shl, 5 shr, 7 sar
    void shift_cl(int how, int d) { rr(0, true, 0xd3, how, d); }
    void test(int r, int s) { rr(0, true, 0x85, s, r); }
    void load(int d, int base, std::int64_t disp, int index = -1, int scale = 0) { rm(0, true, 0x8b, d, base, disp, index, scale); }
    void store(int s, int base, std::int64_t disp, int index = -1, int scale = 0) { rm(0, true, 0x89, s, base, disp, index, scale); }
    void store_i(std::int64_t k, int base, std::int64_t disp, int index = -1, int scale = 0) { rm(0, true, 0xc7, 0, base, disp, index, scale); d32(k); }
    void loadx(int d, int base, std::int64_t disp, int index = -1, int scale = 0) { rm(0xf2, false, 0x0f10, d, base, disp, index, scale); }
    void storex(int s, int base, std::int64_t disp, int index = -1, int scale = 0) { rm(0xf2, false, 0x0f11, s, base, disp, index, scale); }
    void movx(int d, int s) { if (d != s) rr(0x66, false, 0x0f28, d, s); }
    void to_x(int d, int g) { rr(0x66, true, 0x0f6e, d, g); }
    void from_x(int g, int x) { rr(0x66, true, 0x0f7e, x, g); }
    void compare_x(int x, int y) { rr(0x66, false, 0x0f2e, x, y); }

    int label() { labels.push_back(-1); return static_cast<int>(labels.size()) - 1; }
    void bind(int l) { labels[static_cast<std::size_t>(l)] = static_cast<std::int64_t>(b.size()); }
    void jump(int kind, std::int64_t to) { byte(0xe9); fixes.push_back({b.size(), kind, to, 0}); d32(0); }
    void jcc(int cc, int kind, std::int64_t to) { byte(0x0f); byte(0x80 | cc); fixes.push_back({b.size(), kind, to, 0}); d32(0); }
    int stub_of(int state)
    {
        const auto [it, fresh] = stub.try_emplace(state, -1);
        if (fresh)
            it->second = label();
        return it->second;
    }
    void leave_if(int cc, int state) { jcc(cc, 1, stub_of(state)); }

    // -- registers --------------------------------------------------------------------------------------

    void use(int v, int p, int block)
    {
        if (v < 0 || val(v).op == V::ki)
            return;
        const auto k = static_cast<std::size_t>(v);
        to[k] = std::max(to[k], p);
        if (u.tracing) {   // (what an exit out of the loop reads, in a block of its own, lives through it too)
            std::uint64_t on_the_way = u.through[static_cast<std::size_t>(block)];
            for (int l = u.blocks[static_cast<std::size_t>(val(v).block)].loop; l >= 0; l = u.loops[static_cast<std::size_t>(l)].parent)
                on_the_way &= ~(std::uint64_t{1} << l);
            for (; on_the_way != 0; on_the_way &= on_the_way - 1)
                to[k] = std::max(to[k], loop_to[static_cast<std::size_t>(std::countr_zero(on_the_way))]);
        }
        double w = 1;
        for (int l = u.blocks[static_cast<std::size_t>(block)].loop; l >= 0; l = u.loops[static_cast<std::size_t>(l)].parent) {
            w *= 10;
            if (!u.in_loop(val(v).block, l))
                to[k] = std::max(to[k], loop_to[static_cast<std::size_t>(l)]);
        }
        weight[k] += w;
    }
    void use_state(int s, int p, int block)
    {
        if (s < 0)
            return;
        for (const auto& [r, v] : u.states[static_cast<std::size_t>(s)].regs) {
            if (val(v).op == V::obj)
                continue;
            const double w = weight[static_cast<std::size_t>(v)];
            use(u.same_bits(v), p, block);
            weight[static_cast<std::size_t>(v)] = w;   // (cold)
        }
        for (const Kept& o : u.states[static_cast<std::size_t>(s)].objects)
            for (const int v : o.fields) {
                if (val(v).op == V::obj)
                    continue;
                const double w = weight[static_cast<std::size_t>(u.same_bits(v))];
                use(u.same_bits(v), p, block);
                weight[static_cast<std::size_t>(u.same_bits(v))] = w;
            }
    }
    std::vector<int> loop_to;
    void intervals()
    {
        const std::size_t n = u.vals.size();
        loc.assign(n, -1);
        from.assign(n, -1);
        to.assign(n, -1);
        weight.assign(n, 0);
        pos.assign(n, -1);
        block_from.assign(u.blocks.size(), 0);
        block_to = block_from;
        loop_to.assign(u.loops.size(), 0);
        int p = 0;
        for (std::size_t k = 0; k < u.blocks.size(); k++, p += 2) {
            block_from[k] = p;
            for (const int v : u.blocks[k].phis)
                from[static_cast<std::size_t>(v)] = to[static_cast<std::size_t>(v)] = p;
            for (const int v : u.blocks[k].ins) {
                p += 2;
                pos[static_cast<std::size_t>(v)] = p;
                from[static_cast<std::size_t>(v)] = to[static_cast<std::size_t>(v)] = p + 1;
            }
            p += 2;
            block_to[k] = p;
            for (int l = u.blocks[k].loop; l >= 0; l = u.loops[static_cast<std::size_t>(l)].parent)
                loop_to[static_cast<std::size_t>(l)] = std::max(loop_to[static_cast<std::size_t>(l)], p + 1);
        }
        for (std::size_t k = 0; k < u.blocks.size(); k++) {
            const Block& x = u.blocks[k];
            const int me = static_cast<int>(k);
            for (const int v : x.ins) {
                const Val& i = val(v);
                const int at = pos[static_cast<std::size_t>(v)];
                use(i.a, at, me);
                use(i.b, at, me);
                use(i.c, at, me);
                if (Unit::may_leave(i.op) || i.op == V::help)
                    use_state(i.state, at + 1, me);
            }
            const int end = block_to[k];
            use(x.ta, end, me);
            use(x.tb, end, me);
            if (x.kind == 3) {
                use_state(x.left, end + 1, me);
                continue;
            }
            for (int s = 0; s < x.kind; s++) {
                if (x.to[s] < 0)
                    use_state(~x.to[s], end + 1, me);
                for (const int v : x.args[s])
                    use(v, end + 1, me);
            }
        }
    }
    static bool nothing(V op)   // (no value of its own: a test, a store, or one that is read as what it tested)
    {
        return op == V::ki || op == V::small || op == V::nn || op == V::ltype || op == V::cls || op == V::hasbit || op == V::exact || op == V::fmov || op == V::notzero || op == V::fnotzero || op == V::ne4 || op == V::stop || op == V::ste || op == V::stf
               || op == V::stg || op == V::app || op == V::obj || op == V::stvm || op == V::help;
    }
    void allocate()
    {
        std::vector<int> order;
        for (std::size_t v = 0; v < u.vals.size(); v++)
            if (from[v] >= 0 && !nothing(val(static_cast<int>(v)).op) && u.same_bits(static_cast<int>(v)) == static_cast<int>(v))
                order.push_back(static_cast<int>(v));
        std::stable_sort(order.begin(), order.end(), [&](int x, int y) { return from[static_cast<std::size_t>(x)] < from[static_cast<std::size_t>(y)]; });
        // where a value would best be: a phi and what comes to it in one register
        std::vector<int> friend_(u.vals.size(), -1);
        for (const Block& x : u.blocks)
            for (int s = 0; s < x.kind && x.kind != 3; s++)
                for (std::size_t k = 0; k < x.args[s].size(); k++) {
                    const int phi = u.blocks[static_cast<std::size_t>(x.to[s])].phis[k], a = x.args[s][k];
                    friend_[static_cast<std::size_t>(a)] = phi;
                    if (friend_[static_cast<std::size_t>(phi)] < 0)
                        friend_[static_cast<std::size_t>(phi)] = a;
                }
        static constexpr int gprs[] = {R8, R9, R10, R11, RBX, RBP, R12, R13, R14, R15};
        std::array<int, 16> in_g, in_x;
        in_g.fill(-2);
        in_x.fill(-2);
        for (const int r : gprs)
            in_g[static_cast<std::size_t>(r)] = -1;
        for (std::size_t r = 2; r < 16; r++)
            in_x[r] = -1;
        for (const int v : order) {
            const auto k = static_cast<std::size_t>(v);
            std::array<int, 16>& in = xmm(v) ? in_x : in_g;
            for (std::array<int, 16>* const x : {&in_x, &in_g})
                for (int& h : *x)
                    if (h >= 0 && to[static_cast<std::size_t>(h)] < from[k])
                        h = -1;
            int r = -1;
            for (const int f : {friend_[k], val(v).a})
                if (r < 0 && f >= 0 && xmm(f) == xmm(v) && loc[static_cast<std::size_t>(f)] >= 0 && in[static_cast<std::size_t>(loc[static_cast<std::size_t>(f)])] == -1)
                    r = loc[static_cast<std::size_t>(f)];
            if (r < 0 && !xmm(v)) {
                for (const int g : gprs)
                    if (r < 0 && in[static_cast<std::size_t>(g)] == -1)
                        r = g;
            } else if (r < 0) {
                for (std::size_t g = 2; g < 16; g++)
                    if (r < 0 && in[g] == -1)
                        r = static_cast<int>(g);
            }
            if (r < 0) {   // the one whose uses are the fewest for its length goes to the stack
                const auto cost = [&](int x) { return weight[static_cast<std::size_t>(x)] / (to[static_cast<std::size_t>(x)] - from[static_cast<std::size_t>(x)] + 1); };
                int least = v;
                for (std::size_t g = 0; g < 16; g++)
                    if (in[g] >= 0 && cost(in[g]) < cost(least))
                        least = in[g];
                if (least != v) {
                    r = loc[static_cast<std::size_t>(least)];
                    loc[static_cast<std::size_t>(least)] = -2 - slots++;
                } else {
                    loc[k] = -2 - slots++;
                    continue;
                }
            }
            loc[k] = r;
            in[static_cast<std::size_t>(r)] = v;
            if (!xmm(v) && (r == RBX || r >= R12 || r == RBP) && std::find(saved.begin(), saved.end(), r) == saved.end())
                saved.push_back(r);
        }
    }
    int at(int v) const { return loc[static_cast<std::size_t>(v)]; }
    static int slot(int l) { return (-2 - l) * 8; }
    // a value in a register: its own, or that scratch
    int g(int v, int scratch)
    {
        if (val(v).op == V::ki) {
            movi(scratch, val(v).imm);
            return scratch;
        }
        if (at(v) >= 0)
            return at(v);
        load(scratch, RSP, slot(at(v)));
        return scratch;
    }
    int x(int v, int scratch)
    {
        if (at(v) >= 0)
            return at(v);
        loadx(scratch, RSP, slot(at(v)));
        return scratch;
    }
    int dst(int v, int scratch) const { return at(v) >= 0 ? at(v) : scratch; }
    void done(int v, int r)   // v is in r
    {
        if (xmm(v)) {
            if (at(v) >= 0)
                movx(at(v), r);
            else if (at(v) < -1)
                storex(r, RSP, slot(at(v)));
        } else if (at(v) >= 0) {
            mov(at(v), r);
        } else if (at(v) < -1) {
            store(r, RSP, slot(at(v)));
        }
    }
    bool imm(int v, std::int64_t* k) const
    {
        if (val(v).op != V::ki || !fits(val(v).imm))
            return false;
        *k = val(v).imm;
        return true;
    }
    void compare_g(int a, int c)
    {
        std::int64_t k;
        const int r = g(a, RAX);
        if (imm(c, &k)) {
            if (k == 0)
                test(r, r);
            else
                alu_i(CMP, r, k);
        } else {
            alu(CMP, r, g(c, RCX));
        }
    }
    static int cc_of(Cond c) { return c == EQ ? E : c == NE ? NEq : c == LT ? L_ : c == LE ? LE_ : c == GT ? G_ : GE_; }

    // -- one value -----------------------------------------------------------------------------------------

    // a test of the tests: every so often one fails that does not
    void tick(int state)
    {
        if (opt.fail == 0)
            return;
        rip(false, 0x83, 0, &opt.guards, 1);
        byte(1);
        rip(false, 0xf7, 0, &opt.guards, 4);
        d32(opt.fail - 1);
        leave_if(E, state);
    }
    void arith(int id, const Val& v)
    {
        std::int64_t k;
        const int sh = v.sh;
        const bool swaps = v.op != V::sub;
        int a = v.a, c = v.b;
        if (swaps && val(a).op == V::ki)
            std::swap(a, c);
        const Alu o = v.op == V::add ? ADD : v.op == V::sub ? SUB : v.op == V::and_ ? AND : v.op == V::or_ ? OR : XOR;
        if (v.op == V::mul) {
            if (val(c).op == V::ki && fits(val(c).imm >> sh)) {
                const int d = dst(id, RAX);
                rr(0, true, 0x69, d, g(a, RAX));
                d32(val(c).imm >> sh);
                leave_if(O, v.state);
                done(id, d);
                return;
            }
            mov(RAX, g(a, RAX));
            shift(7, RAX, sh);
            rr(0, true, 0x0faf, RAX, g(c, RCX));
            leave_if(O, v.state);
            done(id, RAX);
            return;
        }
        int d = dst(id, RAX);
        if (val(c).op != V::ki && at(c) == d && at(c) >= 0) {
            if (swaps && at(a) != d)
                std::swap(a, c);
            else if (at(a) != d)
                d = RAX;
        }
        if (imm(c, &k)) {
            mov(d, g(a, d));
            alu_i(o, d, k);
        } else {
            const int y = g(c, RCX);
            mov(d, g(a, d));
            alu(o, d, y);
        }
        if (v.op == V::add || v.op == V::sub)
            leave_if(O, v.state);
        done(id, d);
    }
    // x % c and x // c, of ints whose words are 1 << sh times them
    void divide(int id, const Val& v)
    {
        const bool mod = v.op == V::mod;
        const int sh = v.sh;
        const std::int64_t c = val(v.b).op == V::ki ? val(v.b).imm >> sh : 0;
        if (c > 0 && std::has_single_bit(static_cast<std::uint64_t>(c))) {   // (floored, as Python's)
            const int d = dst(id, RAX);
            if (mod) {
                const std::int64_t mask = ((c - 1) << sh) | ((std::int64_t{1} << sh) - 1);
                if (fits(mask)) {
                    mov(d, g(v.a, d));
                    alu_i(AND, d, mask);
                } else {
                    movi(RCX, mask);
                    mov(d, g(v.a, d));
                    alu(AND, d, RCX);
                }
            } else {
                mov(d, g(v.a, d));
                shift(7, d, std::countr_zero(static_cast<std::uint64_t>(c)));
                alu_i(AND, d, -(std::int64_t{1} << sh));
            }
            done(id, d);
            return;
        }
        mov(RAX, g(v.a, RAX));
        test(RAX, RAX);
        leave_if(S, v.state);
        shift(5, RAX, sh);
        const int slow = label(), end = label();
        if (c > 0 && c < (std::int64_t{1} << 31)) {
            // below 2**31: a multiplication and a shift. M = 2**(31+l) // c + 1 with 2**l >= c is exact there
            const int l = std::bit_width(static_cast<std::uint64_t>(c - 1));
            const std::uint64_t m = (std::uint64_t{1} << (31 + l)) / static_cast<std::uint64_t>(c) + 1;
            mov(RDX, RAX);
            shift(5, RDX, 31);
            jcc(NEq, 1, slow);
            movi(RCX, static_cast<std::int64_t>(m));
            rr(0, true, 0x0faf, RCX, RAX);
            shift(5, RCX, 31 + l);
            if (mod) {
                rr(0, true, 0x69, RCX, RCX);
                d32(c);
                alu(SUB, RAX, RCX);
            } else {
                mov(RAX, RCX);
            }
            jump(1, end);
            bind(slow);
            movi(RCX, c);
        } else {
            mov(RCX, g(v.b, RCX));
            test(RCX, RCX);
            leave_if(LE_, v.state);
            shift(5, RCX, sh);
            mov(RDX, RAX);
            alu(OR, RDX, RCX);
            shift(5, RDX, 32);
            jcc(NEq, 1, slow);
            rr(0, false, 0x33, RDX, RDX);
            rr(0, false, 0xf7, 6, RCX);
            if (mod)
                rr(0, false, 0x8b, RAX, RDX);
            jump(1, end);
            bind(slow);
        }
        rr(0, false, 0x33, RDX, RDX);
        rr(0, true, 0xf7, 6, RCX);
        if (mod)
            mov(RAX, RDX);
        bind(end);
        shift(4, RAX, sh);
        done(id, RAX);
    }
    void shifts(int id, const Val& v)
    {
        const bool left = v.op == V::shl;
        const int sh = v.sh, most = sh == 16 ? 47 : left ? 61 : 63;
        const bool known = val(v.b).op == V::ki;
        const std::int64_t n = known ? val(v.b).imm >> sh : 0;
        if (known && (n < 0 || n > most)) {
            jump(1, stub_of(v.state));
            return;
        }
        if (!known) {
            mov(RCX, g(v.b, RCX));
            shift(7, RCX, sh);
            alu_i(CMP, RCX, most);
            leave_if(Ab, v.state);
        }
        mov(RAX, g(v.a, RAX));
        const auto by = [&](int how, int r) { known ? shift(how, r, static_cast<int>(n)) : shift_cl(how, r); };
        if (left) {
            by(4, RAX);
            mov(RDX, RAX);
            by(7, RDX);
            if (at(v.a) >= 0) {
                alu(CMP, RDX, at(v.a));
            } else {
                mov(RCX, RCX);
                alu(CMP, RDX, g(v.a, RCX));
            }
            leave_if(NEq, v.state);
        } else {
            by(7, RAX);
            alu_i(AND, RAX, -(std::int64_t{1} << sh));
        }
        done(id, RAX);
    }
    void box_float(int d, int from_xmm, int scratch)   // (every nan is one)
    {
        const int number = label();
        compare_x(from_xmm, from_xmm);
        from_x(d, from_xmm);
        jcc(NP, 1, number);
        movi(d, 0x7ff8000000000000ll);
        bind(number);
        movi(scratch, static_cast<std::int64_t>(anyw::float_offset));
        alu(ADD, d, scratch);
    }
    void box_int(int d)
    {
        shift(5, d, 16);
        movi(RCX, static_cast<std::int64_t>(anyw::int_tag));
        alu(OR, d, RCX);
    }
    void value(int id)
    {
        const Val& v = val(id);
        std::int64_t k;
        if (Unit::may_leave(v.op) && v.op != V::stop)
            tick(v.state);
        switch (v.op) {
        case V::phi: case V::ki: case V::fmov: break;
        case V::entry:
            if (xmm(id)) {
                const int d = dst(id, 0);
                loadx(d, RDI, v.imm * 8);
                done(id, d);
            } else {
                const int d = dst(id, RAX);
                load(d, RDI, v.imm * 8);
                done(id, d);
            }
            break;
        case V::kf: {
            const int d = dst(id, 0);
            if (v.imm == 0) {
                rr(0, false, 0x0f57, d, d);
            } else {
                movi(RAX, v.imm);
                to_x(d, RAX);
            }
            done(id, d);
            break;
        }
        case V::add: case V::sub: case V::mul: case V::and_: case V::or_: case V::xor_: arith(id, v); break;
        case V::mod: case V::div: divide(id, v); break;
        case V::shl: case V::shr: shifts(id, v); break;
        case V::neg: {
            const int d = dst(id, RAX);
            mov(d, g(v.a, d));
            rr(0, true, 0xf7, 3, d);
            leave_if(O, v.state);
            done(id, d);
            break;
        }
        case V::abs: {
            const int a = g(v.a, RCX);
            mov(RAX, a);
            rr(0, true, 0xf7, 3, RAX);
            leave_if(O, v.state);
            rr(0, true, 0x0f48, RAX, a);
            done(id, RAX);
            break;
        }
        case V::fadd: case V::fsub: case V::fmul: case V::fdiv: {
            const int op = v.op == V::fadd ? 0x0f58 : v.op == V::fsub ? 0x0f5c : v.op == V::fmul ? 0x0f59 : 0x0f5e;
            int d = dst(id, 0), a = x(v.a, 0), c = x(v.b, 1);
            if (c == d && a != d) {
                if (v.op == V::fadd || v.op == V::fmul)
                    std::swap(a, c);
                else
                    d = 0;
            }
            if (d == 0 && c == 0)
                why = "a scratch register read twice";
            movx(d, a);
            rr(0xf2, false, op, d, c);
            done(id, d);
            break;
        }
        case V::fneg: case V::fabs: {
            from_x(RAX, x(v.a, 0));
            if (v.op == V::fneg) {
                movi(RCX, INT64_MIN);
                alu(XOR, RAX, RCX);
            } else {
                shift(4, RAX, 1);
                shift(5, RAX, 1);
            }
            const int d = dst(id, 0);
            to_x(d, RAX);
            done(id, d);
            break;
        }
        case V::fsqrt: {
            const int a = x(v.a, 0), d = dst(id, 0);
            rr(0, false, 0x0f57, 1, 1);
            compare_x(a, 1);
            leave_if(Bl, v.state);
            rr(0xf2, false, 0x0f51, d, a);
            done(id, d);
            break;
        }
        case V::i2f: {
            mov(RAX, g(v.a, RAX));
            shift(7, RAX, v.sh);
            const int d = dst(id, 0);
            rr(0, false, 0x0f57, d, d);
            rr(0xf2, true, 0x0f2a, d, RAX);
            done(id, d);
            break;
        }
        case V::f2i:
            rr(0xf2, true, 0x0f2c, RAX, x(v.a, 0));
            rr(0, true, 0x69, RCX, RAX);
            d32(4);
            leave_if(O, v.state);
            alu(ADD, RAX, RAX);
            done(id, RAX);
            break;
        case V::h2i: {
            const int d = dst(id, RAX);
            mov(d, g(v.a, d));
            shift(7, d, 15);
            done(id, d);
            break;
        }
        case V::i2h: {
            const int d = dst(id, RAX);
            rr(0, true, 0x69, d, g(v.a, RAX));
            d32(32768);
            leave_if(O, v.state);
            done(id, d);
            break;
        }
        case V::cmpi: case V::cmpf: {
            if (v.op == V::cmpi) {
                compare_g(v.a, v.b);
                set_cc(cc_of(static_cast<Cond>(v.sh)), RAX);
            } else {
                const auto c = static_cast<Cond>(v.sh);
                const bool turn = c == LT || c == LE;
                const int a = x(v.a, 0), y = x(v.b, 1);
                compare_x(turn ? y : a, turn ? a : y);
                if (c == EQ || c == NE) {
                    set_cc(c == EQ ? NP : P, RCX);
                    set_cc(c == EQ ? E : NEq, RAX);
                    alu(c == EQ ? AND : OR, RAX, RCX);
                } else {
                    set_cc(c == LT || c == GT ? Ab : AE, RAX);
                }
            }
            rr(0, false, 0x0fb6, RAX, RAX);
            alu(ADD, RAX, RAX);
            done(id, RAX);
            break;
        }
        case V::bitf: { const int d = dst(id, 0); to_x(d, g(v.a, RAX)); done(id, d); break; }
        case V::fbit: { const int d = dst(id, RAX); from_x(d, x(v.a, 0)); done(id, d); break; }
        case V::boxh: { const int d = dst(id, RAX); mov(d, g(v.a, d)); box_int(d); done(id, d); break; }
        case V::boxb: { const int d = dst(id, RAX); mov(d, g(v.a, d)); shift(5, d, 1); alu_i(ADD, d, 6); done(id, d); break; }
        case V::boxg: box_float(RAX, x(v.a, 0), RCX); done(id, RAX); break;
        case V::unbh: {
            const int a = g(v.a, RCX);
            mov(RAX, a);
            shift(7, RAX, 48);
            alu_i(CMP, RAX, -1);
            leave_if(NEq, v.state);
            const int d = dst(id, RAX);
            mov(d, a);
            shift(4, d, 16);
            done(id, d);
            break;
        }
        case V::unbg: {
            movi(RAX, -static_cast<std::int64_t>(anyw::float_offset));
            alu(ADD, RAX, g(v.a, RCX));
            movi(RCX, static_cast<std::int64_t>(anyw::int_tag - anyw::float_offset));
            alu(CMP, RAX, RCX);
            leave_if(AE, v.state);
            const int d = dst(id, 0);
            to_x(d, RAX);
            done(id, d);
            break;
        }
        case V::small: {
            const int a = g(v.a, RAX);
            rr(0, true, 0xf7, 0, a);
            d32(1);
            leave_if(NEq, v.state);
            break;
        }
        case V::nn: case V::notzero: {
            const int a = g(v.a, RAX);
            test(a, a);
            leave_if(E, v.state);
            break;
        }
        case V::ltype: {
            const int a = g(v.a, RCX);
            mov(RAX, a);
            shift(5, RAX, 48);
            leave_if(NEq, v.state);
            alu_i(CMP, a, 7);
            leave_if(BE, v.state);
            rip(true, 0x8d, RAX, &ListObject<Word>::gc_type, 0);
            rm(0, true, 0x3b, RAX, a, 0);
            leave_if(NEq, v.state);
            break;
        }
        case V::cls: {
            const int a = g(v.a, RCX);
            mov(RAX, a);
            shift(5, RAX, 48);
            leave_if(NEq, v.state);
            alu_i(CMP, a, 7);
            leave_if(BE, v.state);
            movi(RAX, v.imm);
            rm(0, true, 0x3b, RAX, a, 0);
            leave_if(NEq, v.state);
            break;
        }
        case V::iscls: {
            const int a = g(v.a, RCX), no = label(), end = label();
            mov(RAX, a);
            shift(5, RAX, 48);
            jcc(NEq, 1, no);
            alu_i(CMP, a, 7);
            jcc(BE, 1, no);
            movi(RAX, v.imm);
            rm(0, true, 0x3b, RAX, a, 0);
            jcc(NEq, 1, no);
            movi(RAX, 2);
            jump(1, end);
            bind(no);
            movi(RAX, 0);
            bind(end);
            done(id, RAX);
            break;
        }
        case V::exact:
            movi(RAX, std::int64_t{1} << 54);
            alu(ADD, RAX, g(v.a, RCX));
            movi(RCX, std::int64_t{1} << 55);
            alu(CMP, RAX, RCX);
            leave_if(Ab, v.state);
            break;
        case V::hasbit:
            movi(RCX, v.imm);
            test(g(v.a, RAX), RCX);
            leave_if(E, v.state);
            break;
        case V::idx:
            if (imm(v.a, &k) && k < 0) {
                const int d = dst(id, RAX);
                mov(d, g(v.b, d));
                alu_i(ADD, d, k);
                leave_if(S, v.state);
                done(id, d);
            } else if (imm(v.a, &k)) {
                alu_i(CMP, g(v.b, RAX), k);
                leave_if(BE, v.state);
            } else {
                alu(CMP, g(v.a, RAX), g(v.b, RCX));
                leave_if(AE, v.state);
            }
            break;
        case V::fnotzero: {
            const int nan = label(), a = x(v.a, 0);
            rr(0, false, 0x0f57, 1, 1);
            compare_x(a, 1);
            jcc(P, 1, nan);
            leave_if(E, v.state);
            bind(nan);
            break;
        }
        case V::ne4: alu_i(CMP, g(v.a, RAX), 4); leave_if(E, v.state); break;
        case V::stop:
            rip(false, 0x83, 7, &snakehead::detail::interrupt_state, 1);
            byte(0);
            leave_if(NEq, v.state);
#if !defined(SNAKEHEAD_GC_MINI)
            if (allocates) {   // (a step of the collector's is due)
                movi(RAX, static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(&snakehead::gc::current_heap().state.to_step)));
                rm(0, true, 0x83, 7, RAX, 0);
                byte(0);
                leave_if(GE_, v.state);
            }
#endif
            break;
        case V::obj: break;
        case V::alloc: {
            if (v.sh == 1)
                call(id, &h_tuple, [&] { movi(RDI, v.imm & 0xffffffff); movi(RSI, v.imm >> 32); });
            else
                call(id, &h_new, [&] { movi(RDI, v.imm); });
            done(id, RAX);
            break;
        }
        case V::stvm:
            if (val(v.c).op == V::ki && fits(val(v.c).imm))
                store_i(val(v.c).imm, RDI, v.imm * 8);
            else if (val(v.c).op != V::ki && xmm(v.c))
                storex(x(v.c, 0), RDI, v.imm * 8);
            else
                store(g(v.c, RAX), RDI, v.imm * 8);
            break;
        case V::ldvm:
            if (xmm(id)) {
                const int d = dst(id, 0);
                loadx(d, RDI, v.imm * 8);
                done(id, d);
            } else {
                const int d = dst(id, RAX);
                load(d, RDI, v.imm * 8);
                done(id, d);
            }
            break;
        case V::help: {
            const Help h = u.helps[static_cast<std::size_t>(v.imm)];
            call(id, h.f, [&] {
                rm(0, true, 0x8d, RDI, RDI, std::int64_t{h.base} * 8);
                movi(RSI, h.fn->code[h.pc]);
                movi(RDX, static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(h.fn->image)));
                movi(RCX, static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(h.fn->code + h.pc)));
                movi(R8, static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(h.cell)));
            });
            test(RAX, RAX);
            leave_if(NEq, v.state);
            break;
        }
        case V::size: { const int d = dst(id, RAX); load(d, g(v.a, RAX), offsetof(L, size)); alu(ADD, d, d); done(id, d); break; }
        case V::data: { const int d = dst(id, RAX); load(d, g(v.a, RAX), offsetof(L, data)); done(id, d); break; }
        case V::lde: {
            const int d = g(v.a, RCX);
            const bool known = imm(v.b, &k);
            const int i = known ? -1 : g(v.b, RAX);
            if (v.sh == 2) {
                if (!known) {
                    mov(RAX, i);
                    shift(5, RAX, 1);
                }
                rm(0, false, 0x0fb6, RAX, d, known ? k / 2 : 0, known ? -1 : RAX);
                alu(ADD, RAX, RAX);
                done(id, RAX);
            } else if (xmm(id)) {
                const int r = dst(id, 0);
                loadx(r, d, known ? k * 4 : 0, i, 2);
                done(id, r);
            } else {
                const int r = dst(id, RAX);
                load(r, d, known ? k * 4 : 0, i, 2);
                done(id, r);
            }
            break;
        }
        case V::ste: {
            const int d = g(v.a, RCX);
            const bool known = imm(v.b, &k);
            const int i = known ? -1 : g(v.b, RAX);
            std::int64_t y;
            if (v.sh == 2) {
                if (!known) {
                    mov(RAX, i);
                    shift(5, RAX, 1);
                }
                const std::int64_t disp = known ? k / 2 : 0;
                if (val(v.c).op == V::ki) {
                    rm(0, false, 0xc6, 0, d, disp, known ? -1 : RAX);
                    byte(val(v.c).imm != 0 ? 1 : 0);
                } else {
                    const int s = g(v.c, RDX);
                    test(s, s);
                    set_cc(NEq, RDX);
                    rm(0, false, 0x88, RDX, d, disp, known ? -1 : RAX);
                }
            } else if (v.sh == 1) {
                storex(x(v.c, 0), d, known ? k * 4 : 0, i, 2);
            } else if (imm(v.c, &y)) {
                store_i(y, d, known ? k * 4 : 0, i, 2);
            } else {
                store(g(v.c, RDX), d, known ? k * 4 : 0, i, 2);
            }
            break;
        }
        case V::ldf: {
            const int o = g(v.a, RAX);
            if (xmm(id)) {
                const int d = dst(id, 0);
                loadx(d, o, v.imm);
                done(id, d);
            } else {
                const int d = dst(id, RAX);
                load(d, o, v.imm);
                done(id, d);
            }
            break;
        }
        case V::stf: {
            const int o = g(v.a, RAX);
            if (val(v.c).op != V::ki && xmm(v.c))
                storex(x(v.c, 0), o, v.imm);
            else
                store(g(v.c, RCX), o, v.imm);
            break;
        }
        case V::ldg: case V::ldk:
            movi(RAX, v.imm);
            if (xmm(id)) {
                const int d = dst(id, 0);
                loadx(d, RAX, 0);
                done(id, d);
            } else {
                const int d = dst(id, RAX);
                load(d, RAX, 0);
                done(id, d);
            }
            break;
        case V::stg:
            movi(RAX, v.imm);
            if (val(v.c).op != V::ki && xmm(v.c))
                storex(x(v.c, 0), RAX, 0);
            else
                store(g(v.c, RCX), RAX, 0);
            break;
        case V::app: {
            const int l = g(v.a, RDX);
            load(RAX, l, offsetof(L, size));
            rm(0, true, 0x3b, RAX, l, offsetof(L, capacity));
            leave_if(E, v.state);
            load(RCX, l, offsetof(L, data));
            if (v.sh == 1) {
                storex(x(v.c, 0), RCX, 0, RAX, 3);
            } else {
                // (the list may be in rdx: the value's scratch is freed by the size's, read again after)
                const bool own = val(v.c).op != V::ki && at(v.c) >= 0;
                const int s = own ? at(v.c) : l == RDX ? -1 : g(v.c, RDX);
                if (s < 0) {
                    rm(0, true, 0x8d, RCX, RCX, 0, RAX, v.sh == 2 ? 0 : 3);
                    const int y = g(v.c, RAX);
                    if (v.sh == 2) {
                        test(y, y);
                        set_cc(NEq, RAX);
                        rm(0, false, 0x88, RAX, RCX, 0);
                    } else {
                        store(y, RCX, 0);
                    }
                } else if (v.sh == 2) {
                    alu(ADD, RCX, RAX);
                    test(s, s);
                    set_cc(NEq, RAX);
                    rm(0, false, 0x88, RAX, RCX, 0);
                } else {
                    store(s, RCX, 0, RAX, 3);
                }
            }
            rm(0, true, 0x83, 0, l, offsetof(L, size));
            byte(1);
            break;
        }
        }
    }
    // A call at a value's place; `args` writes the arguments, from registers as they are. The answer is in rax
    template <class To, class Args>
    void call(int id, To* to_, const Args& args)
    {
        // (what lives in a register that a call may change is on the stack meanwhile, where the collector sees it too)
        std::vector<std::pair<int, bool>> keep = {{RDI, false}, {RSI, false}};
        const int here_ = pos[static_cast<std::size_t>(id)];
        for (std::size_t k = 0; k < loc.size(); k++)
            if (loc[k] >= 0 && from[k] < here_ && to[k] > here_) {
                const bool fl = xmm(static_cast<int>(k));
                const std::pair<int, bool> one{loc[k], fl};
                if ((fl || (loc[k] >= R8 && loc[k] <= R11)) && std::find(keep.begin(), keep.end(), one) == keep.end())
                    keep.push_back(one);
            }
        const auto n = static_cast<int>(keep.size() * 8);
        const int room_ = n + (8 + static_cast<int>(saved.size()) * 8 + frame() + n) % 16;
        alu_i(SUB, RSP, room_);
        for (std::size_t k = 0; k < keep.size(); k++)
            keep[k].second ? storex(keep[k].first, RSP, static_cast<std::int64_t>(k) * 8) : store(keep[k].first, RSP, static_cast<std::int64_t>(k) * 8);
        args();
        byte(0xe8);
        fixes.push_back({b.size(), 2, static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(to_)), 0});
        d32(0);
        for (std::size_t k = 0; k < keep.size(); k++)
            keep[k].second ? loadx(keep[k].first, RSP, static_cast<std::int64_t>(k) * 8) : load(keep[k].first, RSP, static_cast<std::int64_t>(k) * 8);
        alu_i(ADD, RSP, room_);
    }
    void set_cc(int cc, int r) { rr(0, false, 0x0f90 | cc, 0, r); }   // (r: rax, rcx or rdx)

    // -- blocks ---------------------------------------------------------------------------------------------

    bool moves(int block, int slot_, bool write)
    {
        const Block& k = u.blocks[static_cast<std::size_t>(block)];
        if (k.to[slot_] < 0)
            return false;
        const std::vector<int>& phis = u.blocks[static_cast<std::size_t>(k.to[slot_])].phis;
        struct Move { int to, from, value; bool x; };   // (places; `value` a constant, or -1)
        std::vector<Move> left;
        for (std::size_t i = 0; i < phis.size(); i++) {
            const int a = k.args[slot_][i], p = phis[i];
            if (at(p) == -1)
                continue;
            if (val(a).op == V::ki)
                left.push_back({at(p), 99, a, xmm(p)});
            else if (at(a) != at(p))
                left.push_back({at(p), at(a), -1, xmm(p)});
        }
        if (!write)
            return !left.empty();
        const auto copy = [&](int d, int s, bool fl) {
            if (fl) {
                const int r = s >= 0 ? s : 1;
                if (s < 0)
                    loadx(1, RSP, slot(s));
                if (d >= 0)
                    movx(d, r);
                else
                    storex(r, RSP, slot(d));
            } else {
                const int r = s >= 0 ? s : RCX;
                if (s < 0)
                    load(RCX, RSP, slot(s));
                if (d >= 0)
                    mov(d, r);
                else
                    store(r, RSP, slot(d));
            }
        };
        while (!left.empty()) {
            bool some = false;
            for (std::size_t i = 0; i < left.size(); i++) {
                const Move m = left[i];
                bool read = false;
                for (std::size_t j = 0; j < left.size(); j++)
                    read |= j != i && left[j].value < 0 && left[j].from == m.to && (left[j].x == m.x || m.to < 0);
                if (read)
                    continue;
                if (m.value >= 0) {
                    if (m.to >= 0) {
                        movi(m.to, val(m.value).imm);
                    } else {
                        movi(RCX, val(m.value).imm);
                        store(RCX, RSP, slot(m.to));
                    }
                } else {
                    copy(m.to, m.from, m.x);
                }
                left.erase(left.begin() + static_cast<std::ptrdiff_t>(i));
                some = true;
                break;
            }
            if (some)
                continue;
            // a ring: one of them by way of rax or xmm0
            const Move m = left[0];
            copy(m.x ? 0 : RAX, m.from, m.x);
            for (Move& o : left)
                if (o.from == m.from && o.x == m.x)
                    o.from = m.x ? 0 : RAX;
        }
        return true;
    }
    // jumps where the block's condition holds (or, `no`, where it does not)
    void branch(const Block& k, bool no, int kind, std::int64_t to_)
    {
        if (k.test == V::cmpf) {
            const bool turn = k.cond == LT || k.cond == LE;
            const int a = x(k.ta, 0), y = x(k.tb, 1);
            compare_x(turn ? y : a, turn ? a : y);
            if (k.cond == EQ || k.cond == NE) {
                if ((k.cond == NE) != no) {   // (unequal, or no number)
                    jcc(P, kind, to_);
                    jcc(NEq, kind, to_);
                } else {
                    const int nan = label();
                    jcc(P, 1, nan);
                    jcc(E, kind, to_);
                    bind(nan);
                }
                return;
            }
            const bool strict = k.cond == LT || k.cond == GT;
            jcc(no ? (strict ? BE : Bl) : strict ? Ab : AE, kind, to_);
            return;
        }
        if (k.test == V::cmpi) {
            compare_g(k.ta, k.tb);
            jcc(cc_of(no ? inverse(k.cond) : k.cond), kind, to_);
            return;
        }
        const int a = g(k.ta, RAX);
        test(a, a);
        jcc(no ? E : NEq, kind, to_);
    }
    void go(int block, int slot_)   // the moves of an edge, and on to its block
    {
        const Block& k = u.blocks[static_cast<std::size_t>(block)];
        if (k.to[slot_] < 0) {
            jump(1, stub_of(~k.to[slot_]));
            return;
        }
        moves(block, slot_, true);
        if (k.to[slot_] != block + 1)
            jump(0, k.to[slot_]);
    }
    void end_of(int block)
    {
        const Block& k = u.blocks[static_cast<std::size_t>(block)];
        if (k.kind == 3) {
            jump(1, stub_of(k.left));
        } else if (k.kind == 1) {
            go(block, 0);
        } else {
            const auto plain = [&](int s) { return k.to[s] < 0 || !moves(block, s, false); };
            const auto target = [&](int s) { return std::pair<int, std::int64_t>(k.to[s] < 0 ? 1 : 0, k.to[s] < 0 ? stub_of(~k.to[s]) : k.to[s]); };
            const bool back = k.to[0] >= 0 && k.to[0] <= block;
            if (plain(0) && (back || k.to[1] == block + 1 || !plain(1) || k.to[0] < 0)) {
                branch(k, false, target(0).first, target(0).second);
                go(block, 1);
            } else if (plain(1)) {
                branch(k, true, target(1).first, target(1).second);
                go(block, 0);
            } else {
                edges.push_back({label(), block, 1});
                branch(k, true, 1, edges.back().label);
                go(block, 0);
            }
        }
    }
    void restore()
    {
        if (frame() != 0)
            alu_i(ADD, RSP, frame());
        for (std::size_t i = saved.size(); i-- != 0;) {
            if (saved[i] > 7)
                byte(0x41);
            byte(0x58 | (saved[i] & 7));
        }
    }
    int frame() const { return slots * 8; }

    // a value as its VM register or its field holds it. (By way of rax, rcx and xmm0)
    void write_word(int raw, int base, std::int64_t at_)
    {
        const int v = u.same_bits(raw);
        const T ty = val(raw).ty;
        if (val(v).op == V::ki) {
            const std::int64_t k = ty == T::H ? static_cast<std::int64_t>(static_cast<std::uint64_t>(val(v).imm) >> 16 | anyw::int_tag) : val(v).imm;
            if (fits(k)) {
                store_i(k, base, at_);
            } else {
                movi(RAX, k);
                store(RAX, base, at_);
            }
        } else if (ty == T::F) {
            storex(x(v, 0), base, at_);
        } else if (ty == T::G) {
            box_float(RAX, x(v, 0), RCX);
            store(RAX, base, at_);
        } else if (ty == T::H) {
            mov(RAX, g(v, RAX));
            box_int(RAX);
            store(RAX, base, at_);
        } else {
            store(g(v, RAX), base, at_);
        }
    }

    // tracing: an exit writes the registers and the fields of the objects to make, and leave_unit does the rest; one that
    // makes nothing goes on in the baseline's code, but for its count
    std::vector<std::unique_ptr<ExitRec>> exits;
    void trace_stubs()
    {
        for (std::size_t i = 0; i < edges.size(); i++) {
            bind(edges[i].label);
            const EdgeStub e = edges[i];
            moves(e.block, e.slot, true);
            jump(0, u.blocks[static_cast<std::size_t>(e.block)].to[e.slot]);
        }
        for (const auto& [id, l] : stub) {
            const State& s = u.states[static_cast<std::size_t>(id)];
            bind(l);
            exits.push_back(std::make_unique<ExitRec>());
            ExitRec& x_ = *exits.back();
            x_.left = static_cast<std::int32_t>(opt.side);
            x_.loop = u.loop;
            x_.path = s.path;
            x_.step = s.step;
            x_.pc = s.pc;
            x_.counts = s.path < 0 && !s.quiet && !s.raises;
            x_.raises = s.raises;
            x_.same = s.same;
            x_.frames = s.frames;
            const auto index = [&](int v) {
                for (std::size_t k = 0; k < s.objects.size(); k++)
                    if (s.objects[k].id == v)
                        return static_cast<std::uint32_t>(k);
                why = "an object lost";
                return std::uint32_t{0};
            };
            std::uint32_t words = 0;
            for (const Kept& o : s.objects) {
                Made m{o.cls, static_cast<std::uint32_t>(o.fields.size()), o.tref, words, {}};
                for (std::size_t k = 0; k < o.fields.size(); k++)
                    if (val(o.fields[k]).op == V::obj)
                        m.refs.push_back({static_cast<std::uint32_t>(k), index(o.fields[k])});
                words += static_cast<std::uint32_t>(o.fields.size());
                x_.objects.push_back(std::move(m));
            }
            if (words > 1024 || s.objects.size() > 256) {
                why = "an exit of many objects";
                return;
            }
            for (const auto& [r, raw] : s.regs)
                if (val(raw).op == V::obj)
                    x_.regs.push_back({r, index(raw)});
                else
                    write_word(raw, RDI, std::int64_t{r} * 8);
            if (words != 0) {
                movi(RDX, static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(exit_words)));
                std::int64_t at_ = 0;
                for (const Kept& o : s.objects)
                    for (const int f : o.fields) {
                        if (val(f).op == V::obj)
                            store_i(0, RDX, at_);
                        else
                            write_word(f, RDX, at_);
                        at_ += 8;
                    }
            }
            const FnCode::Entry e = s.frames.empty() ? u.code->entries[s.pc] : FnCode::Entry{};
            if (s.on && s.frames.empty() && s.objects.empty() && e.at != 0) {
                const int hot = label();
                if (s.path >= 0) {
                    movi(RCX, static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(&x_)));
                    rm(0, false, 0x83, 5, RCX, offsetof(ExitRec, left));
                    byte(1);
                    jcc(S, 1, hot);
                }
                if (e.t >= 0)
                    load(RDX, RDI, std::int64_t{e.t} * 8);
                if (e.f >= 0)
                    loadx(0, RDI, std::int64_t{e.f} * 8);
                restore();
                jump(2, static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(cache.base + e.at)));
                if (s.path < 0)
                    continue;
                bind(hot);
            }
            restore();
            movi(RDI, static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(&x_)));
            jump(2, static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(&leave_unit)));
        }
    }

    // what leaves: the VM registers that are not up to date, and the pc
    void stubs()
    {
        if (u.tracing) {
            trace_stubs();
            return;
        }
        const int out = label();
        bool any = false;
        for (std::size_t i = 0; i < edges.size(); i++) {   // (before the states': an edge may lead to none)
            bind(edges[i].label);
            const EdgeStub e = edges[i];
            moves(e.block, e.slot, true);
            jump(0, u.blocks[static_cast<std::size_t>(e.block)].to[e.slot]);
        }
        for (const auto& [id, l] : stub) {
            const State& s = u.states[static_cast<std::size_t>(id)];
            bind(l);
            for (const auto& [r, raw] : s.regs) {
                write_word(raw, RDI, std::int64_t{r} * 8);
            }
            const FnCode::Entry e = u.code->entries[s.pc];
            if (s.on && e.at != 0) {
                if (e.t >= 0)
                    load(RDX, RDI, std::int64_t{e.t} * 8);
                if (e.f >= 0)
                    loadx(0, RDI, std::int64_t{e.f} * 8);
                restore();
                jump(2, static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(cache.base + e.at)));
            } else {
                movi(RAX, s.pc);
                if (u.deepest != 0) {   // (the frames to make: kept with the loop)
                    if (!s.frames.empty())
                        made.push_back(std::make_unique<std::vector<Inlined>>(s.frames));
                    movi(RDX, s.frames.empty() ? 0 : static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(made.back().get())));
                }
                jump(1, out);
                any = true;
            }
        }
        if (!any)
            return;
        // one more test that failed: after some hundreds the code is let go of, and made again of what has come since
        bind(out);
        if (opt.fail == 0) {
            const int fine = label();
            movi(RCX, static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(static_cast<Loop*>(u.loop))));
            rm(0, false, 0x83, 5, RCX, offsetof(Loop, fails));
            byte(1);
            jcc(NEq, 1, fine);
            store_i(0, RCX, offsetof(Loop, code));
            store_i(opt.after, RCX, offsetof(Loop, left));
            bind(fine);
        }
        restore();
        if (u.deepest != 0) {
            const int none = label();
            test(RDX, RDX);
            jcc(E, 1, none);
            byte(0x50);
            mov(RDI, RDX);
            byte(0xe8);
            fixes.push_back({b.size(), 2, static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(&make_frames)), 0});
            d32(0);
            byte(0x58);
            bind(none);
        }
        byte(0xc3);
    }
    std::vector<std::unique_ptr<std::vector<Inlined>>> made;
    // no room for the frames that an exit may have to make: the round is the baseline's, which says so where it is due
    void room_for_frames()
    {
        if (u.deepest == 0)
            return;
        const int no = label(), yes = label();
        rm(0, true, 0x8d, RAX, RSI, static_cast<std::int64_t>((u.deepest - 1) * sizeof(Frame)));
        rip(true, 0x3b, RAX, &frame_last, 0);
        jcc(AE, 1, no);
        rm(0, true, 0x8d, RAX, RDI, std::int64_t{u.top} * 8);
        rip(true, 0x8d, RCX, regs + SNAKEHEAD_VM_REGISTERS, 0);
        alu(CMP, RAX, RCX);
        jcc(BE, 1, yes);
        bind(no);
        movi(RAX, u.loop->pc);
        byte(0xc3);
        bind(yes);
    }

    bool run()
    {
        for (const Block& k : u.blocks)
            for (const int v : k.ins)
                allocates |= val(v).op == V::alloc || val(v).op == V::help;
        intervals();
        allocate();
        room_for_frames();
        for (const int r : saved) {
            if (r > 7)
                byte(0x41);
            byte(0x50 | (r & 7));
        }
        if (frame() != 0)
            alu_i(SUB, RSP, frame());
        block_at.assign(u.blocks.size(), 0);
        bool stores = false;
        for (std::size_t k = 0; k < u.blocks.size(); k++) {
            const bool head = u.blocks[k].loop >= 0 && u.loops[static_cast<std::size_t>(u.blocks[k].loop)].head == static_cast<int>(k);
            while (head && b.size() % 16 != 0)
                byte(0x90);
            block_at[k] = static_cast<std::int64_t>(b.size());
            for (const int v : u.blocks[k].ins) {
                value(v);
                stores |= ((val(v).op == V::ste || val(v).op == V::app) && val(v).sh == 0) || (val(v).op == V::stf && val(v).sh == 0);
            }
            end_of(static_cast<int>(k));
        }
        stubs();
        if (!why.empty())
            return false;
        const std::size_t start = room(b.size());
        if (start + b.size() > cache.size) {
            why = "no room";
            return false;
        }
        const std::int64_t home = static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(cache.base)) + static_cast<std::int64_t>(start);
        for (const Fix& f : fixes) {
            const std::int64_t target = f.kind == 2 ? f.to : home + (f.kind == 0 ? block_at : labels)[static_cast<std::size_t>(f.to)];
            const std::int64_t d = target - (home + static_cast<std::int64_t>(f.at) + 4 + f.tail);
            if (!fits(d)) {
                why = "out of reach";
                return false;
            }
            const auto d32_ = static_cast<std::int32_t>(d);
            std::memcpy(&b[f.at], &d32_, 4);
        }
        if (opt.dump) {
            std::string hex = "code:";
            for (const unsigned char c : b)
                hex += std::string(" ") + "0123456789abcdef"[c >> 4] + "0123456789abcdef"[c & 15];
            snakehead::write_line(snakehead::Stream::err, hex);
        }
        if (!put(start, b.data(), b.size())) {
            why = "no memory";
            return false;
        }
        taken(start, b.size());
        u.loop->frames = std::move(made);
        u.loop->exits = std::move(exits);
        u.loop->at = static_cast<std::uint32_t>(start);
        u.loop->size = static_cast<std::uint32_t>(b.size());
        u.loop->stores = stores ? 1 : 0;
        return true;
    }
};
