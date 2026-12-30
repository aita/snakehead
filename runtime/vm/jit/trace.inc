// SPDX-License-Identifier: MIT
// Part of opt.inc: units made of recorded ways instead of whole loops, an EXPERIMENT (docs/design/trace-jit.md).
// SNAKEHEAD_VM_OPT=1000,trace.
//
// The interpreter records one round of a hot loop: each instruction with what came to it, into every call. That way is
// translated as a line: the other side of a branch is an exit, a call goes into its function, whatever its size. An
// exit taken often is recorded from there on, and the loop is made again with both ways in it, so that values stay in
// registers where they part and meet at the head: a tree of ways, not one piece of code a way. A way out of the loop
// that comes round to it by way of loops around it closes these: the unit has a head for each then.
//
// An object made on a way is not made (V::obj): its fields are values. It is made where it goes anywhere (force), or by
// an exit that needs it. One that the next round reads is not made either: the first round is then a copy of its own
// before the loop (peeled), and the head has a parameter for each field.

const void* make_unit(Word* R, OptLoop* loop);
std::uint64_t leave_unit(ExitRec* x);
std::uint64_t h_tuple(std::uint32_t tref, std::uint32_t n) { return wp(new_tuple(n, tref)).u; }
bool not_compiled_yet = false;   // (the last unit that was refused calls a function that has no code yet)

// -- the translation ---------------------------------------------------------------------------------------

std::vector<int>& Unit::fields_now(int v)
{
    auto now_ = std::make_shared<Objects>(*env.objects);
    std::vector<int>& f = now_->at(v);
    env.objects = std::move(now_);
    return f;
}

int Unit::new_object_of(VClass* c, std::size_t n)
{
    vals.push_back({.op = V::obj, .ty = T::W, .imm = static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(c)), .block = cur});
    const int id = static_cast<int>(vals.size()) - 1;
    const std::vector<int> none(n, ki(0, T::W));
    auto now_ = env.objects ? std::make_shared<Objects>(*env.objects) : std::make_shared<Objects>();
    now_->emplace(id, none);
    env.objects = std::move(now_);
    return id;
}

// It goes somewhere: it is made after all, and is that everywhere from here on
int Unit::force(int v)
{
    for (const auto& [was, is] : env.forced)
        if (was == v)
            return is;
    auto* const c = reinterpret_cast<VClass*>(static_cast<std::uintptr_t>(val(v).imm));
    std::vector<int> fields = env.objects->at(v);
    const auto tuple = shape_of_tuple.find(v);
    const int made = tuple == shape_of_tuple.end() ? put({.op = V::alloc, .ty = T::W, .imm = val(v).imm})
                                                   : put({.op = V::alloc, .ty = T::W, .sh = 1, .imm = static_cast<std::int64_t>(fields.size() << 32 | tuple->second)});
    auto now_ = std::make_shared<Objects>(*env.objects);
    now_->erase(v);
    for (auto& [o, f] : *now_)
        std::replace(f.begin(), f.end(), v, made);
    env.objects = std::move(now_);
    std::replace(env.r.begin(), env.r.end(), v, made);
    env.forced.push_back({v, made});
    for (std::size_t i = 0; i < fields.size(); i++) {
        int f = fields[i];
        if (is_obj(f))
            f = force(f);
        if (constant(f) && val(f).imm == 0)   // (it is made of zeros)
            continue;
        put({.op = V::stf, .sh = 1, .a = made, .c = val(f).ty == T::F ? f : as(f, T::W), .imm = static_cast<std::int64_t>(c->field_offset + i * 8)});
    }
    return made;
}

std::uint8_t Unit::came_now(std::uint32_t n) const
{
    if (n < 2)
        return 0;
    const std::uint64_t x = now_step().seen[0], y = now_step().seen[1];
    if (x == 0 || x > 2 || y == 0 || y > 2)
        return 16;
    return x == 1 && y == 1 ? std::uint8_t{0} : static_cast<std::uint8_t>((x == 2 ? 1 : 2) | (y == 2 ? 4 : 8));
}
void Unit::learn(std::uint32_t r, std::uint64_t seen)
{
    const int v = reg(r);
    if (v == -2 || (seen != 1 && seen != 2) || (v >= 0 && (constant(v) || (val(v).ty != T::A && val(v).ty != T::W))))
        return;
    get(r, seen == 1 ? T::H : T::G);
}

// The other side of a branch: a way of its own where one is recorded, else an exit that counts
void Unit::trace_branch(std::int64_t yes, std::int64_t no)
{
    const std::int64_t went = step + 1 < way->steps.size() ? way->steps[step + 1].pc : way->pc;
    const int from = cur, slot = went == yes ? 0 : 1;
    const std::int64_t other = slot == 0 ? no : yes;
    int child = -1;
    for (std::size_t p = 0; p < loop->tree->paths.size() && !peeling; p++)
        if (loop->tree->paths[p].parent == way_id && loop->tree->paths[p].at == step)
            child = static_cast<int>(p);
    if (child >= 0) {
        items.push_back({child, 0, from, 1 - slot, fn, base, static_cast<std::uint32_t>(other), inside, outer, env});
    } else {
        const int s = state_on(static_cast<std::uint32_t>(other));
        states[static_cast<std::size_t>(s)].path = way_id;
        states[static_cast<std::size_t>(s)].step = step;
        blocks[static_cast<std::size_t>(from)].to[1 - slot] = ~s;
    }
    expected = static_cast<std::uint32_t>(slot == 0 ? yes : no);
    const int next = new_block(expected, -1);
    blocks[static_cast<std::size_t>(next)].idom = from;
    blocks[static_cast<std::size_t>(from)].to[slot] = next;
    cur = next;
    here = -1;
}

// Before an object's class is tested: where one of another class has come too, that one's way parts here, and does the
// instruction again
void Unit::class_fork(int v, const void* cls)
{
    int child = -1;
    for (std::size_t p = 0; p < loop->tree->paths.size() && !peeling; p++)
        if (const Path& x = loop->tree->paths[p]; x.parent == way_id && x.at == step && !x.steps.empty() && x.steps[0].pc == at && x.steps[0].fn == fn)
            child = static_cast<int>(p);
    if (child < 0)
        return;
    const int is = put({.op = V::iscls, .ty = T::B, .a = v, .imm = static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(cls))});
    Env other = env;
    std::copy(before.begin(), before.end(), other.r.begin());
    other.objects = objects_before;
    const int from = cur;
    now().kind = 2;
    now().test = V::notzero;
    now().ta = is;
    items.push_back({child, 0, from, 1, fn, base, at, inside, outer, std::move(other)});
    const int next = new_block(at, -1);
    blocks[static_cast<std::size_t>(next)].idom = from;
    blocks[static_cast<std::size_t>(from)].to[0] = next;
    cur = next;
}

