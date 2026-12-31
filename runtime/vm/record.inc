// SPDX-License-Identifier: MIT
// Part of vm.cpp (SNAKEHEAD_VM_RECORD): the record of what types came to each instruction of dynamic code, how often a
// function was called and how many rounds its loops made (docs/design/bytecode-aot.md, 5.1). Off unless SNAKEHEAD_PGO_GENERATE
// names a file: then it is written at the program's end, and when SIGUSR1 asks for it, to FILE.PID.
//
// It is never a proof: what is in it came, and what is not in it may come all the same. So it is a sample, and costs next to
// nothing:
// - The interpreter runs a copy of its loop that notes each instruction's operands while a window of the function is open:
//   for its first counts (a count: a call, a return into it, a loop's round), then for a few of them after a period, which
//   doubles up to `last_period`. The window is another jump table, so that outside one nothing is asked.
//   Without the JIT the plain loop runs, and leaves for that copy: at the first call of each function, whose first instruction
//   is a trap until then, and by the counters of rounds and returns that it has anyway.
// - Compiled code (jit/jit.inc) only counts, calls and loops' rounds. At the end of a period it leaves for the interpreter,
//   which opens a window there.
// - Classes are no sample: one that is new to an instruction's cell is noted where the cell learns of it (jit.inc, noted),
//   and is kept here, not with the code, which may be freed (free_retired).
// The windows depend on the counts alone, not on the time or on addresses: two runs of a program give the same record.