bool Unit::trace_call(const Func* f, std::uint32_t at_, std::uint32_t ret, std::uint32_t next, ResumeMode mode)
{
    if (!opt.inlines || f == nullptr || inside.size() >= 30 || step + 1 >= way->steps.size())
        return false;
    if (f->jit == nullptr) {
        not_yet = true;
        return false;
    }
    const Step& in = way->steps[step + 1];
    if (in.fn != f || in.pc != 0 || in.depth != inside.size() + 1 || !know(f)->plain || base + at_ + f->nregs > width() || (mode != M_NEXT && boxes_of(f) == box_asked))
        return false;
    assumes.push_back(f);
    inside.push_back({f, base + at_, static_cast<std::uint16_t>(ret), mode, next});
    outer.push_back(info);
    fn = f, im = f->image, code = f->jit, info = know(f), nregs = f->nregs, base += at_;
    top = std::max(top, base + nregs);
    deepest = std::max(deepest, static_cast<std::uint32_t>(inside.size()));
    const int zero = ki(0, T::W);
    for (std::uint32_t k = f->nparams; k < nregs; k++)
        set(k, zero);
    expected = 0;
    return true;
}
void Unit::trace_return(int v)
{
    const Inlined i = inside.back();
    info = const_cast<Info*>(outer.back());
    inside.pop_back();
    outer.pop_back();
    fn = inside.empty() ? loop->fn : inside.back().fn;
    base = inside.empty() ? 0 : inside.back().base;
    im = fn->image, code = fn->jit, nregs = fn->nregs;
    std::fill(env.r.begin() + i.base, env.r.end(), -2);
    set(i.ret, v);
    expected = i.resume;
    here = -1;
}

// Where the fields of the object in r begin: of its static type, or else of the class that came
std::uint32_t Unit::field_place(std::uint32_t r)
{
    if (is_obj(reg(r)))
        return 1;
    if (const std::uint32_t at_ = fields_at(fn, r); at_ != 0)
        return at_;
    const std::uint64_t seen = now_step().seen[0];
    if (seen <= 7)
        return 0;
    set(r, of_class(get(r, T::W), reinterpret_cast<const void*>(static_cast<std::uintptr_t>(seen))));
    return reinterpret_cast<const VClass*>(static_cast<std::uintptr_t>(seen) - offsetof(VClass, gctype))->field_offset;
}

// What a store left in a field is what a load finds there, until another store
void Unit::stored(int o, int v, std::int64_t ofs)
{
    if (!tracing)
        return;
    if (is_obj(v))   // (the store made it)
        v = force(v);
    const T ty = val(v).ty == T::F || val(v).ty == T::A || val(v).ty == T::W ? val(v).ty : T::none;
    if (ty == T::none)
        return;
    for (const T t : {ty, ty == T::W ? T::A : ty == T::A ? T::W : ty}) {
        const std::array<std::int64_t, 7> key = {static_cast<std::int64_t>(V::ldf) << 16 | static_cast<std::int64_t>(t) << 8, o, -1, -1, ofs, env.mem[static_cast<std::size_t>(m_field + ofs / 8)], 0};
        if (std::vector<int>& k = known[key]; k.empty() || k.back() != v)
            k.push_back(v);
    }
}

// The natives that a unit may call: they call nothing of the program's. 1: any; 2: a dict's, by the dict's type
int native_kind(Image::Native f)
{
    static std::map<Image::Native, int> kinds;
    if (kinds.empty())
        for (const auto& e : native_table) {
            const std::string_view n = e.name;
            const int how = n == "dict.get" || n == "dict.next_pos" || n == "dict.item_at" ? 2
                            : n.starts_with("math.") || n.starts_with("str.") || n.starts_with("int.") || n == "random.random" || n == "random.word" ? 1 : 0;
            if (e.fn != nullptr)
                kinds[e.fn] = how;
        }
    const auto it = kinds.find(f);
    return it != kinds.end() ? it->second : 0;
}
void Unit::writes_vm(std::uint32_t r)
{
    if (written_too[r] == 0) {
        written_too[r] = 1;
        redo = true;   // (the exits before took it to be as it was at the entry)
    }
}
// an operand where the VM's function finds it
void Unit::to_vm(std::uint32_t r)
{
    int v = reg(r);
    if (v < 0) {   // (it is there)
        if (v == -2)
            refuse("a register read that holds nothing");
        return;
    }
    if (is_obj(v))
        v = force(v);
    if (val(v).ty == T::H || val(v).ty == T::G)
        v = as(v, T::A);
    writes_vm(base + r);
    put({.op = V::stvm, .c = v, .imm = base + r});
}
int Unit::helped(std::uint32_t pc, Helper f, int result, std::uint32_t next)
{
    const auto cell = code->cell_at.find(pc);
    helps.push_back({f, base, pc, fn, cell != code->cell_at.end() ? cell->second : nullptr});
    const int s = state_of(at, before);
    states[static_cast<std::size_t>(s)].raises = true;
    put({.op = V::help, .imm = static_cast<std::int64_t>(helps.size()) - 1, .state = s});
    here = -1;
    if (result < 0)
        return -1;
    const auto r = static_cast<std::uint32_t>(result);
    writes_vm(base + r);
    loaded(r, put({.op = V::ldvm, .ty = next_type(next, r), .imm = base + r}), next);
    return reg(r);
}

// An instruction that only a recorded way has, or that it knows more of; `lost`: the way ends at it
bool Unit::trace_only(std::uint32_t pc, Op op, std::uint32_t next, std::uint32_t w)
{
    const std::uint32_t ins = fn->code[pc], a = opA(ins), b = opB(ins), c = opC(ins);
    const std::uint64_t seen = now_step().seen[0];
    const auto a_class = [&] { return seen > 7; };
    lost = false;
    switch (op) {
    case NEW: {
        VClass* const k = im->classrefs[opBx(ins)].vc;
        if (k == nullptr) {
            lost = true;
            return true;
        }
        if (!opt.objects || k->exception || k->set_slot >= 0 || k->fields.size() > 24 || k->gctype.finalize != nullptr || k->gctype.rescan)
            set(a, put({.op = V::alloc, .ty = T::W, .imm = static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(k))}));
        else
            set(a, new_object_of(k, k->fields.size()));
        return true;
    }
    case NEWTUP: {
        init_tuple_class();
        const std::uint32_t tref = tref_of(im, w);
        std::vector<int> fields;
        for (std::uint32_t k = 0; k < c; k++) {
            const int v = reg(b + k);
            const FieldKind how = tref < tuple_shapes.size() && k < tuple_shapes[tref].size() ? tuple_shapes[tref][k] : tref == TREF_ANY ? FK_ANY : FK_RAW;
            fields.push_back(v >= 0 ? v : get(b + k, how == FK_ANY ? T::A : T::W));
        }
        if (!opt.objects || c > 24) {
            lost = true;
            return true;
        }
        const int o = new_object_of(&tuple_class, c);
        shape_of_tuple[o] = tref;
        fields_now(o) = fields;
        set(a, o);
        return true;
    }
    case TGET: {
        const int o = un(V::nn, T::W, get(b, T::W));
        if (is_obj(o))
            loaded(a, fields_now(o)[c], next);
        else
            loaded(a, put({.op = V::ldf, .ty = next_type(next, a), .a = o, .imm = static_cast<std::int64_t>(tuple_class.field_offset + c * 8)}), next);
        return true;
    }
    case CALLN:
        if (is_sqrt(im, w) || native_kind(im->natives[w]) == 0)
            return false;
        if (native_kind(im->natives[w]) == 2) {   // (a dict's, of strs or ints)
            if (!a_class()) {
                lost = true;
                return true;
            }
            of_class(get(a, T::W), reinterpret_cast<const void*>(static_cast<std::uintptr_t>(seen)));
        }
        for (std::uint32_t k = 0; k < b; k++)
            to_vm(a + k);
        helped(pc, &h_calln, static_cast<int>(a), next);
        return true;
    case DGET: case DIN: case DSET: {
        const std::uint32_t d = op == DGET ? b : op == DIN ? c : a;
        if (!a_class()) {
            lost = true;
            return true;
        }
        of_class(get(d, T::W), reinterpret_cast<const void*>(static_cast<std::uintptr_t>(seen)));
        if (op == DSET)
            to_vm(a);
        to_vm(b);
        to_vm(c);
        helped(pc, op == DGET ? &h_dget : op == DIN ? &h_din : &h_dset, op == DSET ? -1 : static_cast<int>(a), next);
        return true;
    }
    case EQS: case NES: case SGET: case CONCAT: case POWF: case LTS: case LES: case GTS: case GES: case STRMUL: case SIN: case FDIVF: case MODF: case POWI:
        to_vm(b);
        to_vm(c);
        helped(pc, op == EQS ? &h_eqs : op == NES ? &h_nes : op == SGET ? &h_sget : op == CONCAT ? &h_concat : op == POWF ? &h_powf : &h_more, static_cast<int>(a), next);
        return true;
    case STRLEN: case PARSEI: case PARSEF: case FIXED: case DLEN:
        to_vm(b);
        helped(pc, op == STRLEN ? &h_strlen : &h_more, static_cast<int>(a), next);
        return true;
    case NEWLIST:
        for (std::uint32_t k = 0; k < c; k++)
            to_vm(b + k);
        helped(pc, &h_more, static_cast<int>(a), next);
        return true;
    case TOSTR: case REPR:
        if (const TypeTag t = im->types[w].tag; t != T_INT && t != T_FLOAT && t != T_BOOL && t != T_STR)
            return false;
        to_vm(b);
        helped(pc, &h_more, static_cast<int>(a), next);
        return true;
    case TRUTH: {
        const TypeTag t = im->types[w].tag;
        if (t != T_INT && t != T_BOOL)
            return false;
        set(a, compare(NE, get(b, T::I), ki(0, T::I)));
        return true;
    }
    case CALLV: {
        if (!a_class()) {
            lost = true;
            return true;
        }
        const auto* const k = reinterpret_cast<const VClass*>(static_cast<std::uintptr_t>(seen) - offsetof(VClass, gctype));
        const int o = of_class(get(a, T::W), reinterpret_cast<const void*>(static_cast<std::uintptr_t>(seen)));
        if (o < 0 || w >= k->vtable.size()) {
            lost = true;
            return true;
        }
        set(a, o);
        lost = !trace_call(k->vtable[w], a, a, next, M_NEXT);
        return true;
    }
    case IS: {
        const int x = reg(b), y = reg(c);
        if (!is_obj(x) && !is_obj(y)) {
            if (const int k = y >= 0 ? y : x; constant(k) && val(k).imm == 0)
                return false;
            to_vm(b);
            to_vm(c);
            helped(pc, &h_is, static_cast<int>(a), next);
            return true;
        }
        set(a, ki(x == y ? 2 : 0, T::B));
        return true;
    }
    case ISINST: case ANYIS: {
        if (op == ANYIS && (c & 1) == 0) {
            const TypeTag tag = im->types[w].tag;
            learn(b, seen);
            if (tag == T_NONE)
                set(a, compare(EQ, get(b, T::A), ki(0, T::W)));
            else if ((tag == T_INT || tag == T_FLOAT) && seen <= 2 && seen != 0 && reg(b) >= 0 && (val(reg(b)).ty == T::H || val(reg(b)).ty == T::G))
                set(a, ki((val(reg(b)).ty == T::H) == (tag == T_INT) ? 2 : 0, T::B));
            else if (tag == T_ANY || sure_list(w, false) || code->cell_at.find(pc) == code->cell_at.end())
                return false;
            else {
                to_vm(b);
                helped(pc, &h_anyis, static_cast<int>(a), next);
            }
            return true;
        }
        if (!a_class()) {
            lost = true;
            return true;
        }
        const auto* const type = reinterpret_cast<const snakehead::gc::Type*>(static_cast<std::uintptr_t>(seen));
        const int o = of_class(get(b, op == ISINST ? T::W : T::A), type);
        if (o < 0) {
            lost = true;
            return true;
        }
        set(a, ki(snakehead::is_subtype(static_cast<const Descriptor*>(type->extension), im->classrefs[w].desc) ? 2 : 0, T::B));
        return true;
    }
    case UNBOX: {   // (the cell holds the type of an object that is itself what it is unboxed to)
        const auto it = code->cell_at.find(pc);
        if ((c & 1) == 0 || !a_class() || it == code->cell_at.end() || place_of(it->second) == 0)
            return false;
        const int o = of_class(get(b, T::A), reinterpret_cast<const void*>(static_cast<std::uintptr_t>(seen)));
        lost = o < 0;
        if (!lost)
            set(a, o);
        return true;
    }
    default: return false;
    }
}