namespace record {

bool on = false;

// The kinds of values, a bit each; of an instruction's record 16 bits for each operand and for its result
enum Kind : std::uint32_t {
    K_INT31 = 1, K_INT47 = 2, K_INT = 4, K_FLOAT = 8, K_BOOL = 16, K_NONE = 32, K_STR = 64, K_BYTES = 128, K_LIST = 256, K_TUPLE = 512,
    K_DICT = 1024, K_SET = 2048, K_FUNCTION = 4096, K_TYPE = 8192, K_OBJECT = 16384, K_OTHER = 32768
};
constexpr const char* kind_names[] = {"int31", "int47", "int", "float", "bool", "None", "str", "bytes", "list", "tuple",
                                      "dict", "set", "function", "type", "object", "other"};
enum At : std::uint8_t { FIRST, SECOND, RESULT, CALLED };
constexpr std::uint64_t reached = std::uint64_t{1} << 48;   // (an instruction of which there is nothing else to say)

constexpr std::int64_t first_window = 64, window = 8;
// (of compiled code. Odd: what a program does in turns of two, four or eight would else come to every window at the same turn)
constexpr std::int32_t first_period = 63, compiled_period = 1023, last_period = 32767;
constexpr std::int32_t longer(std::int32_t period) { return period < last_period ? period * 2 + 1 : period; }

// Without the JIT: one window for all functions. A function's first instruction is a trap until it is called; that opens the first window,
// and then every so many rounds of loops and returns do, by the counters that the plain loop has
constexpr std::uint32_t trap = 0xff;   // (no opcode)
static_assert(op_count <= trap);
constexpr std::uint64_t rounds_between = 1 << 14, returns_between = 1 << 12;
constexpr std::int64_t later_window = 16;
std::int64_t window_left = 0;    // counts until it closes
std::uint64_t weight = 1;        // how many a call or a round counts for that is seen in it
void opens(std::uint64_t period)
{
    window_left = later_window;
    weight = period / later_window;
}
// f is called for the first time: its first instruction in its place
SNAKEHEAD_COLD void first_call(const Func* f)
{
    window_left = first_window;
    weight = 1;
    const_cast<std::uint32_t*>(f->code)[0] = f->rec_first;   // (in RAM: SNAKEHEAD_VM_IMAGE_RAM)
}
void set_traps(const Image* im)
{
    for (const Func* f : im->funcs)
        if (f->ncode != 0) {
            f->rec_first = f->code[0];
            const_cast<std::uint32_t*>(f->code)[0] |= trap;
        }
}

constexpr int most = 4;
// Which classes or functions came: the first four, and whether there were more
struct Met {
    std::uintptr_t of[most] = {};   // a VClass; | 1: a Func; | 2: a Descriptor
    bool more = false;
};
struct Site {
    Met met[4];
};
// What compiled code counts down at a function's entry or a loop's end (the stencil COUNT): near the code, so that it takes one
// instruction and a jump. A program with more of them than this has some that are not counted
std::int32_t lefts[1 << 16];
std::uint32_t used = 0;
struct Count {
    std::int32_t* left = nullptr;   // (null: it is not counted, but by the interpreter)
    std::int32_t period = compiled_period;
    std::uint64_t done = 0;
    std::uint32_t pc = 0;
    bool entry = false;
    std::uint64_t total() const { return left == nullptr ? 0 : done + static_cast<std::uint64_t>(period - *left); }
};

struct Rec {
    const Func* fn = nullptr;
    std::int64_t left = first_window;    // counts until its window closes; 0: it is closed
    std::int32_t period = first_period;  // ... and until the next one opens
    std::unique_ptr<std::uint64_t[]> words;            // by pc: an instruction's kinds; a loop's end: its rounds, interpreted
    std::unique_ptr<std::unique_ptr<Site>[]> sites;    // by pc
    std::vector<std::uint32_t> params;                 // kinds
    std::vector<Met> param_met;
    std::uint32_t result = 0;
    Met result_met;
    std::vector<Count> counts;
};
std::vector<Rec*> recs;   // (in the order of their functions' first calls; never freed, as the functions are not)
struct Loaded {
    const Image* image;
    std::uint64_t digest, size;
};
std::vector<Loaded> images;

SNAKEHEAD_COLD Rec* make(const Func* f)
{
    auto* const r = new Rec;
    r->fn = f;
    r->words = std::make_unique<std::uint64_t[]>(f->ncode);
    r->sites = std::make_unique<std::unique_ptr<Site>[]>(f->ncode);
    r->params.resize(f->nparams);
    r->param_met.resize(f->nparams);
    f->rec = r;
    recs.push_back(r);
    return r;
}
inline Rec* of(const Func* f) { return f->rec != nullptr ? f->rec : make(f); }
inline bool open(const Func* f) { return f->rec != nullptr && f->rec->left > 0; }

// A count of an interpreted function whose window is open, or whose period is over: whether it is open from here on
[[gnu::noinline]] bool tick(const Func* f)
{
    Rec* r = f->rec;
    if (r == nullptr) {
        make(f);
        f->tick = 0;
        return true;
    }
    if (r->left == 0) {
        r->left = window;
    } else if (--r->left == 0) {
        f->tick = r->period;
        r->period = longer(r->period);
        return false;
    }
    f->tick = 0;
    return true;
}

void met(Met& m, std::uintptr_t what)
{
    for (std::uintptr_t& p : m.of) {
        if (p == what)
            return;
        if (p == 0) {
            p = what;
            return;
        }
    }
    m.more = true;
}
void met(Rec* r, std::uint32_t pc, At at, std::uintptr_t what)
{
    std::unique_ptr<Site>& s = r->sites[pc];
    if (s == nullptr)
        s = std::make_unique<Site>();
    met(s->met[at], what);
}
std::uintptr_t class_word(Word w) { return reinterpret_cast<std::uintptr_t>(class_of(w.p)); }

std::uint32_t object_kind(Word w)
{
    const Object* const o = w.p;
    if (o->type == &StrObject::gc_type)
        return K_STR;
    if (o->type == &intbox_class.gctype)
        return K_INT;
    if (is_list_object(o))
        return K_LIST;
    if (is_tuple_object(o))
        return K_TUPLE;
    if (o->type == &fn_class_gctype())
        return K_FUNCTION;
    if (o->type == &typebox_class.gctype)
        return K_TYPE;
    if (script_class(w) != nullptr)
        return K_OBJECT;
    if (is_dict_object(o))
        return K_DICT;
    if (is_set_object(o))
        return K_SET;
    return o->type == &BytesObject::gc_type || o->type == &ByteArrayObject::gc_type ? K_BYTES : K_OTHER;
}
// of an Any; 0: it is none (a local that has no value yet)
inline std::uint32_t kind_of(Word w)
{
    if (anyw::is_int48(w)) {
        const std::int64_t v = static_cast<std::int64_t>(w.u << 16) >> 16;
        return v >= INT32_MIN && v <= INT32_MAX ? K_INT31 : K_INT47;
    }
    if (anyw::is_ref(w))
        return object_kind(w);
    if (w.u <= 7)
        return w.u == anyw::none ? K_NONE : w.u == anyw::false_ || w.u == anyw::true_ ? K_BOOL : 0;
    return K_FLOAT;
}
// of a register whose type is known: its word says nothing by itself. 0: not told
std::uint32_t kind_typed(const Image* im, std::uint32_t t, Word w)
{
    const TypeDesc* d = &im->types[t];
    if (d->tag == T_OPT) {
        d = &im->types[d->a];
        if (d->tag != T_STR && d->tag != T_CLASS && d->tag != T_LIST && d->tag != T_DICT && d->tag != T_FUNC)
            return 0;
        if (w.p == nullptr)
            return K_NONE;
    }
    switch (d->tag) {
    case T_INT: {
        const Int i = iv(w);
        if (!i.is_small())
            return K_INT;
        const std::int64_t v = i.value();
        return v >= INT32_MIN && v <= INT32_MAX ? K_INT31 : v >= -(std::int64_t{1} << 47) && v < (std::int64_t{1} << 47) ? K_INT47 : K_INT;
    }
    case T_FLOAT: return K_FLOAT;
    case T_BOOL: return K_BOOL;
    case T_NONE: return K_NONE;
    case T_STR: return K_STR;
    case T_LIST: return K_LIST;
    case T_TUPLE: case T_TUPOF: return K_TUPLE;
    case T_DICT: return K_DICT;
    case T_FUNC: return K_FUNCTION;
    case T_ANY: return kind_of(w);
    case T_CLASS: return anyw::is_ref(w) && script_class(w) != nullptr ? K_OBJECT : 0;
    default: return 0;
    }
}

inline void came(Rec* r, std::uint32_t pc, At at, Word w)
{
    const std::uint32_t k = kind_of(w);
    std::uint64_t& had = r->words[pc];
    if ((had >> (16 * at) & k) != k)
        had |= std::uint64_t{k} << (16 * at);
    if (k == K_OBJECT)
        met(r, pc, at, class_word(w));
}

inline DOp operation(const Image* im, const std::uint32_t* ip) { return static_cast<DOp>(((ip[0] & 0xff) == QDYN ? im->qslots[ip[1]]->w : ip[1]) & 0xff); }

// What comes to the instruction at ip of f, before it runs
void operands(const Func* f, const std::uint32_t* ip, const Word* R)
{
    const std::uint32_t ins = *ip;
    const auto op = static_cast<Op>(ins & 0xff);
    Rec* const r = of(f);
    const auto pc = static_cast<std::uint32_t>(ip - f->code);
    switch (op) {
    case DYN: case QDYN: case DYN2: {
        const DOp what = operation(f->image, ip);
        const std::uint32_t n = op == DYN2 ? 2 : opC(ins);
        if (n == 0)
            break;
        const Word x = R[opB(ins)];
        if (what == DOp::Call) {
            const std::uint32_t k = kind_of(x);
            if (k == K_FUNCTION)
                met(r, pc, CALLED, reinterpret_cast<std::uintptr_t>(static_cast<const FnObj*>(x.p)->fn) | 1);
            else if (k == K_TYPE)
                met(r, pc, CALLED, reinterpret_cast<std::uintptr_t>(fields_of(x.p)[0].p) | 2);
        }
        came(r, pc, FIRST, x);
        if (n >= 2 && what != DOp::Call && what != DOp::CallMethod && what != DOp::Builtin)
            came(r, pc, SECOND, R[op == DYN2 ? opC(ins) : opB(ins) + 1]);
        break;
    }
    case UNBOX: case ANYIS: case DYNTO: came(r, pc, FIRST, R[opB(ins)]); break;
    case CALLV: case CALLM:
        r->words[pc] |= K_OBJECT;
        met(r, pc, FIRST, class_word(R[opA(ins)]));
        break;
    case CALLF: met(r, pc, CALLED, reinterpret_cast<std::uintptr_t>(static_cast<const FnObj*>(R[opA(ins)].p)->fn) | 1); break;
    default: return;
    }
    r->words[pc] |= reached;
}
// The same for a helper of compiled code: the function is the top frame's
void operands(const std::uint32_t* ip, const Word* R) { operands(frames[nframes - 1].fn, ip, R); }
void first_operand(const std::uint32_t* ip, Word w)
{
    const Func* const f = frames[nframes - 1].fn;
    came(of(f), static_cast<std::uint32_t>(ip - f->code), FIRST, w);
}

// Whether the result of an instruction is an Any that says what a list, an object or an iterator held
bool gives(const Image* im, const std::uint32_t* ip)
{
    const auto op = static_cast<Op>(*ip & 0xff);
    if (op == RESUME)
        return (ip[1] & 0x7f) == M_FORANY;
    if (op != DYN && op != QDYN && op != DYN2)
        return false;
    const DOp what = operation(im, ip);
    return what <= DOp::Xor || what >= DOp::IAdd || what == DOp::GetItem || what == DOp::GetAttr;
}

// An instruction whose result the next one of the same frame finds in its register
struct Pending {
    Rec* rec = nullptr;
    const std::uint32_t* next = nullptr;
    int frame = 0;
    std::uint32_t pc = 0, reg = 0;
} pending;

void typed_value(const Image* im, std::uint32_t t, Word w, std::uint32_t* kinds, Met* m)
{
    const std::uint32_t k = kind_typed(im, t, w);
    *kinds |= k;
    if (k == K_OBJECT)
        met(*m, class_word(w));
}
void parameters(Rec* r, const Word* R)
{
    const Func* const f = r->fn;
    for (std::uint32_t i = 0; i < f->nparams; i++) {
        std::uint32_t t = i < f->ptypes.size() ? f->ptypes[i] : 0;
        if (t == 0 || f->image->types[t - 1].tag == T_UNION || f->image->types[t - 1].tag == T_PROTOCOL) {   // (self: by its register's type)
            t = 0;
            for (const Func::RegType& rt : f->rtypes)
                if (rt.reg == i)
                    t = rt.type1;
        }
        if (t != 0)
            typed_value(f->image, t - 1, R[i], &r->params[i], &r->param_met[i]);
    }
}

// Before the instruction at ip, in a window of its function's
[[gnu::noinline]] void note(const Frame* fr, const std::uint32_t* ip, const Word* R)
{
    const Func* const f = fr->fn;
    Rec* const r = of(f);
    if (pending.rec != nullptr) {
        if (pending.rec == r && pending.next == ip && pending.frame == nframes)
            came(r, pending.pc, RESULT, R[pending.reg]);
        pending.rec = nullptr;
    }
    if (ip == f->code)
        parameters(r, R);
    const auto op = static_cast<Op>(*ip & 0xff);
#if SNAKEHEAD_VM_JIT
    if ((op == RET || op == RET0) && f->jit != nullptr && r->left > 0)
        r->left = 0;   // (its next call is compiled code's again: the window ends with the frame, not wherever that code is left next)
#endif
    if ((op == RET || op == RET0) && fr->gen == nullptr && f->rtype != 0) {
        Word none;
        none.u = 0;
        typed_value(f->image, f->rtype - 1, op == RET ? R[opA(*ip)] : none, &r->result, &r->result_met);
        return;
    }
    operands(f, ip, R);
    if (gives(f->image, ip))
        pending = Pending{r, ip + 1 + words_after(op), nframes, static_cast<std::uint32_t>(ip - f->code), opA(*ip)};
}

// -- compiled code's -------------------------------------------------------------------------------

struct Whose {
    Rec* rec;
    std::uint32_t at;   // among its counts
};
Whose count_of[std::size(lefts)];

// Whether a part of a function has a dynamic operation: what has none, or only tests and conversions of an Any to what the compiler takes it
// for, is typed code, whose tight loops would be slower by the count (up to 1.15 times), and is worth compiling ahead of time as it is. That it ran often is known: it was compiled
bool any_dynamic(const Func* f, std::uint32_t from, std::uint32_t to)
{
    for (std::uint32_t pc = from; pc < to; pc += 1 + words_after(static_cast<Op>(f->code[pc] & 0xff)))
        switch (static_cast<Op>(f->code[pc] & 0xff)) {
        case DYN: case QDYN: case DYN2: case CALLV: case CALLM: case CALLF: return true;
        case RESUME:
            if (gives(f->image, f->code + pc))
                return true;
            break;
        default: break;
        }
    return false;
}
// The count of the function's entry, or of the loop whose end is at pc: one for as long as the program runs, whatever
// becomes of the code. Null: it is not counted
std::int32_t* count_at(const Func* f, std::uint32_t pc, bool entry)
{
    Rec* const r = of(f);
    for (Count& c : r->counts)
        if (c.pc == pc && c.entry == entry)
            return c.left;
    std::uint32_t from = 0, to = f->ncode;
    if (!entry) {
        to = pc;
        const auto off = (f->code[pc] & 0xff) == LOOP ? std::int64_t{1} + opsBx(f->code[pc]) : std::int64_t{2} + static_cast<std::int32_t>(f->code[pc + 1]);
        from = static_cast<std::uint32_t>(std::int64_t{pc} + off);
    }
    if (used == std::size(lefts) || !any_dynamic(f, from, to)) {
        r->counts.push_back({nullptr, 0, 0, pc, entry});
        return nullptr;
    }
    std::int32_t* const left = &lefts[used];
    // (one that no window has seen yet, as it was compiled at its first call: at once, and then after ever longer periods)
    const std::int32_t period = r->left == first_window ? 0 : compiled_period;
    *left = period;
    count_of[used++] = {r, static_cast<std::uint32_t>(r->counts.size())};
    r->counts.push_back({left, period, 0, pc, entry});
    return left;
}
// One is used up: the interpreter does what comes next, in a window. (A loop's round is counted there, a call here)
void sampled(std::int32_t* left)
{
    const Whose of = count_of[left - lefts];
    Count* const c = &of.rec->counts[of.at];
    c->done += static_cast<std::uint64_t>(c->period) + (c->entry ? 1 : 0);
    c->period = longer(c->period);
    *left = c->period;
    of.rec->left = window;
    of.rec->fn->tick = 0;
}

// -- the file --------------------------------------------------------------------------------------

std::string path;

std::uint64_t digest(const std::uint8_t* p, std::size_t n)   // (FNV-1a; compiler/ocaml/src/vm/places.ml has it too)
{
    std::uint64_t h = 0xcbf29ce484222325u;
    for (std::size_t i = 0; i < n; i++)
        h = (h ^ p[i]) * 0x100000001b3u;
    return h;
}
std::string hex(std::uint64_t v)
{
    std::string s(16, '0');
    for (int i = 15; i >= 0; i--, v >>= 4)
        s[static_cast<std::size_t>(i)] = "0123456789abcdef"[v & 15];
    return s;
}
// what a class or a function is known by: its name with the module's
std::string name_of(std::uintptr_t what)
{
    std::string s;
    if ((what & 3) == 1) {
        s = "function:" + std::string(reinterpret_cast<const Func*>(what - 1)->name);
    } else if ((what & 3) == 2) {
        const auto* const d = reinterpret_cast<const Descriptor*>(what - 2);
        s = "type:" + std::string(d->name);   // (a built-in one)
        for (const auto& [link, c] : linker.classes)
            if (c->descp == d)
                s = "type:" + link;
    } else {
        const auto* const c = reinterpret_cast<const VClass*>(what);
        s = "class:" + (c->link.empty() ? c->name : c->link);
    }
    for (char& c : s)
        if (static_cast<unsigned char>(c) < ' ')
            c = '?';
    return s;
}
// The kinds, then the names in their order; "" where nothing came
std::string kinds_text(std::uint32_t kinds, const Met* m)
{
    std::string s;
    if (m != nullptr && m->of[0] != 0)   // (their names say it)
        kinds &= ~std::uint32_t{K_OBJECT};
    for (std::size_t i = 0; i < std::size(kind_names); i++)
        if ((kinds >> i & 1) != 0)
            s += std::string("\t") + kind_names[i];
    if (m != nullptr) {
        std::vector<std::string> names;
        for (const std::uintptr_t p : m->of)
            if (p != 0)
                names.push_back(name_of(p));
        std::sort(names.begin(), names.end());
        for (const std::string& n : names)
            s += "\t" + n;
        if (m->more)
            s += "\tmore";
    }
    return s;
}

std::string function_text(const Rec& r)
{
    const Func* const f = r.fn;
    // (a `+`: compiled code has not counted it, so that it is at least this. A `~`: no JIT, so that it is about this, by the windows)
#if SNAKEHEAD_VM_JIT
    const bool sampled_counts = !jit::on;
#else
    constexpr bool sampled_counts = true;
#endif
    const auto counted = [&](std::uint32_t pc, bool entry, std::uint64_t interpreted) {
        const char* more = "";
        for (const Count& c : r.counts)
            if (c.entry == entry && c.pc == pc) {
                interpreted += c.total();
                more = c.left == nullptr ? "+" : "";
            }
        if (sampled_counts && interpreted > static_cast<std::uint64_t>(first_window))
            more = "~";
        return interpreted == 0 && *more == '\0' ? std::string() : std::to_string(interpreted) + more;
    };
    const std::string calls = counted(0, true, f->rec_calls);
    std::string s = "function\t" + std::string(f->name) + "\t" + (calls.empty() ? "0" : calls) + "\n";
    for (std::uint32_t i = 0; i < f->nparams; i++)
        if (const std::string k = kinds_text(r.params[i], &r.param_met[i]); !k.empty())
            s += "param\t" + std::to_string(i) + k + "\n";
    if (const std::string k = kinds_text(r.result, &r.result_met); !k.empty())
        s += "result" + k + "\n";
    static constexpr const char* const places[] = {"first", "second", "result", "called"};
    for (std::uint32_t pc = 0; pc < f->ncode; pc += 1 + words_after(static_cast<Op>(f->code[pc] & 0xff))) {
        const auto op = static_cast<Op>(f->code[pc] & 0xff);
        std::uint64_t w = r.words[pc];
        const std::string at = std::to_string(pc);
        if (op == LOOP || op == FORLT || op == FORGT) {
            if (const std::string rounds = counted(pc, false, w); !rounds.empty())
                s += "loop\t" + at + "\t" + rounds + "\n";
            continue;
        }
        if (w == 0)
            continue;
        s += "at\t" + at + "\n";
        const Site* const site = r.sites[pc].get();
        for (int k = 0; k < 4; k++)
            if (const std::string t = kinds_text(k == CALLED ? 0 : static_cast<std::uint32_t>(w >> (16 * k) & 0xffff), site != nullptr ? &site->met[k] : nullptr); !t.empty())
                s += std::string(places[k]) + t + "\n";
    }
    return s;
}

// The whole record, functions by name within their image, to FILE.PID; under another name until it is whole
SNAKEHEAD_COLD void write()
{
    std::string s = "snakehead raw pgo 1: types\n";
    for (const Loaded& l : images) {
        std::vector<const Rec*> own;
        for (const Rec* r : recs)
            if (r->fn->image == l.image)
                own.push_back(r);
        std::stable_sort(own.begin(), own.end(), [](const Rec* a, const Rec* b) { return a->fn->name < b->fn->name; });
        s += "image\t" + hex(l.digest) + "\t" + std::to_string(l.size) + "\n";
        for (const Rec* r : own)
            s += function_text(*r);
    }
    s += "end\n";
#if defined(_WIN32)
    const std::string to = path + "." + std::to_string(_getpid()), part = to + ".part";
#else
    const std::string to = path + "." + std::to_string(getpid()), part = to + ".part";
#endif
    const int f = snakehead::detail::open_file(part.c_str(), true);
    std::error_code failed;
    if (f < 0 || !snakehead::detail::write_whole(f, s))
        failed = std::make_error_code(std::errc::io_error);
    if (f >= 0)
        snakehead::detail::close_file(f);
    if (!failed)
        std::filesystem::rename(part, to, failed);
    if (failed) {
        std::error_code left;
        std::filesystem::remove(part, left);
        snakehead::write_line(snakehead::Stream::err, "SNAKEHEAD_PGO_GENERATE: " + to + " cannot be written");
    }
}

// When an image is loaded: `bytes` as they are in its file
void loaded(const Image* im, const std::uint8_t* bytes, std::size_t size)
{
    static bool asked = false;
    if (!asked) {
        asked = true;
        const char* const v = std::getenv("SNAKEHEAD_PGO_GENERATE");
        if (v == nullptr || *v == '\0')
            return;
        path = v;
        on = true;
        std::atexit(write);
#if !defined(_WIN32)
        snakehead::detail::record_wanted = write;
        std::signal(SIGUSR1, [](int) { snakehead::detail::interrupt_state.fetch_or(snakehead::detail::interrupt_record, std::memory_order_relaxed); });
#endif
    }
    if (on) {
        images.push_back({im, digest(bytes, size), size});
#if SNAKEHEAD_VM_JIT
        if (!jit::on)
#endif
            set_traps(im);
    }
}

}  // namespace record