// One way from a step on, to its end
void Unit::walk(Item it)
{
    way_id = it.path;
    way = &loop->tree->paths[static_cast<std::size_t>(it.path)];
    fn = it.fn, im = fn->image, code = fn->jit, nregs = fn->nregs, base = it.base;
    inside = std::move(it.inside);
    outer = std::move(it.outer);
    info = inside.empty() ? infos.at(nullptr).get() : know(fn);
    env = std::move(it.env);
    if (it.block >= 0) {
        cur = new_block(it.pc, -1);
        now().idom = it.block;
        blocks[static_cast<std::size_t>(it.block)].to[it.slot] = cur;
    }
    expected = it.pc;
    const auto out = [&] {   // (no more is known: on from here as it is)
        const int s = state_on(expected);
        states[static_cast<std::size_t>(s)].quiet = true;
        now().kind = 1;
        now().to[0] = ~s;
    };
    for (step = it.from; why.empty() && !again; step++) {
        if (vals.size() > 60000) {
            refuse("a long way");
            return;
        }
        if (step >= way->steps.size()) {
            if (!way->closes || !inside.empty() || expected != loop->pc)
                out();
            else if (!peeling)
                close(level[static_cast<std::size_t>(way_id)]);
            return;
        }
        const Step& s = way->steps[step];
        if (s.fn != fn || s.pc != expected || s.depth != inside.size()) {
            out();
            return;
        }
        at = s.pc;
        before.assign(env.r.begin(), env.r.begin() + base + nregs);
        objects_before = env.objects;
        here = -1;
        expected = at + 1 + words_after(static_cast<Op>(fn->code[at] & 0xff));
        if (!instruction(at)) {
            std::copy(before.begin(), before.end(), env.r.begin());
            env.objects = objects_before;
            here = -1;
            leaves();
            states[static_cast<std::size_t>(now().left)].quiet = true;
            return;
        }
    }
}

// what the ways write that are in a loop, of the function's registers: for a head's parameters
void Unit::add_writes(int p, std::uint32_t upto, std::vector<std::uint8_t>& written) const
{
    const Path& x = loop->tree->paths[static_cast<std::size_t>(p)];
    const Info& own = *infos.at(nullptr);
    for (std::uint32_t k = 0; k < upto && k < x.steps.size(); k++)
        if (x.steps[k].depth == 0)
            if (const Effect& e = own.effects[x.steps[k].pc]; e.def >= 0)
                written[static_cast<std::size_t>(e.def)] = 1;
    if (x.parent >= 0)
        add_writes(x.parent, x.at + 1, written);
}

// which loop each way closes: 0 the head's own, more by way of the head of one around it
void Unit::levels()
{
    const std::vector<Path>& paths = loop->tree->paths;
    std::map<std::uint32_t, std::size_t> around;   // the heads of the loops around, and their sizes
    for (const auto& l : loop->fn->jit->loops)
        if (l->pc != loop->pc)
            if (const std::vector<std::uint8_t> in = loop_of(l->pc); in[loop->pc] != 0)
                around[l->pc] = static_cast<std::size_t>(std::count(in.begin(), in.end(), 1));
    std::vector<std::size_t> size(paths.size(), 0);
    std::vector<std::size_t> sizes;
    for (std::size_t p = 0; p < paths.size(); p++) {
        std::uint32_t upto = ~0u;
        for (int q = static_cast<int>(p); q >= 0; upto = paths[static_cast<std::size_t>(q)].at + 1, q = paths[static_cast<std::size_t>(q)].parent)
            for (std::uint32_t k = 0; k < upto && k < paths[static_cast<std::size_t>(q)].steps.size(); k++)
                if (const Step& s = paths[static_cast<std::size_t>(q)].steps[k]; s.depth == 0)
                    if (const auto h = around.find(s.pc); h != around.end())
                        size[p] = std::max(size[p], h->second);
        if (paths[p].closes)
            sizes.push_back(size[p]);
    }
    std::sort(sizes.begin(), sizes.end());
    sizes.erase(std::unique(sizes.begin(), sizes.end()), sizes.end());
    level.assign(paths.size(), -1);
    lowest.assign(paths.size(), 1 << 20);
    for (std::size_t p = paths.size(); p-- != 0;) {
        if (paths[p].closes)
            level[p] = static_cast<int>(std::find(sizes.begin(), sizes.end(), size[p]) - sizes.begin());
        if (level[p] >= 0)
            lowest[p] = std::min(lowest[p], level[p]);
        if (paths[p].parent >= 0)
            lowest[static_cast<std::size_t>(paths[p].parent)] = std::min(lowest[static_cast<std::size_t>(paths[p].parent)], lowest[p]);
    }
    loop_id.assign(sizes.size(), -1);
}

// a head's parameter for a value, or one for each field of an object not made. `cur` is the block before
Unit::Shape Unit::shape_of(std::uint64_t key, int v, std::uint8_t how, int kind)
{
    const std::uint32_t pc = loop->pc;
    const int head = loops.back().head;
    Shape s{key};
    if (is_obj(v) && real.contains(key))
        v = force(v);
    if (is_obj(v)) {
        const std::vector<int> fields = env.objects->at(v);
        vals.push_back({.op = V::obj, .ty = T::W, .imm = val(v).imm, .block = head});
        s.obj = static_cast<int>(vals.size()) - 1;
        if (const auto t = shape_of_tuple.find(v); t != shape_of_tuple.end())
            shape_of_tuple[s.obj] = std::uint32_t{t->second};
        auto now_ = std::make_shared<Objects>(*env.objects);
        now_->emplace(s.obj, fields);
        for (auto& [o, f] : *now_)   // (it is this one from here on)
            std::replace(f.begin(), f.end(), v, s.obj);
        env.objects = std::move(now_);
        std::replace(env.r.begin(), env.r.end(), v, s.obj);
        loops.back().objects.push_back(s.obj);
        for (std::size_t i = 0; i < fields.size(); i++) {
            const int f = env.objects->at(s.obj)[i];
            if (is_obj(f) && std::any_of(loops.back().objects.begin(), loops.back().objects.end(), [&](int o) { return o == f; })) {
                Shape same{key * 32 + i + 1};
                same.obj = f;
                s.fields.push_back(same);
                continue;
            }
            s.fields.push_back(shape_of(key * 32 + i + 1, f, 0xff, 0));
            if (s.fields.back().phi >= 0)
                fields_now(s.obj)[i] = s.fields.back().phi;
        }
        return s;
    }
    T ty = how == 0xff ? (val(v).ty == T::B ? T::I : val(v).ty) : type_of(how);
    if (general.contains({pc, key}))
        ty = T::A;
    else if (ty == T::A && how != 0xff) {
        if (v >= 0 && (val(v).ty == T::H || val(v).ty == T::G))
            ty = val(v).ty;
        else if (v == -1)
            ty = (kind & 3) == 1 ? T::H : (kind & 3) == 2 ? T::G : T::A;
    }
    if (v == -1)
        v = entry(static_cast<std::uint32_t>(key - 1), ty == T::F ? T::F : ty == T::A || ty == T::H || ty == T::G ? T::A : T::W);
    int x = as(v, ty);
    if (x < 0) {
        refuse("a register read as another type at the head");
        x = v;
    }
    blocks[static_cast<std::size_t>(cur)].args[0].push_back(x);
    vals.push_back({.op = V::phi, .ty = ty, .imm = static_cast<std::int64_t>(key) - 1, .block = head});
    s.phi = static_cast<int>(vals.size()) - 1;
    blocks[static_cast<std::size_t>(head)].phis.push_back(s.phi);
    return s;
}

void Unit::enter_level(int l)
{
    const std::uint32_t pc = loop->pc;
    std::vector<std::uint8_t> written(nregs, 0);
    for (std::size_t p = 0; p < loop->tree->paths.size(); p++)
        if (level[p] >= 0 && level[p] <= l)
            add_writes(static_cast<int>(p), ~0u, written);
    LoopInfo li;
    li.parent = static_cast<int>(loops.size()) - 1;
    li.pre = cur;
    li.depth = static_cast<int>(loops.size()) + 1;
    li.writes.assign(m_classes, 0);
    loops.push_back(li);
    loop_id[static_cast<std::size_t>(l)] = static_cast<int>(loops.size()) - 1;
    const int pre = cur, head = new_block(pc, loop_id[static_cast<std::size_t>(l)]);
    loops.back().head = head;
    blocks[static_cast<std::size_t>(head)].idom = pre;
    blocks[static_cast<std::size_t>(pre)].kind = 1;
    blocks[static_cast<std::size_t>(pre)].to[0] = head;
    // (objects that must be made here first: the state before the loop has them)
    for (std::uint32_t r = 0; r < nregs; r++)
        if (is_obj(env.r[r]) && need(pc, r) != dead && real.contains(r + 1))
            force(env.r[r]);
    at = pc;
    before = env.r;
    objects_before = env.objects;
    here = loops.back().state = state_of(pc, before);
    shapes.emplace_back();
    for (std::uint32_t r = 0; r < nregs; r++) {
        if (need(pc, r) == dead || env.r[r] == -2) {
            env.r[r] = -2;
            continue;
        }
        const bool object = is_obj(env.r[r]);
        if (written[r] == 0 && !object)
            continue;
        if (object && std::any_of(loops.back().objects.begin(), loops.back().objects.end(), [&](int o) { return o == env.r[r]; })) {
            Shape same{r + 1};
            same.obj = env.r[r];
            shapes.back().push_back(same);
            continue;
        }
        const Shape s = shape_of(r + 1, env.r[r], need(pc, r), loop->tree->kinds[r]);
        if (s.phi >= 0)
            env.r[r] = s.phi;
        shapes.back().push_back(s);
    }
    std::fill(env.r.begin() + nregs, env.r.end(), -2);
    for (int& m : env.mem)
        m = ++version;
    cur = head;
    here = -1;
}

// what a head's parameters take from a way that comes back
void Unit::match(const Shape& s, int v, std::map<int, int>& met, std::vector<int>& args)
{
    if (again || !why.empty())
        return;
    const auto nothing = [&](const Shape& x, const auto& self) -> void {
        if (x.phi >= 0)
            args.push_back(in_xmm(val(x.phi).ty) ? kf(0, val(x.phi).ty) : ki(0, val(x.phi).ty));
        for (const Shape& f : x.fields)
            self(f, self);
    };
    if (v == -2) {
        nothing(s, nothing);
        return;
    }
    if (s.obj >= 0) {
        const auto it = met.find(s.obj);
        const bool taken_ = std::any_of(met.begin(), met.end(), [&](const auto& m) { return m.second == v && m.first != s.obj; });
        if (!is_obj(v) || val(v).imm != val(s.obj).imm || shape_of_tuple.contains(v) != shape_of_tuple.contains(s.obj) || (shape_of_tuple.contains(v) && shape_of_tuple.at(v) != shape_of_tuple.at(s.obj)) || taken_ || (it != met.end() ? it->second != v : s.fields.size() != env.objects->at(v).size())) {
            real[s.key] = true;
            again = true;
            return;
        }
        if (it != met.end())
            return;
        met[s.obj] = v;
        for (std::size_t i = 0; i < s.fields.size(); i++)
            match(s.fields[i], again ? -2 : env.objects->at(v)[i], met, args);
        return;
    }
    const T ty = val(s.phi).ty;
    if (is_obj(v)) {
        if (!peeled && opt.peels && s.key <= nregs) {
            peeled = again = true;
            return;
        }
        if (const auto it = std::find_if(met.begin(), met.end(), [&](const auto& m) { return m.second == v; }); it != met.end()) {
            real_object(it->first);
            return;
        }
        v = force(v);
    }
    const T has = val(v).ty;
    const bool other = (ty == T::H && has == T::G) || (ty == T::G && has == T::H);
    const int x = other ? -1 : as(v, ty);
    if (x < 0) {
        if (ty == T::H || ty == T::G) {
            general[{loop->pc, s.key}] = true;
            again = true;
        } else {
            refuse("a loop's value of two types");
        }
    }
    args.push_back(x < 0 ? s.phi : x);
}
// (the head's object o is met as a made one as well: it is made there too)
void Unit::real_object(int o)
{
    const auto find = [&](const std::vector<Shape>& in, const auto& self) -> void {
        for (const Shape& s : in) {
            if (s.obj == o)
                real[s.key] = again = true;
            self(s.fields, self);
        }
    };
    for (const std::vector<Shape>& s : shapes)
        find(s, find);
}

void Unit::close(int l)
{
    at = loop->pc;
    before = env.r;
    objects_before = env.objects;
    here = -1;
    LoopInfo& info_ = loops[static_cast<std::size_t>(loop_id[static_cast<std::size_t>(l)])];
    std::map<int, int> met;
    std::vector<int> args;
    for (const Shape& s : shapes[static_cast<std::size_t>(loop_id[static_cast<std::size_t>(l)])]) {
        const int v = env.r[s.key - 1];
        if (v == -1) {
            refuse("a loop's register lost");
            return;
        }
        match(s, v, met, args);
        if (again || !why.empty())
            return;
    }
    now().kind = 1;
    now().to[0] = info_.head;
    now().args[0] = std::move(args);
    info_.latches.push_back(cur);
}

// Which loop each block is in, now that all ways are there: the innermost that it still can go round
void Unit::place_blocks()
{
    for (std::size_t k = blocks.size(); k-- != 0;) {
        Block& b = blocks[k];
        if (b.loop >= 0)   // (a head)
            continue;
        for (int s = 0; s < b.kind && b.kind != 3; s++) {
            if (b.to[s] < 0)
                continue;
            const Block& t = blocks[static_cast<std::size_t>(b.to[s])];
            if (b.to[s] > static_cast<int>(k) && t.loop >= 0 && loops[static_cast<std::size_t>(t.loop)].head == b.to[s])
                continue;   // (into a loop, from before it)
            b.loop = std::max(b.loop, t.loop);
        }
    }
    through.assign(blocks.size(), 0);
    for (std::size_t k = 0; k < blocks.size(); k++) {
        if (blocks[k].idom >= 0)
            through[k] = through[static_cast<std::size_t>(blocks[k].idom)];
        for (int l = blocks[k].loop; l >= 0; l = loops[static_cast<std::size_t>(l)].parent)
            through[k] |= std::uint64_t{1} << l;
        for (const int id : blocks[k].ins) {
            const Val& v = val(id);
            const int m = v.op == V::ste ? m_word + v.sh : v.op == V::stf && v.sh == 0 ? m_field + static_cast<int>(v.imm / 8) : v.op == V::stg ? int{m_global} : v.op == V::app ? m_word + v.sh : -1;
            for (int l = blocks[k].loop; l >= 0 && m >= 0; l = loops[static_cast<std::size_t>(l)].parent) {
                loops[static_cast<std::size_t>(l)].writes[static_cast<std::size_t>(m)] = 1;
                if (v.op == V::app)
                    loops[static_cast<std::size_t>(l)].writes[m_head] = 1;
            }
        }
    }
}

// A head's parameter that every way back leaves as it is, is no parameter
void Unit::one_value()
{
    std::vector<int> is(vals.size(), -1);
    const auto find = [&](int v) {
        while (v >= 0 && is[static_cast<std::size_t>(v)] >= 0)
            v = is[static_cast<std::size_t>(v)];
        return v;
    };
    bool any = false;
    for (bool changed = true; changed;) {
        changed = false;
        for (const LoopInfo& l : loops) {
            std::vector<int>& phis = blocks[static_cast<std::size_t>(l.head)].phis;
            for (std::size_t k = 0; k < phis.size();) {
                const int first_ = find(blocks[static_cast<std::size_t>(l.pre)].args[0][k]);
                bool same = first_ != phis[k];
                for (const int b : l.latches) {
                    const int x = find(blocks[static_cast<std::size_t>(b)].args[0][k]);
                    same &= x == first_ || x == phis[k];
                }
                if (!same) {
                    k++;
                    continue;
                }
                is[static_cast<std::size_t>(phis[k])] = first_;
                phis.erase(phis.begin() + static_cast<std::ptrdiff_t>(k));
                std::vector<int>& from = blocks[static_cast<std::size_t>(l.pre)].args[0];
                from.erase(from.begin() + static_cast<std::ptrdiff_t>(k));
                for (const int b : l.latches) {
                    std::vector<int>& x = blocks[static_cast<std::size_t>(b)].args[0];
                    x.erase(x.begin() + static_cast<std::ptrdiff_t>(k));
                }
                changed = any = true;
            }
        }
    }
    if (!any)
        return;
    for (Val& v : vals)
        for (int* x : {&v.a, &v.b, &v.c})
            *x = find(*x);
    for (State& s : states) {
        for (auto& [r, v] : s.regs)
            v = find(v);
        for (Kept& o : s.objects)
            for (int& v : o.fields)
                v = find(v);
    }
    for (Block& b : blocks) {
        b.ta = find(b.ta);
        b.tb = find(b.tb);
        for (std::vector<int>& as_ : b.args)
            for (int& x : as_)
                x = find(x);
    }
}

bool Unit::translate_ways()
{
    fn = loop->fn, im = fn->image, code = fn->jit, nregs = fn->nregs, base = 0, info = infos.at(nullptr).get();
    inside.clear();
    outer.clear();
    vals.clear();
    blocks.clear();
    states.clear();
    loops.clear();
    entries.clear();
    known.clear();
    shapes.clear();
    items.clear();
    assumes.clear();
    helps.clear();
    shape_of_tuple.clear();
    again = redo = false;
    written_too.resize(width(), 0);
    top = loop->fn->nregs;
    deepest = 0;
    env = Env{};
    env.r.assign(width(), -1);
    env.mem.assign(m_classes, 0);
    env.objects = std::make_shared<Objects>();
    levels();
    const std::uint32_t head = loop->pc;
    const auto whole = [&](Env e) { return Item{0, 0, -1, 0, loop->fn, 0, head, {}, {}, std::move(e)}; };
    cur = new_block(head, -1);
    for (std::uint32_t r = 0; r < nregs; r++)
        if (written_too[r] != 0 && need(head, r) != dead)
            env.r[r] = entry(r, need(head, r) == as_float ? T::F : need(head, r) == as_any ? T::A : T::W);
    if (peeled) {
        const int own = new_block(head, -1);
        blocks[0].kind = 1;
        blocks[0].to[0] = own;
        now().idom = -1;
        blocks[static_cast<std::size_t>(own)].idom = 0;
        cur = own;
        peeling = true;
        walk(whole(std::move(env)));
        peeling = false;
        if (again || !why.empty())
            return why.empty();
        if (now().kind != 0)
            return refuse("no way round: " + std::string(op_name(static_cast<Op>(fn->code[at] & 0xff))) + " in " + std::string(fn->name));
        std::fill(env.r.begin() + nregs, env.r.end(), -2);
    }
    if (loop_id.empty())
        return refuse("no way round");
    for (int l = static_cast<int>(loop_id.size()); l-- != 0 && why.empty();)
        enter_level(l);
    items.push_back(whole(std::move(env)));
    while (!items.empty() && why.empty() && !again) {
        std::size_t next = items.size() - 1;
        for (std::size_t k = items.size(); k-- != 0;)
            if (lowest[static_cast<std::size_t>(items[k].path)] < lowest[static_cast<std::size_t>(items[next].path)])
                next = k;
        Item it = std::move(items[next]);
        items.erase(items.begin() + static_cast<std::ptrdiff_t>(next));
        const bool own = it.path == 0;
        walk(std::move(it));
        if (own && why.empty() && !again && now().kind == 3) {
            never = !not_yet;
            return refuse("no way round: " + std::string(op_name(static_cast<Op>(fn->code[at] & 0xff))) + " at " + std::to_string(at) + " of " + std::string(fn->name));
        }
    }
    if (again || !why.empty())
        return why.empty();
    if (redo) {
        again = true;
        return true;
    }
    for (const LoopInfo& l : loops)
        if (l.latches.empty())
            return refuse("a way that does not come back");
    fn = loop->fn, im = fn->image, code = fn->jit, nregs = fn->nregs, base = 0, info = infos.at(nullptr).get();
    place_blocks();
    one_value();
    opt.ways += loop->tree->paths.size();
    return true;
}

// -- the record ----------------------------------------------------------------------------------------------

// What a loop's head runs instead of optimised code to begin a record: it leaves for the interpreter, at the head
const void* leave_code = nullptr;
const void* leave_for_record()
{
    if (leave_code != nullptr)
        return leave_code;
    const std::lock_guard<std::mutex> held(cache_lock);
    unsigned char b[] = {0x48, 0xb8, 0, 0, 0, 0, 0, 0, 0, 0, 0x48, 0x8b, 0x00, 0xc3};   // mov rax, &recorder.pc; mov rax, [rax]; ret
    const std::uint64_t* const at = &recorder.pc;
    std::memcpy(b + 2, &at, 8);
    const std::size_t start = room(sizeof b);
    if (start + sizeof b > cache.size || !put(start, b, sizeof b))
        return nullptr;
    taken(start, sizeof b);
    return leave_code = cache.base + start;
}

const void* record_from(Word* R, OptLoop* loop)
{
    const void* const leave = leave_for_record();
    if (leave == nullptr || recorder.on) {
        loop->left = std::int64_t{opt.after} * 16;
        return nullptr;
    }
    loop->asked++;
    loop->tree = std::make_unique<Tree>();
    recorder = Recorder{};
    recorder.kinds.resize(loop->fn->nregs);
    for (std::size_t r = 0; r < recorder.kinds.size(); r++)
        recorder.kinds[r] = static_cast<std::uint8_t>((anyw::is_int48(R[r]) ? 1 : anyw::is_float(R[r]) ? 2 : 0) | ((R[r].i & 1) != 0 ? 4 : 0));
    loop->tree->kinds = recorder.kinds;
    recorder.loop = loop;
    recorder.depth = nframes;
    recorder.pc = loop->pc;
    recorder.on = true;
    return leave;
}

constexpr int ways_most = 24;
constexpr std::size_t steps_most = 1500;

// The record is at its end: the loop's unit is made (again). `upto`: so many steps count
void recorded(Word* R, bool closes, std::uint32_t pc, std::uint32_t depth, std::size_t upto)
{
    recorder.on = false;
    if (opt.stats) {
        struct timespec now_;
        clock_gettime(CLOCK_MONOTONIC, &now_);
        opt.record_ns += static_cast<std::uint64_t>((now_.tv_sec - recorder.began.tv_sec) * 1000000000ll + (now_.tv_nsec - recorder.began.tv_nsec));
        opt.steps += recorder.steps.size();
    }
    OptLoop* const loop = recorder.loop;
    Tree& t = *loop->tree;
    Path p;
    p.parent = recorder.parent;
    p.at = recorder.at;
    p.closes = closes;
    p.pc = pc;
    p.depth = depth;
    recorder.steps.resize(upto);
    p.steps = std::move(recorder.steps);
    const bool side = p.parent >= 0;
    const auto from = std::pair(p.parent, p.at);
    if (!closes && (!side || p.steps.empty())) {
        opt.given_up++;
        if (side)
            t.tried[from] = 100;
        else
            loop->left = std::int64_t{opt.after} * 16;
        if (opt.dump)
            snakehead::write_line(snakehead::Stream::err, "given up: the way of the loop at " + std::to_string(loop->pc) + " of " + std::string(loop->fn->name) + ", at " + std::to_string(pc));
        return;
    }
    opt.recorded++;
    const std::uint32_t top = t.top;
    t.top = std::max(t.top, recorder.top);
    t.paths.push_back(std::move(p));
    if (!side) {
        make_unit(R, loop);
        return;
    }
    // Not made at once: the exits that are nearly taken as often are recorded too, the next time that each is taken, and the
    // unit is made with all of them when this one has been taken a few times more
    static_cast<void>(top);
    for (const auto& x : loop->exits)
        if (x->path == from.first && x->step == from.second)
            x->left = static_cast<std::int32_t>(std::min(opt.side, 16u));
        else if (x->path >= 0 && x->left > 0 && x->left < t.side - t.side / 4)
            x->left = 0;
}
// ... now
void with_ways(Word* R, OptLoop* loop)
{
    Tree& t = *loop->tree;
    if (make_unit(R, loop) != nullptr)
        return;
    // (one of them cannot be: none of them, then)
    while (t.paths.size() > std::max(t.made, std::size_t{1})) {
        const Path& p = t.paths.back();
        if (!not_compiled_yet)
            t.tried[{p.parent, p.at}] = 100;
        for (const auto& x : loop->exits)
            if (x->path == p.parent && x->step == p.at)
                x->left = not_compiled_yet ? static_cast<std::int32_t>(opt.side) * 8 : INT32_MAX;
        t.paths.pop_back();
    }
}

std::uint64_t seen_of(Word w)
{
    return anyw::is_int48(w) ? 1 : anyw::is_float(w) ? 2 : w.u == 0 ? 3 : w.u <= 7 || (w.u >> 48) != 0 ? 4 : static_cast<std::uint64_t>(reinterpret_cast<std::uintptr_t>(w.p->type));
}

std::uint64_t seen_dict(Word w) { return w.u <= 7 || is_a_dict(w.p) ? 4 : seen_of(w); }

// (a function that a way goes into has to have code, for its cells: at this call, then)
void soon(const Func* f)
{
    if (f != nullptr && f->jit == nullptr && f->countdown != ~0u) {
        f->met = true;
        f->countdown = 1;
    }
}

// An instruction that the interpreter is about to run while a way is recorded; false: the record is at its end
bool record(Frame* fr, const std::uint32_t* ip, Word* R)
{
    Recorder& r = recorder;
    const Func* const f = fr->fn;
    const auto pc = static_cast<std::uint32_t>(ip - f->code);
    const int depth = nframes - r.depth;
    if (opt.stats && r.steps.empty())
        clock_gettime(CLOCK_MONOTONIC, &r.began);
    if (depth < 0) {
        r.on = r.on && !r.steps.empty();
        if (r.on)
            recorded(R, false, r.steps.back().pc, r.steps.back().depth, r.steps.size() - 1);
        return false;
    }
    if (depth == 0 && f == r.loop->fn && pc == r.loop->pc && ((r.parent >= 0 && !r.same) || !r.steps.empty())) {
        recorded(R, true, pc, 0, r.steps.size());
        return false;
    }
    if (f->jit != nullptr)
        for (const auto& l : f->jit->loops)
            if (l->pc == pc) {
                auto h = std::find_if(r.heads.begin(), r.heads.end(), [&](const auto& x) { return x[0] == pc && x[1] == static_cast<std::uint32_t>(depth); });
                if (h == r.heads.end()) {
                    r.heads.push_back({pc, static_cast<std::uint32_t>(depth), static_cast<std::uint32_t>(r.steps.size()), 1});
                } else if (++(*h)[3] > (depth == 0 ? 1u : 200u)) {   // (another loop goes round: it has units of its own)
                    recorded(R, false, pc, static_cast<std::uint32_t>(depth), (*h)[2]);
                    return false;
                }
            }
    const auto op = static_cast<Op>(ip[0] & 0xff);
    if (r.steps.size() >= steps_most || op == GEN || op == YIELD || op == RESUME) {
        recorded(R, false, pc, static_cast<std::uint32_t>(depth), op == GEN || op == YIELD || op == RESUME ? r.steps.size() : 0);
        return false;
    }
    r.top = std::max(r.top, static_cast<std::uint32_t>(R - frames[r.depth - 1].base) + f->nregs);
    Step s{f, pc, static_cast<std::uint32_t>(depth), {0, 0, 0}};
    const std::uint32_t ins = ip[0], a = opA(ins), b = opB(ins), c = opC(ins);
    switch (op) {
    case DYN2: s.seen[0] = seen_of(R[b]), s.seen[1] = seen_of(R[c]); break;
    case DYN: case QDYN:
        for (std::uint32_t k = 0; k < std::min(c, 3u); k++)
            s.seen[k] = seen_of(R[b + k]);
        break;
    case CALL: soon(f->image->funcrefs[ip[1]]); break;
    case CALLV:
        s.seen[0] = seen_of(R[a]);
        if (s.seen[0] > 7 && ip[1] < class_of(R[a].p)->vtable.size())
            soon(class_of(R[a].p)->vtable[ip[1]]);
        break;
    case CALLM: s.seen[0] = seen_of(R[a]); break;
    case GETF: s.seen[0] = seen_of(R[b]); break;
    case SETF: s.seen[0] = seen_of(R[a]); break;
    case DGET: case DIN: case DSET: s.seen[0] = seen_dict(R[op == DGET ? b : op == DIN ? c : a]); break;
    case CALLN: s.seen[0] = native_kind(f->image->natives[ip[1]]) == 2 ? seen_dict(R[a]) : 0; break;
    case ISINST: case ANYIS: case UNBOX: case DYNTO: s.seen[0] = seen_of(R[b]); break;
    default: break;
    }
    r.steps.push_back(s);
    return true;
}

// -- leaving -------------------------------------------------------------------------------------------------

Word exit_words[1024];   // the fields of the objects that an exit makes

std::uint64_t leave_unit(ExitRec* x)
{
    Word* const R = frames[nframes - 1].base;
    for (const Inlined& i : x->frames)
        if (R + i.base + i.fn->nregs > regs_used)
            regs_used = R + i.base + i.fn->nregs;
    if (!x->objects.empty()) {
        // (on this stack while they are made: a collection may run, which scans it)
        Word fields[1024];
        Object* made[256];
        const Made& last = x->objects.back();
        std::memcpy(fields, exit_words, (last.from + last.n) * sizeof(Word));
        for (std::size_t k = 0; k < x->objects.size(); k++) {
            const Made& m = x->objects[k];
            made[k] = m.cls == &tuple_class ? new_tuple(m.n, m.tref) : new_object(m.cls);
            std::memcpy(fields_of(made[k]), fields + m.from, m.n * sizeof(Word));
        }
        for (std::size_t k = 0; k < x->objects.size(); k++)
            for (const auto& [f, o] : x->objects[k].refs)
                fields_of(made[k])[f] = wp(made[o]);
        for (const auto& [r, o] : x->regs)
            R[r] = wp(made[o]);
    }
    if (!x->frames.empty())
        make_frames(&x->frames);
    OptLoop* const loop = x->loop;
    if (x->raises)
        return raised() ? raised_bit | x->pc : x->pc;
    if (x->path >= 0) {
        if (--x->left < 0 && !recorder.on) {
            Tree& t = *loop->tree;
            int& tried = t.tried[{x->path, x->step}];
            const auto pc = x->pc;
            if (std::any_of(t.paths.begin(), t.paths.end(), [&](const Path& p) { return p.parent == x->path && p.at == x->step; })) {
                with_ways(R, loop);   // (x is no more)
                return pc;
            }
            if (tried >= 3 || t.paths.size() >= ways_most || !opt.sides) {
                x->left = INT32_MAX;
            } else {
                tried++;
                recorder = Recorder{};
                recorder.loop = loop;
                recorder.parent = x->path;
                recorder.at = x->step;
                recorder.depth = nframes - static_cast<int>(x->frames.size());
                recorder.pc = x->pc;
                recorder.same = x->same;
                recorder.on = true;
            }
        }
    } else if (x->counts && opt.fail == 0 && --loop->fails <= 0) {
        loop->code = nullptr;
        loop->left = opt.after;
    }
    return x->pc;
}
