// SPDX-License-Identifier: MIT
// Part of jit.inc: an optimising tier for hot loops, an EXPERIMENT (docs/design/opt-jit.md). Off unless the
// environment has SNAKEHEAD_VM_OPT.
//
// The unit is one loop, with the loops in it, entered at its head in the middle of a run: everything is in the VM's
// registers there. Its bytecode becomes SSA (blocks with parameters), typed by what the instructions say, by what the
// registers hold when it is compiled and, for operations of two Anys, by what the baseline's stencils recorded
// (RECORD). Values stay in the machine's registers through the loop. A test that fails leaves BEFORE its instruction:
// the exit writes back the VM registers that are not up to date (its State), and the interpreter does the instruction.
//
// The shape is docs/design/mir.md's (guards, states, values' types that say how the bits are read), so that the
// translation and the passes can move to MIR; the last part, x86-64, is what a back end of MIR takes the place of.
//
// No call, no allocation and no safe point is in a unit: the collector never sees a register that is not up to date.

// -- values ---------------------------------------------------------------------------------------------

// How a value's bits are read. I: a small int's word (twice the value); B: a bool's (0 or 2); H: an Any's int, 65536 times it
// (an overflow of it is one of the Any's 48 bits); F: a float; G: a float that its VM register holds as an Any; A: an
// Any's word; W: a word, whatever it is
enum class T : std::uint8_t { none, I, B, H, F, G, A, W };
inline bool in_xmm(T t) { return t == T::F || t == T::G; }

enum class V : std::uint8_t {
    phi, entry, ki, kf,
    add, sub, mul, and_, or_, xor_, shl, shr, mod, div, neg, abs,   // ints, `sh` the word's shift: 1 (I) or 16 (H)
    fadd, fsub, fmul, fdiv, fneg, fabs, fsqrt,
    i2f, f2i, h2i, i2h, cmpi, cmpf,
    fmov, bitf, fbit, boxh, boxg, boxb,
    unbh, unbg, small, nn, ltype, cls, hasbit, exact, idx, notzero, fnotzero, ne4, stop,     // tests
    size, data, lde, ste, ldf, stf, ldg, stg, ldk, app,
    // tracing: an object not made (`imm` its class), one made (`sh` 1: a tuple, `imm` its shape and its size); a VM register
    // written and read, and the VM's function for an instruction in between, which works on these; whether an object is of a class
    obj, alloc, stvm, ldvm, help, iscls,
};
enum Cond : std::uint8_t { EQ, NE, LT, LE, GT, GE };
inline Cond turned(Cond c) { return c == LT ? GT : c == LE ? GE : c == GT ? LT : c == GE ? LE : c; }
inline Cond inverse(Cond c) { return static_cast<Cond>(c == EQ ? NE : c == NE ? EQ : c == LT ? GE : c == LE ? GT : c == GT ? LE : LT); }

struct Val {
    V op;
    T ty = T::none;
    std::uint8_t sh = 0;       // a shift, a condition, or an element's kind (0: a word, 1: a float, 2: a bool's byte)
    int a = -1, b = -1, c = -1;
    std::int64_t imm = 0;
    int state = -1;            // a test's
    int block = -1;
    bool dead = false;
};
struct Kept {                  // an object not made, at an exit
    int id;
    VClass* cls;
    std::vector<int> fields;
    std::uint32_t tref = 0;
};
struct Help {
    Helper f;
    std::uint32_t base, pc;    // the registers of its function, from the unit's
    const Func* fn;
    const Cell* cell;
};
struct State {
    bool raises = false;       // after a Help
    std::vector<Kept> objects;
    bool same = false;         // (or the same instruction for another class)
    int path = -1;             // tracing: the other side of this way's branch
    std::uint32_t step = 0;
    bool quiet = false;        // (a safe point's: it says nothing against the code)
    std::vector<Inlined> frames;   // the outermost first
    std::uint32_t pc = 0;
    std::vector<std::pair<std::uint16_t, int>> regs;   // the VM registers not up to date, and what they hold
    bool on = false;           // goes on in the baseline's code (the loop's end), not by the interpreter
};
struct Block {
    std::uint32_t pc = 0;
    int loop = -1, idom = -1;
    std::vector<int> phis, ins;
    // the end: `kind` 0 none yet, 1 to to[0], 2 to to[0] where the condition holds, else to[1], 3 leaves (state `left`)
    int kind = 0;
    V test = V::notzero;       // cmpi, cmpf or notzero, of ta and tb
    Cond cond = NE;
    int ta = -1, tb = -1;
    int to[2] = {-1, -1};      // a block, or ~ a state (the loop's end)
    std::vector<int> args[2];
    int left = -1;
};
struct LoopInfo {
    int parent = -1, pre = -1, head = -1, state = -1, depth = 1;
    std::vector<int> latches;
    std::vector<int> objects;           // tracing: the objects not made that its head has parameters for
    std::vector<std::uint8_t> writes;   // by memory class
};
// what of memory a load reads and a store changes: a list's size and place, its elements by kind, globals, fields by offset
enum : int { m_head, m_word, m_float, m_bool, m_global, m_field, m_classes = m_field + 260 };

enum Need : std::uint8_t { dead, word, as_int, as_float, as_any, mixed };   // how a VM register is read next

struct Effect {
    std::pair<std::uint8_t, std::uint8_t> uses[4];   // a register and its Need
    int n = 0;
    int from = 0, many = 0;    // and so many from there on, as `kind`
    std::uint8_t kind = word;
    const Func* callee = nullptr;   // (each as its parameter says)
    int def = -1;
    bool kills = false;        // everything from `def` on (a callee's frame)
    int kill = -1;             // everything from there on
    bool all = false;          // not known: reads all
    bool ends = false;         // nothing follows
    std::int64_t jump = -1;
    bool falls = true;
    void use(std::uint32_t r, std::uint8_t k) { uses[n++] = {static_cast<std::uint8_t>(r), k}; }
};

// The loops whose code has a function in it, or takes a class's methods to be what they were, by these: when one
// changes, the code is let go of. (None runs then: a unit calls nothing)
std::multimap<const void*, OptLoop*> assumed;
void not_assumed(const OptLoop* loop) { std::erase_if(assumed, [&](const auto& x) { return x.second == loop; }); }
struct Recorder {
    bool on = false;
    OptLoop* loop = nullptr;
    int depth = 0;                // the frames, in the loop's own function
    int parent = -1;              // for a side way
    bool same = false;            // ... that begins at its parent's step
    std::uint32_t at = 0;
    std::uint64_t pc = 0;
    std::vector<Step> steps;
    std::vector<std::array<std::uint32_t, 4>> heads;   // the loops' heads met: the pc, the depth, the step, how often
    std::vector<std::uint8_t> kinds;
    std::uint32_t top = 0;
    struct timespec began{};
} recorder;
void assumed_no_more(const void* what)
{
    recorder.on = false;
    const auto [from, to] = assumed.equal_range(what);
    for (auto it = from; it != to; ++it) {
        it->second->code = nullptr;
        it->second->left = opt.after;
    }
}

struct Unit {
    // what is known of a function's bytecode
    struct Info {
        std::vector<std::uint8_t> need;     // how each register is read from each pc on
        std::vector<Effect> effects; // by pc
        std::vector<std::uint8_t> starts;   // by pc: a block begins there
        bool fit = false;                   // it can be a part of a unit
        bool plain = false;                 // ... of a trace: no generator
    };
    // the function being translated: the loop's own, or one called there, its registers `base` above the unit's
    const Func* fn;
    const Image* im;
    const FnCode* code;
    Info* info = nullptr;
    std::uint32_t nregs = 0, base = 0;
    std::vector<Inlined> inside;            // the calls it is in
    std::vector<const Info*> outer;         // and what is known of their callers
    std::map<const Func*, std::unique_ptr<Info>> infos;
    std::uint32_t taken_in = 0;             // the bytecode of the functions taken in
    std::uint32_t top = 0, deepest = 0;     // the registers and the frames that are used
    std::vector<const void*> assumes;       // functions and classes: when one changes the code is wrong
    bool not_yet = false;                   // a function called has no code yet: to be tried again

    OptLoop* loop;
    const Word* R;
    std::string why;           // it was refused
    bool never = false;        // ... and will be again

    std::vector<Val> vals;
    std::vector<Block> blocks;
    std::vector<State> states;
    std::vector<LoopInfo> loops;

    std::uint8_t need(std::uint32_t pc, std::uint32_t r) const { return info->need[std::size_t{pc} * nregs + r]; }
    // the same of any register of the unit's: one below the function's own is its callers', read when they go on
    std::uint8_t need_at(std::uint32_t pc, std::uint32_t r) const
    {
        if (r >= base)
            return r - base < nregs ? need(pc, r - base) : std::uint8_t{dead};
        for (std::size_t k = inside.size(); k-- != 0;) {
            const std::uint32_t below = k != 0 ? inside[k - 1].base : 0;
            if (r < below)
                continue;
            const std::uint32_t n = (k != 0 ? inside[k - 1].fn : loop->fn)->nregs;
            return r - below < n ? outer[k]->need[std::size_t{inside[k].resume} * n + (r - below)] : std::uint8_t{dead};
        }
        return dead;
    }

    using Objects = std::map<int, std::vector<int>>;      // the objects not made, and what their fields hold
    struct Env {
        std::vector<int> r;    // by VM register: -1 what it held at the unit's entry (up to date), -2 nothing any more
        std::vector<int> mem;  // by memory class, a version
        std::shared_ptr<const Objects> objects;            // (shared by the copies: changed in a new one)
        std::vector<std::pair<int, int>> forced;           // those made after all, and what they are now
    };
    struct Edge {
        int from, slot;
        Env env;
    };
    std::map<std::uint32_t, std::vector<Edge>> waiting;   // by the pc they go to
    std::map<std::uint32_t, int> head_block;              // an inner loop's (and the unit's) head, by pc
    std::vector<std::uint8_t> in_unit;                    // by pc
    std::map<std::uint32_t, std::uint32_t> loop_end;      // the heads in the unit, and their last back edge
    std::map<std::uint32_t, std::vector<std::uint8_t>> body;   // a head's own loop, by pc
    std::map<std::pair<std::uint32_t, std::uint64_t>, bool> general;   // (a head, a register): of more than one type, so an Any
    std::map<std::pair<std::uint32_t, T>, int> entries;
    std::map<std::array<std::int64_t, 7>, std::vector<int>> known;
    int cur = 0, version = 0;
    Env env;                   // now
    std::vector<int> before;   // the registers as they were before the instruction
    std::shared_ptr<const Objects> objects_before;
    std::uint32_t at = 0;      // the instruction
    int here = -1;             // its state
    bool again = false;

    Unit(OptLoop* l, const Word* r) : fn(l->fn), im(l->fn->image), code(l->fn->jit), nregs(l->fn->nregs), loop(l), R(r) {}
    std::uint32_t width() const { return tracing ? std::max<std::uint32_t>(loop->tree->top, loop->fn->nregs) : loop->fn->nregs + 128u; }

    // -- tracing (trace.inc) -----------------------------------------------------------------------
    bool tracing = false;
    struct Shape {             // what a loop's head expects of a register or a field: a value (a phi), or an object not made
        std::uint64_t key;
        int phi = -1, obj = -1;
        std::vector<Shape> fields;
    };
    struct Item {              // a way still to be translated, from a step on
        int path;
        std::uint32_t from;
        int block, slot;       // the branch it comes from
        const Func* fn;
        std::uint32_t base, pc;
        std::vector<Inlined> inside;
        std::vector<const Info*> outer;
        Env env;
    };
    std::vector<Item> items;
    std::vector<std::vector<Shape>> shapes;      // by loop
    std::vector<int> level;                      // by path: the loop it closes, 0 the innermost; -1 none
    std::vector<int> lowest;                     // ... or a way that parts from it
    std::vector<int> loop_id;                    // by level
    std::vector<Help> helps;
    std::vector<std::uint8_t> written_too;       // by VM register: a stvm writes it, so what it held at the entry is not there
    bool redo = false;
    std::map<int, std::uint32_t> shape_of_tuple;
    std::map<std::uint64_t, bool> real;          // the registers that hold a made object at the head
    std::vector<std::uint64_t> through;          // by block: the loops passed on the way to it
    bool peeled = false, peeling = false, lost = false;
    const Path* way = nullptr;
    int way_id = 0;
    std::uint32_t step = 0, expected = 0;
    bool translate_ways();
    void walk(Item start);
    void enter_level(int l);
    void close(int l);
    void real_object(int o);
    void match(const Shape& s, int v, std::map<int, int>& met, std::vector<int>& args);
    Shape shape_of(std::uint64_t key, int v, std::uint8_t how, int kind);
    void levels();
    void add_writes(int p, std::uint32_t upto, std::vector<std::uint8_t>& written) const;
    void trace_branch(std::int64_t yes, std::int64_t no);
    bool trace_call(const Func* f, std::uint32_t at_, std::uint32_t ret, std::uint32_t next, ResumeMode mode);
    void trace_return(int v);
    std::uint32_t field_place(std::uint32_t r);
    void class_fork(int v, const void* cls);
    bool trace_only(std::uint32_t pc, Op op, std::uint32_t next, std::uint32_t w);
    std::uint8_t came_now(std::uint32_t n) const;
    void learn(std::uint32_t r, std::uint64_t seen);
    void one_value();
    void place_blocks();
    int new_object_of(VClass* c, std::size_t n);
    void writes_vm(std::uint32_t r);
    void to_vm(std::uint32_t r);
    int helped(std::uint32_t pc, Helper f, int result, std::uint32_t next);
    void stored(int o, int v, std::int64_t ofs);
    int force(int v);
    std::vector<int>& fields_now(int v);
    const Step& now_step() const { return way->steps[step]; }
    bool is_obj(int v) const { return v >= 0 && val(v).op == V::obj; }
    // the type that a class's field holds
    static T field_type(const VClass* c, std::uint32_t i)
    {
        if (c->image == nullptr || i >= c->field_types.size())
            return T::W;
        const TypeTag t = c->image->types[c->field_types[i]].tag;
        return t == T_INT || t == T_BOOL ? T::I : t == T_FLOAT ? T::F : t == T_ANY ? T::A : T::W;
    }
    // a cell's way for the class that came: its place, 0 none
    std::uint64_t place_of(const Cell* cell) const
    {
        if (!tracing)
            return cell->place[1] == 0 ? cell->place[0] : 0;
        for (const std::uint64_t p : cell->place)
            if (p != 0 && (p & 0xffffffffffff & ~other_way) == now_step().seen[0])
                return p;
        return 0;
    }
    int& reg(std::uint32_t r) { return env.r[base + r]; }

    bool refuse(std::string s)
    {
        if (why.empty())
            why = std::move(s);
        return false;
    }

    // -- what the bytecode reads and writes ---------------------------------------------------------

    std::uint8_t kind_of(std::uint32_t type) const
    {
        const TypeTag t = im->types[type].tag;
        return t == T_INT || t == T_BOOL ? as_int : t == T_FLOAT ? as_float : t == T_ANY ? as_any : word;
    }
    const Effect& effect(std::uint32_t pc) const { return info->effects[pc]; }
    static bool is_sqrt(const Image* im, std::uint32_t w)
    {
        static const Image::Native sqrt_native = native_named("math.sqrt");
        return im->natives[w] == sqrt_native;
    }
    static std::uint8_t parameter(const Func* f, std::uint32_t i)
    {
        if (i >= f->ptypes.size() || f->ptypes[i] == 0)
            return word;
        const TypeTag t = f->image->types[f->ptypes[i] - 1].tag;
        return t == T_INT || t == T_BOOL ? as_int : t == T_FLOAT ? as_float : t == T_ANY ? as_any : word;
    }
    Effect effect_of(std::uint32_t pc) const
    {
        Effect e;
        const std::uint32_t ins = fn->code[pc], a = opA(ins), b = opB(ins), c = opC(ins);
        const auto op = static_cast<Op>(ins & 0xff);
        const std::uint32_t next = pc + 1 + words_after(op), w = next > pc + 1 ? fn->code[pc + 1] : 0;
        const auto two = [&](std::uint8_t k) { e.use(b, k); e.use(c, k); e.def = static_cast<int>(a); };
        const auto one = [&](std::uint8_t k) { e.use(b, k); e.def = static_cast<int>(a); };
        const auto window = [&](std::uint32_t from, std::uint32_t n, std::uint8_t k) { e.from = static_cast<int>(from); e.many = static_cast<int>(n); e.kind = k; };
        switch (op) {
        case NOP: break;
        case MOV: e.use(b, 0xff); e.def = static_cast<int>(a); break;   // (0xff: as a is read)
        case LOADK: case LOADI: case LOADNIL: case LOADB: case GETG: case NEW: e.def = static_cast<int>(a); break;
        case SETG: e.use(a, word); break;
        case ADDI: case SUBI: case MULI: case FDIVI: case MODI: case POWI: case BAND: case BOR: case BXOR: case SHL: case SHR: case DIVI:
        case EQI: case NEI: case LTI: case LEI: case GTI: case GEI: two(as_int); break;
        case NEGI: case INVI: case I2F: case ABSI: one(as_int); break;
        case ADDF: case SUBF: case MULF: case DIVF: case FDIVF: case MODF: case POWF:
        case EQF: case NEF: case LTF: case LEF: case GTF: case GEF: two(as_float); break;
        case NEGF: case ABSF: case F2I: one(as_float); break;
        case CMPIF: e.use(b, (w & 8) != 0 ? as_float : as_int); e.use(c, (w & 8) != 0 ? as_int : as_float); e.def = static_cast<int>(a); break;
        case EQS: case NES: case LTS: case LES: case GTS: case GES: case EQT: case IS: case CONCAT: case SIN: case DIN: case DGET: case SGET: case LIN: case ORD: two(word); break;
        case NOT: case STRLEN: case TOSTR: case REPR: case FIXED: case TRUTH: case LLEN: case DLEN: case GETF: case TGET: case GETFC: case ISINST: one(word); break;
        case JMP: case LOOP: e.jump = std::int64_t{pc} + 1 + opsBx(ins); e.falls = false; break;
        case JT: case JF: e.use(a, word); e.jump = std::int64_t{pc} + 1 + opsBx(ins); break;
        case JFEQI: case JFNEI: case JFLTI: case JFLEI: case JFGTI: case JFGEI: e.use(a, as_int); e.use(b, as_int); e.jump = std::int64_t{next} + static_cast<std::int32_t>(w); break;
        case JFEQF: case JFNEF: case JFLTF: case JFLEF: case JFGTF: case JFGEF: e.use(a, as_float); e.use(b, as_float); e.jump = std::int64_t{next} + static_cast<std::int32_t>(w); break;
        case FORLT: case FORGT: e.use(a, as_int); e.use(b, as_int); e.use(c, as_int); e.def = static_cast<int>(a); e.jump = std::int64_t{next} + static_cast<std::int32_t>(w); break;
        case CALL:
            window(a, b, word);
            e.callee = im->funcrefs[w];
            e.def = static_cast<int>(a);
            e.kills = true;
            break;
        case CALLV: case CALLM: window(a, b, word); e.def = static_cast<int>(a); e.kills = true; break;
        case CALLN:
            window(a, b, word);
            if (is_sqrt(im, w))
                e.kind = as_float;
            e.def = static_cast<int>(a);
            break;
        case CALLF: window(a, b + 1, word); e.def = static_cast<int>(a); e.kills = true; break;
        case RET: e.use(a, fn->rtype != 0 ? kind_of(fn->rtype - 1) : std::uint8_t{word}); e.ends = true; break;
        case RET0: e.ends = true; break;
        case RAISE: e.use(a, word); e.ends = true; break;
        case SETF: e.use(a, word); e.use(c, word); break;
        case NEWLIST: case NEWTUP: case JOIN: window(b, c, word); e.def = static_cast<int>(a); break;
        case LGET: case LGETI: case LGETF: case LGETB: case LGETR: e.use(b, word); e.use(c, as_int); e.def = static_cast<int>(a); break;
        case LSET: case LSETR: e.use(a, word); e.use(b, as_int); e.use(c, word); break;
        case LSETI: case LSETB: e.use(a, word); e.use(b, as_int); e.use(c, as_int); break;
        case LSETF: e.use(a, word); e.use(b, as_int); e.use(c, as_float); break;
        case LAPPEND: case LAPPENDR: e.use(a, word); e.use(b, word); break;
        case LAPPENDI: case LAPPENDB: e.use(a, word); e.use(b, as_int); break;
        case LAPPENDF: e.use(a, word); e.use(b, as_float); break;
        case NOTNONE: e.use(a, word); break;
        case BOX: one(kind_of(w)); break;
        case UNBOX: case ANYIS: case DYNTO: one(as_any); break;
        case DYN: case QDYN: {
            window(b, c, as_any);
            e.def = static_cast<int>(a);
            const auto o = static_cast<DOp>((op == QDYN ? im->qslots[w]->w : w) & 0xff);
            if (o == DOp::CallMethod || o == DOp::Call)   // (a callee's frame, as CALL's)
                e.kill = static_cast<int>(b);
            break;
        }
        case DYN2: two(as_any); break;
        default: e.all = true;
        }
        return e;
    }

    // from the last instruction to the first, until nothing changes
    bool needs()
    {
        const std::size_t n = fn->ncode;
        if (n * nregs > (std::size_t{1} << 22))
            return refuse("a long function");
        const std::uint8_t least = fn->handlers.size() != 0 ? word : dead;   // (a handler may read any)
        std::vector<std::uint8_t>& need_ = info->need;
        std::vector<Effect>& effects = info->effects;
        need_.assign((n + 1) * nregs, least);
        std::vector<std::uint32_t> pcs;
        effects.resize(n);
        for (std::uint32_t pc = 0; pc < n; pc += 1 + words_after(static_cast<Op>(fn->code[pc] & 0xff))) {
            pcs.push_back(pc);
            effects[pc] = effect_of(pc);
        }
        const auto join = [](std::uint8_t x, std::uint8_t y) -> std::uint8_t { return x == y || y == dead ? x : x == dead || x == word ? y : y == word ? x : std::uint8_t{mixed}; };
        std::vector<std::uint8_t> out(nregs);
        for (bool changed = true; changed;) {
            changed = false;
            for (std::size_t k = pcs.size(); k-- != 0;) {
                const std::uint32_t pc = pcs[k];
                const Effect& e = effect(pc);
                const std::uint32_t next = pc + 1 + words_after(static_cast<Op>(fn->code[pc] & 0xff));
                std::fill(out.begin(), out.end(), least);
                if (!e.ends && e.falls && next < n)
                    for (std::uint32_t r = 0; r < nregs; r++)
                        out[r] = join(out[r], need(next, r));
                if (e.jump >= 0 && e.jump < static_cast<std::int64_t>(n))
                    for (std::uint32_t r = 0; r < nregs; r++)
                        out[r] = join(out[r], need(static_cast<std::uint32_t>(e.jump), r));
                if (e.all) {
                    for (std::uint8_t& x : out)
                        x = std::max(x, std::uint8_t{word});
                } else {
                    const std::uint8_t of_def = e.def >= 0 ? out[static_cast<std::size_t>(e.def)] : std::uint8_t{dead};
                    if (e.def >= 0)
                        for (std::uint32_t r = static_cast<std::uint32_t>(e.def); r < (e.kills ? nregs : static_cast<std::uint32_t>(e.def) + 1); r++)
                            out[r] = least;
                    for (std::uint32_t r = e.kill >= 0 ? static_cast<std::uint32_t>(e.kill) : nregs; r < nregs; r++)
                        out[r] = least;
                    for (int i = 0; i < e.n; i++) {
                        std::uint8_t& x = out[e.uses[i].first];
                        x = join(x, e.uses[i].second == 0xff ? of_def : e.uses[i].second);
                    }
                    for (int r = e.from; r < e.from + e.many && r < static_cast<int>(nregs); r++)
                        out[static_cast<std::size_t>(r)] = join(out[static_cast<std::size_t>(r)], e.callee != nullptr ? parameter(e.callee, static_cast<std::uint32_t>(r - e.from)) : e.kind);
                }
                std::uint8_t* const mine = &need_[std::size_t{pc} * nregs];
                if (!std::equal(out.begin(), out.end(), mine)) {
                    std::copy(out.begin(), out.end(), mine);
                    changed = true;
                }
            }
        }
        return true;
    }

    // the loop of a head: what reaches one of its back edges without passing it
    std::vector<std::uint8_t> loop_of(std::uint32_t head) const
    {
        std::vector<std::uint8_t> in(fn->ncode, 0);
        in[head] = 1;
        for (bool changed = true; changed;) {
            changed = false;
            for (std::uint32_t pc = 0; pc < fn->ncode; pc += 1 + words_after(static_cast<Op>(fn->code[pc] & 0xff))) {
                if (in[pc] != 0)
                    continue;
                const Effect& e = effect(pc);
                const std::uint32_t next = pc + 1 + words_after(static_cast<Op>(fn->code[pc] & 0xff));
                const bool back = e.jump == static_cast<std::int64_t>(head) && pc >= head;
                const bool there = (e.falls && !e.ends && next < fn->ncode && in[next] != 0 && next != head)
                                   || (e.jump >= 0 && e.jump < static_cast<std::int64_t>(fn->ncode) && e.jump != static_cast<std::int64_t>(head) && in[static_cast<std::size_t>(e.jump)] != 0);
                if (pc > head && (back || there)) {
                    in[pc] = 1;
                    changed = true;
                }
            }
        }
        return in;
    }

    // -- making values ----------------------------------------------------------------------------

    bool dominates(int a, int b) const
    {
        while (b > a)
            b = blocks[static_cast<std::size_t>(b)].idom;
        return a == b;
    }
    Val& val(int v) { return vals[static_cast<std::size_t>(v)]; }
    const Val& val(int v) const { return vals[static_cast<std::size_t>(v)]; }
    bool constant(int v) const { return v >= 0 && val(v).op == V::ki; }
    static bool is_test(V op) { return (op >= V::unbh && op <= V::stop) || op == V::app; }
    // (they compute, and leave where the result does not fit)
    static bool may_leave(V op) { return (op >= V::add && op <= V::abs) || op == V::f2i || op == V::i2h || op == V::fsqrt || is_test(op); }
    static int reads(const Val& v)
    {
        switch (v.op) {
        case V::size: case V::data: return m_head;
        case V::lde: return m_word + v.sh;
        case V::ldg: return m_global;
        case V::ldf: return m_field + static_cast<int>(v.imm / 8);
        default: return -1;
        }
    }
    static bool pure(V op) { return op != V::stvm && op != V::ldvm && op != V::help && op != V::alloc && op != V::obj && op != V::phi && op != V::stop && op != V::ste && op != V::stf && op != V::stg && op != V::app; }

    int put(Val v)
    {
        if (tracing)
            for (int* x : {&v.a, &v.b, &v.c})
                if (is_obj(*x))
                    *x = force(*x);
        // (one like it that has been made on every way here)
        std::array<std::int64_t, 7> key{};
        const bool same = pure(v.op) && v.op != V::entry;
        if (same) {
            const int m = reads(v);
            key = {static_cast<std::int64_t>(v.op) << 16 | static_cast<std::int64_t>(v.ty) << 8 | v.sh, v.a, v.b, v.c, v.imm, m >= 0 ? env.mem[static_cast<std::size_t>(m)] : 0, 0};
            for (const int k : known[key])
                if (dominates(val(k).block, cur))
                    return k;
        }
        v.block = cur;
        if ((v.op == V::stop || v.op == V::app) && tracing) {   // (a state of its own: a safe point or a full list says nothing against the code)
            v.state = state_of(at, before);
            states[static_cast<std::size_t>(v.state)].quiet = true;
        }
        if (v.op == V::cls && tracing) {   // (its other classes may get ways of their own: class_fork)
            v.state = state_of(at, before);
            State& s = states[static_cast<std::size_t>(v.state)];
            s.path = way_id;
            s.step = step;
            s.same = true;
        }
        if (may_leave(v.op) && v.state < 0)
            v.state = state();
        vals.push_back(v);
        const int id = static_cast<int>(vals.size()) - 1;
        // (a constant and what a register held at the entry: before the loop)
        blocks[static_cast<std::size_t>(cur)].ins.push_back(id);
        if (same)
            known[key].push_back(id);
        return id;
    }
    int first(Val v)   // (in the unit's entry)
    {
        const int was = cur;
        cur = 0;
        const int id = put(v);
        cur = was;
        return id;
    }
    int ki(std::int64_t w, T ty) { return first({.op = V::ki, .ty = ty, .imm = w}); }
    int kf(std::uint64_t w, T ty) { return first({.op = V::kf, .ty = ty, .imm = static_cast<std::int64_t>(w)}); }
    int entry(std::uint32_t r, T ty)
    {
        const auto [it, fresh] = entries.try_emplace({r, ty}, -1);
        if (fresh)
            it->second = first({.op = V::entry, .ty = ty, .imm = r});
        return it->second;
    }
    // what a register holds, but for what a test only showed of it
    int plain(int v) const
    {
        while (v >= 0 && (val(v).op == V::unbh || val(v).op == V::unbg || val(v).op == V::small || val(v).op == V::nn || val(v).op == V::ltype || val(v).op == V::cls))
            v = val(v).a;
        return v;
    }
    int state_of(std::uint32_t pc, const std::vector<int>& held)
    {
        State s;
        s.pc = pc;
        s.frames = inside;
        const std::uint32_t own = loop->fn->nregs, first_frame = inside.empty() ? width() : inside[0].base, end = inside.empty() ? own : base + nregs;
        for (std::uint32_t r = 0; r < end; r++) {
            int v = held[r];
            const bool made = r >= first_frame;   // (a frame that the exit makes: each register, for the collector reads them by their types)
            if (need_at(pc, r) == dead) {
                if (made)
                    s.regs.push_back({static_cast<std::uint16_t>(r), ki(0, T::W)});
                continue;
            }
            if (v == -1)
                continue;
            if (v == -2) {   // (a callee's frame was there: nobody reads it, though an instruction that effect() does not know may seem to)
                if (made)
                    s.regs.push_back({static_cast<std::uint16_t>(r), ki(0, T::W)});
                continue;
            }
            v = plain(v);
            if (val(v).op == V::entry && val(v).imm == r && (!tracing || written_too[r] == 0))
                continue;
            s.regs.push_back({static_cast<std::uint16_t>(r), v});
        }
        if (tracing)
            for (std::size_t k = 0, n = s.regs.size(); k < n + s.objects.size(); k++) {   // (the objects not made that these hold, and those in them)
                const std::vector<int> held_ = k < n ? std::vector<int>{s.regs[k].second} : s.objects[k - n].fields;
                for (const int v : held_)
                    if (is_obj(v) && std::none_of(s.objects.begin(), s.objects.end(), [&](const Kept& o) { return o.id == v; })) {
                        std::vector<int> fields = (&held == &before ? objects_before : env.objects)->at(v);
                        for (int& f : fields)
                            f = plain(f);
                        const auto t = shape_of_tuple.find(v);
                        s.objects.push_back({v, reinterpret_cast<VClass*>(static_cast<std::uintptr_t>(val(v).imm)), std::move(fields), t != shape_of_tuple.end() ? t->second : 0});
                    }
            }
        if (opt.lose && s.regs.size() > 1)   // (a test of the tests: they must find it)
            s.regs.pop_back();
        states.push_back(std::move(s));
        return static_cast<int>(states.size()) - 1;
    }
    // The state of an exit that goes on in the baseline's code: that takes one register's value, or two's, from where it is
    // held, though nothing may read the register again (the value has another one too)
    int state_on(std::uint32_t pc)
    {
        const int s = state_of(pc, env.r);
        State& x = states[static_cast<std::size_t>(s)];
        x.on = inside.empty();
        if (!x.on)
            return s;
        const FnCode::Entry e = loop->fn->jit->entries[pc];
        for (const std::int16_t r : {e.t, e.f})
            if (x.on && r >= 0 && need(pc, static_cast<std::uint32_t>(r)) == dead) {
                const int v = plain(env.r[static_cast<std::size_t>(r)]);
                if (v == -2 || (v >= 0 && val(v).op == V::obj))
                    x.on = false;
                else if (v >= 0)
                    x.regs.push_back({static_cast<std::uint16_t>(r), v});
            }
        return s;
    }
    int state() { return here >= 0 ? here : here = state_of(at, before); }

    int un(V op, T ty, int a, int sh = 0) { return is_obj(a) && (op == V::nn || op == V::notzero || op == V::ne4) ? a : put({.op = op, .ty = ty, .sh = static_cast<std::uint8_t>(sh), .a = a}); }
    int bin(V op, T ty, int a, int b, int sh = 0) { return put({.op = op, .ty = ty, .sh = static_cast<std::uint8_t>(sh), .a = a, .b = b}); }

    // a value read as another type: the tests that takes
    int as(int v, T want)
    {
        const T ty = val(v).ty;
        if (ty == want)
            return v;
        switch (want) {
        case T::I:
            if (ty == T::B)
                return v;
            if (ty == T::A || ty == T::W) {
                if (constant(v))
                    return (val(v).imm & 1) == 0 ? ki(val(v).imm, T::I) : -1;
                return un(V::small, T::I, v);
            }
            if (ty == T::H)
                return constant(v) ? ki(val(v).imm >> 15, T::I) : un(V::h2i, T::I, v);
            break;
        case T::H:
            if (ty == T::A || ty == T::W) {
                if (constant(v)) {
                    Word w;
                    w.i = val(v).imm;
                    return anyw::is_int48(w) ? ki(static_cast<std::int64_t>(w.u << 16), T::H) : -1;
                }
                return un(V::unbh, T::H, v);
            }
            if (ty == T::I)
                return constant(v) && val(v).imm < (std::int64_t{1} << 47) && val(v).imm > -(std::int64_t{1} << 47) ? ki(val(v).imm * 32768, T::H) : un(V::i2h, T::H, v);
            break;
        case T::F:
            if (ty == T::G)
                return un(V::fmov, T::F, v);
            if (ty == T::W || ty == T::A)
                return un(V::bitf, T::F, v);
            break;
        case T::G:
            if (ty == T::F)
                return un(V::fmov, T::G, v);
            if (ty == T::A || ty == T::W)
                return un(V::unbg, T::G, v);
            break;
        case T::A:
            if (ty == T::H)
                return constant(v) ? ki(static_cast<std::int64_t>(static_cast<std::uint64_t>(val(v).imm) >> 16 | anyw::int_tag), T::A) : un(V::boxh, T::A, v);
            if (ty == T::G)
                return un(V::boxg, T::A, v);
            if (ty == T::W)
                return v;
            break;
        case T::W:
            if (ty == T::H || ty == T::G)
                return as(v, T::A);
            if (ty == T::F)
                return un(V::fbit, T::W, v);
            return v;
        default: break;
        }
        return -1;
    }
    static T type_of(std::uint8_t need) { return need == as_int ? T::I : need == as_float ? T::F : need == as_any ? T::A : T::W; }

    // the register r, as an instruction reads it
    int get(std::uint32_t r, T want)
    {
        int v = reg(r);
        if (v == -2) {
            refuse("a register read that holds nothing: r" + std::to_string(r) + " at " + std::to_string(at) + " of " + std::string(fn->name));
            return ki(0, want);
        }
        if (v == -1)
            v = entry(base + r, want == T::F ? T::F : want == T::A || want == T::H || want == T::G ? T::A : T::W);
        const int x = as(v, want);
        if (x < 0) {
            refuse("a register read as another type");
            return want == T::F || want == T::G ? kf(0, want) : ki(0, want);
        }
        // (what the test showed is known from here on)
        if (x != v && (val(x).op == V::unbh || val(x).op == V::unbg || val(x).op == V::small))
            for (std::uint32_t k = 0; k < env.r.size(); k++)
                if (env.r[k] == v)
                    env.r[k] = x;
        if (reg(r) == -1 && (val(x).op == V::unbh || val(x).op == V::unbg || val(x).op == V::small))
            reg(r) = x;
        return x;
    }
    void set(std::uint32_t r, int v) { reg(r) = v; }

    // -- the translation ------------------------------------------------------------------------------

    int new_block(std::uint32_t pc, int in_loop)
    {
        blocks.emplace_back();
        blocks.back().pc = pc;
        blocks.back().loop = in_loop;
        return static_cast<int>(blocks.size()) - 1;
    }
    Block& now() { return blocks[static_cast<std::size_t>(cur)]; }

    // the ways into a block, joined
    void join(std::uint32_t pc, std::vector<Edge>& in)
    {
        Block& b = now();
        int dom = in[0].from;
        for (const Edge& e : in) {
            int x = e.from;
            while (x != dom) {
                if (x > dom)
                    x = blocks[static_cast<std::size_t>(x)].idom;
                else
                    dom = blocks[static_cast<std::size_t>(dom)].idom;
            }
        }
        b.idom = dom;
        for (const Edge& e : in)
            blocks[static_cast<std::size_t>(e.from)].to[e.slot] = cur;
        const int me = cur;
        env = in[0].env;
        if (in.size() == 1)
            return;
        for (std::size_t m = 0; m < env.mem.size(); m++)
            for (const Edge& e : in)
                if (e.env.mem[m] != in[0].env.mem[m])
                    env.mem[m] = ++version;
        for (std::uint32_t r = 0; r < env.r.size(); r++) {
            const auto of = [&](const Edge& e) {
                const int v = plain(e.env.r[r]);
                return v >= 0 && val(v).op == V::entry && val(v).imm == r ? -1 : v;
            };
            bool same = true, exactly = true, lost = false;
            for (const Edge& e : in) {
                same &= of(e) == of(in[0]);
                exactly &= e.env.r[r] == in[0].env.r[r];
                lost |= e.env.r[r] == -2;
            }
            if (exactly)
                continue;
            if (need_at(pc, r) == dead || lost) {
                env.r[r] = -2;
                continue;
            }
            if (same) {
                env.r[r] = of(in[0]);
                continue;
            }
            T ty = T::none;
            bool mixed = false;
            for (const Edge& e : in) {
                const int v = e.env.r[r];
                const T t = v == -1 ? type_of(need_at(pc, r)) : val(v).ty == T::B ? T::I : val(v).ty;
                if (ty == T::none)
                    ty = t;
                else if (t != ty)
                    mixed = true;
            }
            if (mixed)
                ty = need_at(pc, r) == as_any ? T::A : need_at(pc, r) == as_float ? T::F : T::W;
            vals.push_back({.op = V::phi, .ty = ty, .imm = r, .block = me});
            const int phi = static_cast<int>(vals.size()) - 1;
            blocks[static_cast<std::size_t>(me)].phis.push_back(phi);
            for (const Edge& e : in) {
                cur = e.from;
                int v = e.env.r[r];
                if (v == -1)
                    v = entry(r, ty == T::F ? T::F : T::W);
                v = val(v).ty == ty ? v : ty == T::I && val(v).ty != T::B ? -1 : as(v, ty);
                if (v < 0) {
                    refuse("a register of two types where ways meet");
                    v = ki(0, T::W);
                }
                blocks[static_cast<std::size_t>(e.from)].args[e.slot].push_back(v);
            }
            cur = me;
            env.r[r] = phi;
        }
    }

    // a loop's head: a parameter for every register that the loop writes and reads again
    void enter_loop(std::uint32_t pc, const std::vector<std::uint8_t>& in, int parent)
    {
        const int pre = cur;
        LoopInfo info;
        info.parent = parent;
        info.pre = pre;
        info.depth = parent >= 0 ? loops[static_cast<std::size_t>(parent)].depth + 1 : 1;
        info.writes.assign(m_classes, 0);
        info.state = state_of(pc, env.r);
        std::vector<std::uint8_t> written(nregs, 0);
        for (std::uint32_t p = 0; p < fn->ncode; p += 1 + words_after(static_cast<Op>(fn->code[p] & 0xff)))
            if (in[p] != 0)
                if (const Effect& e = effect(p); e.def >= 0)
                    written[static_cast<std::size_t>(e.def)] = 1;
        loops.push_back(info);
        const int id = static_cast<int>(loops.size()) - 1;
        const int head = new_block(pc, id);
        loops[static_cast<std::size_t>(id)].head = head;
        head_block[pc] = head;
        blocks[static_cast<std::size_t>(head)].idom = pre;
        blocks[static_cast<std::size_t>(pre)].kind = 1;
        blocks[static_cast<std::size_t>(pre)].to[0] = head;
        at = pc;
        before = env.r;
        here = info.state;   // (a test before the loop leaves at its head)
        for (std::uint32_t r = 0; r < nregs; r++) {
            if (written[r] == 0)
                continue;
            if (need(pc, r) == dead || env.r[r] == -2) {
                env.r[r] = -2;
                continue;
            }
            T ty = type_of(need(pc, r));
            if (ty == T::A && !general.contains({pc, r})) {
                const int v = env.r[r];
                if (v >= 0) {
                    if (val(v).ty == T::H || val(v).ty == T::G)
                        ty = val(v).ty;
                } else if (parent < 0) {   // (what it holds now, as the loop is entered)
                    ty = anyw::is_int48(R[r]) ? T::H : anyw::is_float(R[r]) ? T::G : T::A;
                }
            }
            const int v = get(r, ty);
            blocks[static_cast<std::size_t>(pre)].args[0].push_back(v);
            vals.push_back({.op = V::phi, .ty = ty, .imm = r, .block = head});
            const int phi = static_cast<int>(vals.size()) - 1;
            blocks[static_cast<std::size_t>(head)].phis.push_back(phi);
            env.r[r] = phi;
        }
        for (int& m : env.mem)
            m = ++version;
        cur = head;
    }

    // to a pc, from the end of this block
    void go(int slot, std::int64_t to)
    {
        if (tracing) {   // (no block ends here)
            now().kind = 0;
            expected = static_cast<std::uint32_t>(to);
            return;
        }
        Block& b = now();
        const auto pc = static_cast<std::uint32_t>(to);
        if (inside.empty() && in_unit[pc] == 0) {
            b.to[slot] = ~state_on(pc);
            return;
        }
        if (const auto h = head_block.find(pc); inside.empty() && h != head_block.end()) {
            b.to[slot] = h->second;
            LoopInfo& l = loops[static_cast<std::size_t>(blocks[static_cast<std::size_t>(h->second)].loop)];
            l.latches.push_back(cur);
            for (const int phi : blocks[static_cast<std::size_t>(h->second)].phis) {
                const auto r = static_cast<std::uint32_t>(val(phi).imm);
                const T ty = val(phi).ty;
                int v = env.r[r];
                if (v == -1) {
                    refuse("a loop's register lost");
                    v = phi;
                }
                if (v == -2)   // (as in state_of: any value of its type)
                    v = in_xmm(ty) ? kf(0, ty) : ki(0, ty);
                const T has = val(v).ty;
                const bool other = (ty == T::H && has == T::G) || (ty == T::G && has == T::H);
                const int x = other ? -1 : as(v, ty);
                if (x < 0) {
                    if (ty == T::H || ty == T::G) {
                        general[{pc, r}] = true;
                        again = true;
                    } else {
                        refuse("a loop's register of two types");
                    }
                }
                blocks[static_cast<std::size_t>(cur)].args[slot].push_back(x < 0 ? phi : x);
            }
            return;
        }
        waiting[pc].push_back({cur, slot, env});
    }
    // this block ends: where v (an int's word, or a comparison) is not 0 to `yes`, else to `no`
    void branch(int v, std::int64_t yes, std::int64_t no)
    {
        bool turn = false;
        while (v >= 0 && val(v).op == V::cmpi && val(v).sh == EQ && constant(val(v).b) && val(val(v).b).imm == 0 && val(val(v).a).ty == T::B) {
            v = val(v).a;   // (not ...)
            turn = !turn;
        }
        if (turn)
            std::swap(yes, no);
        if (is_obj(v))
            v = ki(2, T::B);
        Block& b = now();
        if (constant(v)) {
            b.kind = 1;
            go(0, val(v).imm != 0 ? yes : no);
            return;
        }
        b.kind = 2;
        const Val x = val(v);
        if (x.op == V::cmpi || x.op == V::cmpf) {
            b.test = x.op;
            b.cond = static_cast<Cond>(x.sh);
            b.ta = x.a;
            b.tb = x.b;
        } else {
            b.ta = v;
        }
        if (tracing) {
            trace_branch(yes, no);
            return;
        }
        go(0, yes);
        go(1, no);
    }
    void leaves()   // the rest of this block is the interpreter's
    {
        now().kind = 3;
        now().left = state();
    }

    int compare(Cond c, int a, int b)
    {
        if (is_obj(a) || is_obj(b))   // (nothing that there was before is one not made)
            return ki((a == b) == (c == EQ) ? 2 : 0, T::B);
        if (constant(a) && constant(b)) {
            const std::int64_t x = val(a).imm, y = val(b).imm;
            return ki((c == EQ ? x == y : c == NE ? x != y : c == LT ? x < y : c == LE ? x <= y : c == GT ? x > y : x >= y) ? 2 : 0, T::B);
        }
        if (constant(a))
            return bin(V::cmpi, T::B, b, a, turned(c));
        return bin(V::cmpi, T::B, a, b, c);
    }
    int element(int l, int i, int kind, T ty)   // l: a list that has been tested
    {
        const int n = un(V::size, T::I, l), d = un(V::data, T::W, l);
        const int k = bin(V::idx, T::I, i, n);
        return put({.op = V::lde, .ty = ty, .sh = static_cast<std::uint8_t>(kind), .a = d, .b = k});
    }
    void changes(int m)
    {
        env.mem[static_cast<std::size_t>(m)] = ++version;
        for (int l = now().loop; l >= 0; l = loops[static_cast<std::size_t>(l)].parent)
            loops[static_cast<std::size_t>(l)].writes[static_cast<std::size_t>(m)] = 1;
    }
    void store_element(int l, int i, int v, int kind)
    {
        const int n = un(V::size, T::I, l), d = un(V::data, T::W, l);
        const int k = bin(V::idx, T::I, i, n);
        put({.op = V::ste, .sh = static_cast<std::uint8_t>(kind), .a = d, .b = k, .c = v});
        changes(m_word + kind);
    }
    void append(int l, int v, int kind)
    {
        put({.op = V::app, .sh = static_cast<std::uint8_t>(kind), .a = l, .c = v});
        changes(m_word + kind);
        changes(m_head);
    }
    // a value of a slot (a field, an item, a global) whose type is how it is read next
    T next_type(std::uint32_t next, std::uint32_t r) const { return type_of(need(next, r)) == T::I ? T::W : type_of(need(next, r)); }
    void loaded(std::uint32_t r, int v, std::uint32_t next)
    {
        set(r, v);
        if (need(next, r) == as_int && val(v).ty == T::W)
            set(r, as(v, T::I));
    }

    // the operand of a dynamic operation, as its record says: H, G, or -1
    int number(std::uint32_t r, bool floats, bool ints)
    {
        const int v = reg(r);
        if (v >= 0 && (val(v).ty == T::H || val(v).ty == T::G))
            return v;
        if (v >= 0 && constant(v))
            return as(v, T::H);
        if (floats && ints)
            return -1;
        return get(r, floats ? T::G : T::H);
    }
    int exact(int v)   // an int as a float that is it exactly: up to 2 ** 53
    {
        if (constant(v) && val(v).imm < (std::int64_t{1} << 54) && val(v).imm > -(std::int64_t{1} << 54))
            return kf(std::bit_cast<std::uint64_t>(static_cast<double>(val(v).imm >> 1)), T::F);
        un(V::exact, T::none, v);
        return un(V::i2f, T::F, v, 1);
    }
    int to_float(int v) { return val(v).ty == T::H ? (constant(v) ? kf(std::bit_cast<std::uint64_t>(static_cast<double>(val(v).imm >> 16)), T::G) : un(V::i2f, T::G, v, 16)) : v; }

    bool dynamic(std::uint32_t pc, std::uint32_t w, std::uint32_t next)
    {
        const std::uint32_t ins = fn->code[pc], a = opA(ins), b = opB(ins), n = opC(ins);
        const bool two = (ins & 0xff) == DYN2;
        const std::uint32_t c = two ? opC(ins) : b + 1;
        const std::uint8_t came = tracing ? came_now(two ? 2 : n) : opt.records ? code->came[pc] : 0;
        const auto op = static_cast<DOp>(w & 0xff);
        if (tracing)
            for (std::uint32_t k = 0; k < std::min(two ? 2u : n, 3u); k++)
                learn(k == 1 ? c : b + k, now_step().seen[k]);
        const auto pair = [&](int* x, int* y) {
            if ((came & 16) != 0)
                return false;
            const bool only = came != 0;   // (a float came: what is not marked did not come beside one)
            *x = number(b, (came & 1) != 0, (came & 2) != 0 || !only);
            if (*x < 0)
                return false;
            *y = number(c, (came & 4) != 0, (came & 8) != 0 || !only);
            return *y >= 0;
        };
        const auto ints = [&](int x, int y) { return val(x).ty == T::H && val(y).ty == T::H; };
        int x = -1, y = -1;
        const auto arith = [&](V i, V f) {
            if (!pair(&x, &y))
                return false;
            if (ints(x, y))
                set(a, bin(i, T::H, x, y, 16));
            else if (f != V::phi)
                set(a, bin(f, T::G, to_float(x), to_float(y)));
            else
                return false;
            return true;
        };
        const auto comparison = [&](Cond k) {
            if (!pair(&x, &y))
                return false;
            set(a, ints(x, y) ? compare(k, x, y) : bin(V::cmpf, T::B, to_float(x), to_float(y), k));
            return true;
        };
        switch (op) {
        case DOp::Add: case DOp::IAdd: return arith(V::add, V::fadd);
        case DOp::Sub: case DOp::ISub: return arith(V::sub, V::fsub);
        case DOp::Mul: case DOp::IMul: return arith(V::mul, V::fmul);
        case DOp::Mod: case DOp::IMod: return arith(V::mod, V::phi);
        case DOp::FloorDiv: case DOp::IFloorDiv: return arith(V::div, V::phi);
        case DOp::And: case DOp::IAnd: return arith(V::and_, V::phi);
        case DOp::Or: case DOp::IOr: return arith(V::or_, V::phi);
        case DOp::Xor: case DOp::IXor: return arith(V::xor_, V::phi);
        case DOp::LShift: case DOp::ILShift: return arith(V::shl, V::phi);
        case DOp::RShift: case DOp::IRShift: return arith(V::shr, V::phi);
        case DOp::TrueDiv: case DOp::ITrueDiv:
            if (!pair(&x, &y))
                return false;
            x = to_float(x), y = to_float(y);
            un(V::fnotzero, T::none, y);
            set(a, bin(V::fdiv, T::G, x, y));
            return true;
        case DOp::Eq: return comparison(EQ);
        case DOp::Ne: return comparison(NE);
        case DOp::Lt: return comparison(LT);
        case DOp::Le: return comparison(LE);
        case DOp::Gt: return comparison(GT);
        case DOp::Ge: return comparison(GE);
        case DOp::Neg:
            if (x = reg(b); x < 0 || (val(x).ty != T::H && val(x).ty != T::G))
                return false;
            set(a, val(x).ty == T::H ? un(V::neg, T::H, x, 16) : un(V::fneg, T::G, x));
            return true;
        case DOp::Int:
            if (x = reg(b); x < 0 || val(x).ty != T::H)
                return false;
            set(a, as(x, T::I));
            return true;
        case DOp::Truth:
            if (x = reg(b); x < 0 || val(x).ty != T::H)
                return false;
            set(a, compare(NE, x, ki(0, T::H)));
            return true;
        case DOp::Len:
            set(a, un(V::size, T::I, un(V::ltype, T::W, get(b, T::A))));
            return true;
        case DOp::GetItem: {
            const int l = un(V::ltype, T::W, get(b, T::A));
            const int i = as(get(c, T::H), T::I);
            set(a, element(l, i, 0, need(next, a) == as_any ? T::A : T::W));
            return true;
        }
        case DOp::SetItem: {
            if (two)
                return false;
            const int l = un(V::ltype, T::W, get(b, T::A));
            const int i = as(get(c, T::H), T::I);
            store_element(l, i, as(reg(b + 2) >= 0 ? reg(b + 2) : get(b + 2, T::A), T::A), 0);
            set(a, ki(0, T::W));
            return true;
        }
        case DOp::GetAttr: return attribute(pc, a, b, c, true, next);
        case DOp::SetAttr: return attribute(pc, a, b, c, false, next);
        case DOp::CallMethod:
            if (two)
                return false;
            if (n != 2 || const_name(im, w >> 8) != "append")
                return method(pc, a, b, n, next);
            append(un(V::ltype, T::W, get(b, T::A)), as(reg(c) >= 0 ? reg(c) : get(c, T::A), T::A), 0);
            set(a, ki(0, T::W));
            return true;
        case DOp::Builtin: {
            const std::string_view name = const_name(im, w >> 8);
            if (name == "unbound") {
                set(a, ki(UNBOUND, T::W));
                return true;
            }
            if (name == "bound") {
                x = reg(b);
                if (x < 0 || (val(x).ty != T::H && val(x).ty != T::G))
                    un(V::ne4, T::none, x = get(b, T::A));
                set(a, x);
                return true;
            }
            if (name == "method_there" && !two) {   // (the cell holds the class whose objects have it)
                const auto it = code->cell_at.find(pc);
                if (it == code->cell_at.end() || place_of(it->second) == 0 || (place_of(it->second) & other_way) != 0)
                    return false;
                const int o = of_class(get(b, T::A), reinterpret_cast<const void*>(place_of(it->second) & 0xffffffffffff));
                if (o < 0)
                    return false;
                set(a, o);
                return true;
            }
            if (name == "index_of" && !two && n == 1) {
                set(a, get(b, T::H));
                return true;
            }
            return false;
        }
        default: return false;
        }
    }

    // one instruction; false: the unit leaves here (nothing of it has been done)
    bool instruction(std::uint32_t pc)
    {
        const std::uint32_t ins = fn->code[pc], a = opA(ins), b = opB(ins), c = opC(ins);
        const auto op = static_cast<Op>(ins & 0xff);
        const std::uint32_t next = pc + 1 + words_after(op), w = next > pc + 1 ? fn->code[pc + 1] : 0;
        const auto ints = [&](V o) { const int x = get(b, T::I), y = get(c, T::I); set(a, bin(o, T::I, x, y, 1)); return true; };
        const auto floats = [&](V o) { const int x = get(b, T::F), y = get(c, T::F); set(a, bin(o, T::F, x, y)); return true; };
        const auto icmp = [&](Cond k) { const int x = get(b, T::I), y = get(c, T::I); set(a, compare(k, x, y)); return true; };
        const auto fcmp = [&](Cond k) { const int x = get(b, T::F), y = get(c, T::F); set(a, bin(V::cmpf, T::B, x, y, k)); return true; };
        const auto jumped = std::int64_t{next} + static_cast<std::int32_t>(w);
        const auto ijump = [&](Cond k) { const int x = get(a, T::I), y = get(b, T::I); branch(compare(k, x, y), next, jumped); return true; };
        const auto fjump = [&](Cond k) { const int x = get(a, T::F), y = get(b, T::F); branch(bin(V::cmpf, T::B, x, y, k), next, jumped); return true; };
        const auto list = [&](std::uint32_t r) { return un(V::nn, T::W, get(r, T::W)); };
        if (tracing && trace_only(pc, op, next, w))
            return !lost;
        switch (op) {
        case NOP: return true;
        case MOV:
            if (reg(b) == -1)
                set(a, entry(base + b, type_of(need(next, a)) == T::I ? T::W : type_of(need(next, a))));
            else
                set(a, reg(b));
            return true;
        case LOADK: {
            const Word k = im->consts[opBx(ins)];
            const std::uint8_t how = need(next, a);
            if (how == as_float)
                set(a, kf(k.u, T::F));
            else if (how == as_int && (k.i & 1) == 0)
                set(a, ki(k.i, T::I));
            else if (how == as_any && anyw::is_int48(k))
                set(a, ki(static_cast<std::int64_t>(k.u << 16), T::H));
            else if (how == as_any && anyw::is_float(k))
                set(a, kf(k.u - anyw::float_offset, T::G));
            else   // (a reference perhaps, which the collector may move: read again at each entry)
                set(a, first({.op = V::ldk, .ty = T::W, .imm = static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(&im->consts[opBx(ins)]))}));
            return true;
        }
        case LOADI: set(a, ki(wi(opsBx(ins)).i, T::I)); return true;
        case LOADB: set(a, ki(wi(b).i, T::B)); return true;
        case LOADNIL: set(a, ki(0, T::W)); return true;
        case GETG: loaded(a, put({.op = V::ldg, .ty = next_type(next, a), .imm = static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(im->globals[opBx(ins)]))}), next); return true;
        case SETG: {
            const int v = reg(a) >= 0 && val(reg(a)).ty == T::F ? reg(a) : get(a, T::W);
            put({.op = V::stg, .c = v, .imm = static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(im->globals[opBx(ins)]))});
            changes(m_global);
            return true;
        }
        case ADDI: return ints(V::add);
        case SUBI: return ints(V::sub);
        case MULI: return ints(V::mul);
        case FDIVI: return ints(V::div);
        case MODI: return ints(V::mod);
        case BAND: return ints(V::and_);
        case BOR: return ints(V::or_);
        case BXOR: return ints(V::xor_);
        case SHL: return ints(V::shl);
        case SHR: return ints(V::shr);
        case NEGI: set(a, un(V::neg, T::I, get(b, T::I), 1)); return true;
        case ABSI: set(a, un(V::abs, T::I, get(b, T::I), 1)); return true;
        case INVI: set(a, bin(V::xor_, T::I, get(b, T::I), ki(-2, T::I), 1)); return true;
        case ADDF: return floats(V::fadd);
        case SUBF: return floats(V::fsub);
        case MULF: return floats(V::fmul);
        case DIVF: un(V::fnotzero, T::none, get(c, T::F)); return floats(V::fdiv);
        case NEGF: set(a, un(V::fneg, T::F, get(b, T::F))); return true;
        case ABSF: set(a, un(V::fabs, T::F, get(b, T::F))); return true;
        case F2I: set(a, un(V::f2i, T::I, get(b, T::F))); return true;
        case I2F: {
            const int x = get(b, T::I);
            set(a, constant(x) ? kf(std::bit_cast<std::uint64_t>(static_cast<double>(val(x).imm >> 1)), T::F) : un(V::i2f, T::F, x, 1));
            return true;
        }
        case DIVI: {
            const int x = exact(get(b, T::I)), y = exact(get(c, T::I));
            un(V::fnotzero, T::none, y);
            set(a, bin(V::fdiv, T::F, x, y));
            return true;
        }
        case CMPIF: {
            const bool turn = (w & 8) != 0;   // (the float is on the left)
            const int i = exact(get(turn ? c : b, T::I)), f = get(turn ? b : c, T::F);
            static constexpr Cond is[] = {EQ, NE, LT, LE, GT, GE};
            set(a, bin(V::cmpf, T::B, turn ? f : i, turn ? i : f, is[w & 7]));
            return true;
        }
        case EQI: return icmp(EQ);
        case NEI: return icmp(NE);
        case LTI: return icmp(LT);
        case LEI: return icmp(LE);
        case GTI: return icmp(GT);
        case GEI: return icmp(GE);
        case EQF: return fcmp(EQ);
        case NEF: return fcmp(NE);
        case LTF: return fcmp(LT);
        case LEF: return fcmp(LE);
        case GTF: return fcmp(GT);
        case GEF: return fcmp(GE);
        case TRUTH: {
            const TypeTag t = im->types[w].tag;
            if (t != T_INT && t != T_BOOL)
                return false;
            set(a, compare(NE, get(b, T::I), ki(0, T::I)));
            return true;
        }
        case NOT: {
            const int v = reg(b);
            if (v >= 0 && in_xmm(val(v).ty))
                return false;
            set(a, compare(EQ, get(b, T::W), ki(0, T::W)));
            return true;
        }
        case IS: {
            const int y = get(c, T::W);
            if (!constant(y) || val(y).imm != 0)
                return false;
            set(a, compare(EQ, get(b, T::W), ki(0, T::W)));
            return true;
        }
        case JT: branch(get(a, T::W), std::int64_t{next} + opsBx(ins), next); return true;
        case JF: branch(get(a, T::W), next, std::int64_t{next} + opsBx(ins)); return true;
        case JMP: case LOOP: {
            const std::int64_t to = std::int64_t{next} + opsBx(ins);
            if (to <= static_cast<std::int64_t>(pc))
                put({.op = V::stop});
            now().kind = 1;
            go(0, to);
            return true;
        }
        case RET: case RET0: {
            if (inside.empty())
                return false;
            const std::uint8_t kind = fn->rtype != 0 ? kind_of(fn->rtype - 1) : std::uint8_t{word};
            int v = -1;
            if (op == RET0)
                v = ki(0, T::W);
            else if (kind == as_float)
                v = get(a, T::F);
            else if (kind == as_int && !(reg(a) >= 0 && val(reg(a)).ty == T::B))
                v = get(a, T::I);
            else
                v = reg(a) >= 0 ? reg(a) : entry(base + a, kind == as_any ? T::A : T::W);
            // (made an Any for dynamic code; one that does not fit leaves here, and the interpreter returns it)
            if (inside.back().mode != M_NEXT)
                switch (boxes_of(fn)) {
                case box_int_: v = as(v, T::H); break;
                case box_float_: v = as(v, T::G); break;
                case box_bool_: v = un(V::boxb, T::A, v); break;
                default: break;
                }
            if (v < 0)
                return false;
            if (tracing) {
                trace_return(v);
                return true;
            }
            returned.push_back({cur, 0, env});
            results.push_back(v);
            now().kind = 1;
            return true;
        }
        case CALL: {
            const Func* const f = im->funcrefs[w];
            return take_in(f, a, a, next, M_NEXT);
        }
        case JFEQI: return ijump(EQ);
        case JFNEI: return ijump(NE);
        case JFLTI: return ijump(LT);
        case JFLEI: return ijump(LE);
        case JFGTI: return ijump(GT);
        case JFGEI: return ijump(GE);
        case JFEQF: return fjump(EQ);
        case JFNEF: return fjump(NE);
        case JFLTF: return fjump(LT);
        case JFLEF: return fjump(LE);
        case JFGTF: return fjump(GT);
        case JFGEF: return fjump(GE);
        case FORLT: case FORGT: {
            const int i = get(a, T::I), end = get(b, T::I), by = get(c, T::I);
            put({.op = V::stop});
            const int v = bin(V::add, T::I, i, by, 1);
            set(a, v);
            branch(compare(op == FORLT ? LT : GT, v, end), jumped, next);
            return true;
        }
        case GETF: {
            const std::uint32_t from = tracing ? field_place(b) : fields_at(fn, b);
            if (from == 0)
                return false;
            const int o = list(b);
            if (is_obj(o)) {
                loaded(a, fields_now(o)[c], next);
                return true;
            }
            loaded(a, put({.op = V::ldf, .ty = next_type(next, a), .a = o, .imm = from + c * 8}), next);
            return true;
        }
        case SETF: {
            const std::uint32_t from = tracing ? field_place(a) : fields_at(fn, a);
            if (from == 0)
                return false;
            const int o = list(a);
            if (is_obj(o)) {
                const VClass* const k = reinterpret_cast<const VClass*>(static_cast<std::uintptr_t>(val(o).imm));
                const T ty = field_type(k, b);
                const int x = reg(c) >= 0 && ty != T::F ? reg(c) : get(c, ty == T::I ? T::W : ty);   // (as it is: its own type)
                fields_now(o)[b] = x;
                return true;
            }
            const int v = reg(c) >= 0 && val(reg(c)).ty == T::F ? reg(c) : get(c, T::W);
            put({.op = V::stf, .a = o, .c = v, .imm = from + b * 8});
            changes(m_field + static_cast<int>((from + b * 8) / 8));
            stored(o, v, from + b * 8);
            return true;
        }
#if !SNAKEHEAD_VM_BORDER
        case LGET:
#endif
        case LGETI: case LGETR: {
            const int l = list(b), i = get(c, T::I);
            loaded(a, element(l, i, 0, op == LGET && need(next, a) == as_any ? T::A : T::W), next);
            return true;
        }
        case LGETF: { const int l = list(b), i = get(c, T::I); set(a, element(l, i, 1, T::F)); return true; }
        case LGETB: { const int l = list(b), i = get(c, T::I); set(a, element(l, i, 2, T::B)); return true; }
        case LSETI: case LSETR: { const int l = list(a), i = get(b, T::I); store_element(l, i, get(c, T::W), 0); return true; }
#if !SNAKEHEAD_VM_BORDER   // (of Anys: not while typed code holds a copy of it)
        case LSET: { const int l = un(V::ltype, T::W, get(a, T::W)), i = get(b, T::I); store_element(l, i, get(c, T::W), 0); return true; }
        case LAPPEND: { const int l = un(V::ltype, T::W, get(a, T::W)); append(l, get(b, T::W), 0); return true; }
#endif
        case LSETF: { const int l = list(a), i = get(b, T::I); store_element(l, i, get(c, T::F), 1); return true; }
        case LSETB: { const int l = list(a), i = get(b, T::I); store_element(l, i, get(c, T::I), 2); return true; }
        case LAPPENDI: case LAPPENDR: { const int l = list(a); append(l, get(b, T::W), 0); return true; }
        case LAPPENDF: { const int l = list(a); append(l, get(b, T::F), 1); return true; }
        case LAPPENDB: { const int l = list(a); append(l, get(b, T::I), 2); return true; }
        case LLEN: set(a, un(V::size, T::I, list(b))); return true;
        case NOTNONE: case CHECK: un(V::notzero, T::none, get(a, T::W)); return true;
        case CALLN:
            if (!is_sqrt(im, w))
                return false;
            set(a, un(V::fsqrt, T::F, get(a, T::F)));   // (its test: not negative, no nan)
            return true;
        case BOX:
            switch (im->types[w].tag) {
            case T_INT: set(a, as(get(b, T::I), T::H)); return true;
            case T_FLOAT: set(a, as(get(b, T::F), T::G)); return true;
            case T_BOOL: set(a, un(V::boxb, T::A, get(b, T::I))); return true;
            default: return false;
            }
        case UNBOX: case DYNTO: {
            const TypeTag tag = op == UNBOX && (c & 1) != 0 ? T_CLASS : im->types[w].tag;
            if (tag == T_INT) {
                set(a, as(get(b, T::H), T::I));
                return true;
            }
            if (tag == T_FLOAT) {
                const int v = reg(b);
                if (op == DYNTO && v >= 0 && val(v).ty == T::H)
                    set(a, as(to_float(v), T::F));
                else if (v >= 0 && val(v).ty == T::H)
                    return false;
                else
                    set(a, as(get(b, T::G), T::F));
                return true;
            }
            if (op == UNBOX && sure_list(w, (c & 1) != 0)) {
                set(a, un(V::ltype, T::W, get(b, T::A)));
                return true;
            }
            return false;
        }
        case ANYIS: {   // (what the compiler writes a typed copy of a loop for: taken to be so)
            if ((c & 1) != 0)
                return false;
            const TypeTag tag = im->types[w].tag;
            const int v = reg(b);
            const T ty = v >= 0 ? val(v).ty : T::A;
            if (tag == T_INT || tag == T_FLOAT) {
                const T want = tag == T_INT ? T::H : T::G;
                if (ty == T::H || ty == T::G) {
                    set(a, ki(ty == want ? 2 : 0, T::B));
                    return true;
                }
                get(b, want);
                set(a, ki(2, T::B));
                return true;
            }
            if (sure_list(w, false) && ty != T::H && ty != T::G) {
                un(V::ltype, T::W, get(b, T::A));
                set(a, ki(2, T::B));
                return true;
            }
            return false;
        }
        case DYN: case QDYN: case DYN2: return dynamic(pc, op == QDYN ? im->qslots[w]->w : w, next);
        default: return false;
        }
    }
    std::vector<Edge> returned;    // the ways out of the function taken in, and what each returns
    std::vector<int> results;

    // what a function is, and whether it can be a part of a unit: short, no loop, no handler, no generator
    Info* know(const Func* f)
    {
        std::unique_ptr<Info>& i = infos[f];
        if (i)
            return i.get();
        i = std::make_unique<Info>();
        const bool small = f->ncode <= 150 && f->nregs <= 64 && f->handlers.size() == 0;
        if (f->ncode == 0 || (!tracing && !small))
            return i.get();
        i->starts.assign(f->ncode + 1, 0);
        for (std::uint32_t pc = 0; pc < f->ncode; pc += 1 + words_after(static_cast<Op>(f->code[pc] & 0xff)))
            if (const auto op = static_cast<Op>(f->code[pc] & 0xff); op == GEN || op == YIELD)
                return i.get();
        const Func* const was_fn = fn;
        const Image* const was_im = im;
        Info* const was_info = info;
        const std::uint32_t was_n = nregs;
        fn = f, im = f->image, info = i.get(), nregs = f->nregs;
        bool good = needs();
        i->plain = good;
        good &= small;
        for (std::uint32_t pc = 0; pc < f->ncode && good; pc += 1 + words_after(static_cast<Op>(f->code[pc] & 0xff)))
            if (const Effect& e = effect(pc); e.jump >= 0) {
                good = e.jump > static_cast<std::int64_t>(pc) && e.jump < static_cast<std::int64_t>(f->ncode);
                if (good)
                    i->starts[static_cast<std::size_t>(e.jump)] = i->starts[pc + 1 + words_after(static_cast<Op>(f->code[pc] & 0xff))] = 1;
            }
        i->fit = good;
        fn = was_fn, im = was_im, info = was_info, nregs = was_n;
        return i.get();
    }

    // A call of f, its arguments (and the callee's registers) from `at_` on, the result into `ret`: f's code here in its place.
    // An exit in it makes the frames. false: it stays a call
    bool take_in(const Func* f, std::uint32_t at_, std::uint32_t ret, std::uint32_t next, ResumeMode mode)
    {
        if (tracing)
            return trace_call(f, at_, ret, next, mode);
        if (!opt.inlines || f == nullptr || inside.size() >= 4)
            return false;
        if (f->jit == nullptr) {
            not_yet = true;
            return false;
        }
        if (f == loop->fn || std::any_of(inside.begin(), inside.end(), [&](const Inlined& i) { return i.fn == f; }))
            return false;
        Info* const known_ = know(f);
        if (!known_->fit || base + at_ + f->nregs > width() || taken_in + f->ncode > 600)
            return false;
        const std::uint8_t boxes = mode == M_NEXT ? std::uint8_t{box_same} : boxes_of(f);
        if (boxes == box_asked)
            return false;
        taken_in += f->ncode;
        assumes.push_back(f);

        const Func* const was_fn = fn;
        const Image* const was_im = im;
        const FnCode* const was_code = code;
        Info* const was_info = info;
        const std::uint32_t was_n = nregs, was_base = base;
        auto was_waiting = std::move(waiting);
        auto was_returned = std::move(returned);
        auto was_results = std::move(results);
        waiting.clear();
        returned.clear();
        results.clear();
        const int in = now().loop;

        inside.push_back({f, base + at_, static_cast<std::uint16_t>(ret), mode, next});
        outer.push_back(info);
        fn = f, im = f->image, code = f->jit, info = known_, nregs = f->nregs, base += at_;
        top = std::max(top, base + nregs);
        deepest = std::max(deepest, static_cast<std::uint32_t>(inside.size()));
        for (std::uint32_t k = f->nparams; k < nregs; k++)
            set(k, ki(0, T::W));
        bool open = true;
        for (std::uint32_t pc = 0; pc < fn->ncode && why.empty(); pc += 1 + words_after(static_cast<Op>(fn->code[pc] & 0xff))) {
            if (info->starts[pc] != 0) {
                if (open) {
                    now().kind = 1;
                    waiting[pc].push_back({cur, 0, env});
                }
                const auto ways_in = waiting.find(pc);
                open = ways_in != waiting.end();
                if (open) {
                    cur = new_block(pc, in);
                    here = -1;
                    at = pc;
                    join(pc, ways_in->second);
                }
            }
            if (!open)
                continue;
            at = pc;
            before = env.r;
            here = -1;
            if (!instruction(pc)) {
                env.r = before;
                leaves();
            }
            if (now().kind != 0)
                open = false;
        }
        inside.pop_back();
        outer.pop_back();
        fn = was_fn, im = was_im, code = was_code, info = was_info, nregs = was_n, base = was_base;
        std::vector<Edge> ends = std::move(returned);
        const std::vector<int> values = std::move(results);
        waiting = std::move(was_waiting);
        returned = std::move(was_returned);
        results = std::move(was_results);
        here = -1;
        at = next;
        if (ends.empty())   // (it never returns here: this way ends)
            return true;
        for (std::size_t k = 0; k < ends.size(); k++) {
            std::vector<int>& r = ends[k].env.r;
            for (std::size_t x = base + at_; x < r.size(); x++)
                r[x] = -2;
            r[base + ret] = values[k];
        }
        if (ends.size() == 1) {   // (this block goes on)
            cur = ends[0].from;
            now().kind = 0;
            env = std::move(ends[0].env);
        } else {
            cur = new_block(next, in);
            join(next, ends);
        }
        return true;
    }

    // an object of the one class that a cell has met, tested
    int of_class(int v, const void* cls)
    {
        if (is_obj(v))
            return val(v).imm + static_cast<std::int64_t>(offsetof(VClass, gctype)) == static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(cls)) ? v : -1;
        if (tracing)
            class_fork(v, cls);
        assumes.push_back(cls);
        return put({.op = V::cls, .ty = T::W, .a = v, .imm = static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(cls))});
    }
    bool attribute(std::uint32_t pc, std::uint32_t a, std::uint32_t b, std::uint32_t c, bool get_, std::uint32_t next)
    {
        const auto it = code->cell_at.find(pc);
        if (it == code->cell_at.end() || place_of(it->second) == 0)
            return false;
        const std::uint64_t place = place_of(it->second);
        const std::uint64_t cls = place & 0xffffffffffff & ~other_way;
        const auto what = static_cast<std::uint32_t>(place >> 48);
        std::int64_t ofs = std::int64_t{what} * 8;
        std::uint32_t how = box_same - 1;
        std::int64_t set_at = -1;
        if ((place & other_way) != 0) {
            // (the class's record: its type is a field of it)
            const auto* const k = reinterpret_cast<const VClass*>(cls - offsetof(VClass, gctype));
            ofs = static_cast<std::int64_t>(k->field_offset) + (what & 255) * 8;
            how = what >> how_shift & 3;
            if ((what & recorded) != 0)
                set_at = static_cast<std::int64_t>(k->field_offset) + static_cast<std::int64_t>(k->set_slot) * 8;
        }
        if (ofs / 8 >= 256 || set_at / 8 >= 256)
            return false;
        const int o = of_class(get(b, T::A), reinterpret_cast<const void*>(cls));
        if (o < 0)
            return false;
        if (is_obj(o)) {   // (as below, of a field's value)
            const auto* const k = reinterpret_cast<const VClass*>(static_cast<std::uintptr_t>(val(o).imm));
            const auto i = static_cast<std::size_t>((ofs - static_cast<std::int64_t>(k->field_offset)) / 8);
            if (set_at >= 0)
                return false;
            if (get_) {
                const int v = fields_now(o)[i];
                set(a, how == box_int_ - 1 ? as(as(v, T::I), T::H) : how == box_float_ - 1 ? as(as(v, T::F), T::G) : how == box_bool_ - 1 ? un(V::boxb, T::A, v) : v);
                return reg(a) >= 0;
            }
            const int v = how == box_int_ - 1 ? as(get(c, T::H), T::I) : how == box_float_ - 1 ? as(get(c, T::G), T::F) : how != box_same - 1 ? -1 : reg(c) >= 0 ? reg(c) : get(c, T::A);
            if (v < 0)
                return false;
            fields_now(o)[i] = v;
            set(a, ki(0, T::W));
            return true;
        }
        if (set_at >= 0)
            put({.op = V::hasbit, .a = put({.op = V::ldf, .ty = T::W, .a = o, .imm = set_at}), .imm = std::int64_t{1} << ((what & 63) + 1)});
        if (get_) {
            const int v = put({.op = V::ldf, .ty = how == box_float_ - 1 ? T::F : how == box_same - 1 && need(next, a) == as_any ? T::A : T::W, .a = o, .imm = ofs});
            set(a, how == box_int_ - 1 ? as(as(v, T::I), T::H) : how == box_float_ - 1 ? as(v, T::G) : how == box_bool_ - 1 ? un(V::boxb, T::A, v) : v);
            return true;
        }
        int v = -1;
        if (how == box_int_ - 1)
            v = as(get(c, T::H), T::I);
        else if (how == box_float_ - 1)
            v = as(get(c, T::G), T::F);
        else if (how == box_same - 1)
            v = get(c, T::A);
        else
            return false;
        put({.op = V::stf, .a = o, .c = v, .imm = ofs});
        changes(m_field + static_cast<int>(ofs / 8));
        stored(o, v, ofs);
        set(a, ki(0, T::W));
        return true;
    }
    // o.m(args) of the one class, and so the one function, that the cell has met
    bool method(std::uint32_t pc, std::uint32_t a, std::uint32_t b, std::uint32_t n, std::uint32_t next)
    {
        const auto it = code->call_at.find(pc);
        if (it == code->call_at.end())
            return false;
        const Target* to = it->second->target[0];
        if (tracing)
            for (const Target* const t : it->second->target)
                if ((reinterpret_cast<std::uintptr_t>(t->cls) & ~converts) == now_step().seen[0])
                    to = t;
        const auto cls = reinterpret_cast<std::uintptr_t>(to->cls) & ~converts;
        if (cls == 0 || (tracing ? cls != now_step().seen[0] : it->second->target[1]->cls != nullptr) || cls == reinterpret_cast<std::uintptr_t>(&fn_class_gctype()))
            return false;
        const Func* const f = static_cast<const Func*>(to->callee);
        if (f->nparams != n || f->jit == nullptr || (tracing ? !know(f)->plain : !know(f)->fit))
            return false;
        const bool convert = (reinterpret_cast<std::uintptr_t>(to->cls) & converts) != 0;
        for (std::uint32_t k = 1; k < n && convert; k++)
            if (k < f->ptypes.size() && f->ptypes[k] != 0)
                if (const TypeDesc& t = f->image->types[f->ptypes[k] - 1]; t.tag != T_INT && t.tag != T_FLOAT && !t.any_value())
                    return false;
        const int self = of_class(get(b, T::A), reinterpret_cast<const void*>(cls));
        if (self < 0)
            return false;
        set(b, self);
        for (std::uint32_t k = 1; k < n && convert; k++)
            if (const std::uint8_t how = parameter(f, k); how == as_int) {
                set(b + k, as(get(b + k, T::H), T::I));
            } else if (how == as_float) {
                const int v = reg(b + k);
                set(b + k, as(v >= 0 && val(v).ty == T::H ? to_float(v) : get(b + k, T::G), T::F));
            }
        return take_in(f, b, a, next, static_cast<ResumeMode>(to->mode >> 16));
    }

    bool sure_list(std::uint32_t what, bool cls) const
    {
        const TypeDesc* const d = cls ? nullptr : &im->types[what];
        return d != nullptr && d->tag == T_LIST && im->types[d->a].any_value();
    }

    bool translate()
    {
        vals.clear();
        blocks.clear();
        states.clear();
        loops.clear();
        waiting.clear();
        head_block.clear();
        entries.clear();
        known.clear();
        again = false;
        env.r.assign(width(), -1);
        taken_in = 0;
        top = nregs;
        deepest = 0;
        assumes.clear();
        env.mem.assign(m_classes, 0);
        const std::uint32_t head = loop->pc;
        cur = new_block(head, -1);
        at = head;
        before = env.r;
        here = -1;
        bool open = true;   // the block is not at its end
        for (std::uint32_t pc = head; pc < fn->ncode && why.empty() && !again; pc += 1 + words_after(static_cast<Op>(fn->code[pc] & 0xff))) {
            if (in_unit[pc] == 0) {
                if (open) {
                    now().kind = 1;
                    go(0, pc);
                    open = false;
                }
                continue;
            }
            if (info->starts[pc] != 0) {
                int in_loop = -1;   // the innermost loop around
                for (std::size_t l = 0; l < loops.size(); l++)
                    if (const std::uint32_t h = blocks[static_cast<std::size_t>(loops[l].head)].pc; body[h][pc] != 0 && (in_loop < 0 || loops[l].depth > loops[static_cast<std::size_t>(in_loop)].depth))
                        in_loop = static_cast<int>(l);
                if (pc != head) {
                    if (open) {
                        now().kind = 1;
                        waiting[pc].push_back({cur, 0, env});
                    }
                    const auto in = waiting.find(pc);
                    open = in != waiting.end();
                    if (!open)   // (nothing comes here)
                        continue;
                    cur = new_block(pc, in_loop);
                    here = -1;
                    at = pc;
                    join(pc, in->second);
                    before = env.r;
                }
                if (body.contains(pc))
                    enter_loop(pc, body[pc], pc == head ? -1 : in_loop);
            } else if (!open) {
                continue;
            }
            at = pc;
            before = env.r;
            here = -1;
            if (!instruction(pc)) {
                env.r = before;
                leaves();
            }
            if (now().kind != 0)
                open = false;
        }
        if (again || !why.empty())
            return why.empty();
        if (loops.empty() || loops[0].latches.empty())
            never = !not_yet;
        if (loops.empty() || loops[0].latches.empty())
            return refuse(std::string("no way round: ") + op_name(static_cast<Op>(fn->code[at] & 0xff)));
        return true;
    }

    // -- the passes ------------------------------------------------------------------------------------

    bool in_loop(int block, int l) const
    {
        for (int k = blocks[static_cast<std::size_t>(block)].loop; k >= 0; k = loops[static_cast<std::size_t>(k)].parent)
            if (k == l)
                return true;
        return false;
    }
    // what a loop computes anew each round, though nothing in it changes: before the loop. A test goes too where every round makes
    // it: it leaves at the loop's head then. A load goes with the test of what it reads
    void hoist()
    {
        for (std::size_t bi = 1; bi < blocks.size(); bi++) {
            std::vector<int> stay;
            for (const int id : std::vector<int>(blocks[bi].ins)) {
                Val& v = val(id);
                int to = -1;
                for (int l = blocks[bi].loop; l >= 0; l = loops[static_cast<std::size_t>(l)].parent) {
                    const LoopInfo& info = loops[static_cast<std::size_t>(l)];
                    bool can = pure(v.op);
                    for (const int x : {v.a, v.b, v.c})
                        can &= x < 0 || !in_loop(val(x).block, l);
                    const int m = reads(v);
                    if (m >= 0 && info.writes[static_cast<std::size_t>(m)] != 0)
                        can = false;
                    if (m >= 0 || may_leave(v.op))
                        for (const int latch : info.latches)
                            can &= dominates(static_cast<int>(bi), latch);
                    if (!can)
                        break;
                    to = l;
                }
                if (to < 0) {
                    stay.push_back(id);
                    continue;
                }
                const LoopInfo& info = loops[static_cast<std::size_t>(to)];
                v.block = info.pre;
                if (v.state >= 0)
                    v.state = info.state;
                blocks[static_cast<std::size_t>(info.pre)].ins.push_back(id);
            }
            blocks[bi].ins = std::move(stay);
        }
    }
    // (a test counts as used: what fails there may raise; arithmetic whose result nobody reads does not)
    static bool root(V op) { return is_test(op) || op == V::ste || op == V::stf || op == V::stg || op == V::div || op == V::mod || op == V::shl || op == V::shr || op == V::fsqrt || op == V::stvm || op == V::help; }
    void sweep()
    {
        std::vector<std::uint8_t> live(vals.size(), 0);
        std::vector<int> work;
        const auto mark = [&](int v) {
            if (v >= 0 && live[static_cast<std::size_t>(v)] == 0) {
                live[static_cast<std::size_t>(v)] = 1;
                work.push_back(v);
            }
        };
        std::vector<std::uint8_t> state_live(states.size(), 0);
        const auto mark_state = [&](int s) {
            if (s >= 0 && state_live[static_cast<std::size_t>(s)] == 0) {
                state_live[static_cast<std::size_t>(s)] = 1;
                for (const auto& [r, v] : states[static_cast<std::size_t>(s)].regs)
                    mark(v);
                for (const Kept& o : states[static_cast<std::size_t>(s)].objects)
                    for (const int v : o.fields)
                        mark(v);
            }
        };
        std::vector<std::vector<std::pair<int, int>>> args(vals.size());   // a phi's, by the block and the slot
        for (std::size_t b = 0; b < blocks.size(); b++) {
            const Block& x = blocks[b];
            for (const int v : x.ins)
                if (root(val(v).op))
                    mark(v);
            mark(x.ta);
            mark(x.tb);
            mark_state(x.left);
            for (int s = 0; s < 2; s++) {
                if (x.kind == 0 || s >= x.kind || x.kind == 3)
                    continue;
                if (x.to[s] < 0)
                    mark_state(~x.to[s]);
                else
                    for (std::size_t k = 0; k < x.args[s].size(); k++)
                        args[static_cast<std::size_t>(blocks[static_cast<std::size_t>(x.to[s])].phis[k])].push_back({x.args[s][k], 0});
            }
        }
        while (!work.empty()) {
            const int v = work.back();
            work.pop_back();
            mark(val(v).a);
            mark(val(v).b);
            mark(val(v).c);
            if (may_leave(val(v).op) || val(v).op == V::help)
                mark_state(val(v).state);
            for (const auto& [x, s] : args[static_cast<std::size_t>(v)])
                mark(x);
        }
        for (Block& b : blocks) {
            std::erase_if(b.ins, [&](int v) { return live[static_cast<std::size_t>(v)] == 0; });
            for (int s = 0; s < 2 && b.kind != 3; s++)
                if (b.to[s] >= 0 && s < b.kind) {
                    const std::vector<int>& phis = blocks[static_cast<std::size_t>(b.to[s])].phis;
                    std::vector<int> keep;
                    for (std::size_t k = 0; k < phis.size(); k++)
                        if (live[static_cast<std::size_t>(phis[k])] != 0)
                            keep.push_back(b.args[s][k]);
                    b.args[s] = std::move(keep);
                }
        }
        for (Block& b : blocks)
            std::erase_if(b.phis, [&](int v) { return live[static_cast<std::size_t>(v)] == 0; });
    }

    // a test's result is what it tested: the same bits, in the same register
    int same_bits(int v) const
    {
        while (v >= 0) {
            const Val& x = val(v);
            if (x.op != V::small && x.op != V::nn && x.op != V::ltype && x.op != V::cls && x.op != V::fmov && !(x.op == V::idx && !(constant(x.a) && val(x.a).imm < 0)))
                break;
            v = x.a;
        }
        return v;
    }
    void resolve()
    {
        for (Val& v : vals)
            for (int* x : {&v.a, &v.b, &v.c})
                *x = same_bits(*x);
        for (State& s : states) {
            for (auto& [r, v] : s.regs)
                if (val(v).op != V::fmov)   // (a float as an Any, or not: how it is written back)
                    v = same_bits(v);
            for (Kept& o : s.objects)
                for (int& v : o.fields)
                    if (val(v).op != V::fmov)
                        v = same_bits(v);
        }
        for (Block& b : blocks) {
            b.ta = same_bits(b.ta);
            b.tb = same_bits(b.tb);
            for (std::vector<int>& as : b.args)
                for (int& x : as)
                    x = same_bits(x);
        }
    }

    // the unit's bytecode: its loops and where blocks begin
    bool shape()
    {
        const std::uint32_t head = loop->pc;
        in_unit = loop_of(head);
        std::vector<std::uint8_t>& starts = info->starts;
        starts.assign(fn->ncode + 1, 0);
        starts[head] = 1;
        for (std::uint32_t pc = 0; pc < fn->ncode; pc += 1 + words_after(static_cast<Op>(fn->code[pc] & 0xff))) {
            const Effect& e = effect(pc);
            if (e.jump < 0)
                continue;
            starts[static_cast<std::size_t>(e.jump)] = 1;
            starts[pc + 1 + words_after(static_cast<Op>(fn->code[pc] & 0xff))] = 1;
            if (in_unit[pc] != 0 && e.jump <= static_cast<std::int64_t>(pc)) {
                const auto h = static_cast<std::uint32_t>(e.jump);
                if (in_unit[h] == 0)
                    return refuse("a jump back out of the loop");
                if (!body.contains(h))
                    body[h] = loop_of(h);
            }
        }
        for (const Handler& h : fn->handlers)
            starts[h.target] = 1;
        return true;
    }

    bool make()
    {
        tracing = opt.trace;
        info = infos.try_emplace(nullptr, std::make_unique<Info>()).first->second.get();   // (the loop's own)
        if (!needs() || !shape())
            return false;
        for (std::uint32_t r = 0; r < nregs; r++)
            if (need(loop->pc, r) == as_int && (tracing ? (loop->tree->kinds[r] & 4) != 0 : (R[r].i & 1) != 0))
                return refuse("a big int");
        for (int k = 0; k < 40; k++) {
            if (!(tracing ? translate_ways() : translate()))
                return false;
            if (!again)
                break;
        }
        if (again)
            return refuse("no types found");
        if (opt.hoists)
            hoist();
        sweep();
        resolve();
        return why.empty();
    }

    // -- for whoever reads it --------------------------------------------------------------------------

    void dump() const
    {
        static const char* const ops[] = {"phi", "entry", "ki", "kf", "add", "sub", "mul", "and", "or", "xor", "shl", "shr", "mod", "div", "neg", "abs", "fadd", "fsub", "fmul", "fdiv", "fneg", "fabs",
                                          "fsqrt", "i2f", "f2i", "h2i", "i2h", "cmpi", "cmpf", "fmov", "bitf", "fbit", "boxh", "boxg", "boxb", "unbh", "unbg", "small", "nn", "ltype", "cls", "hasbit", "exact", "idx", "notzero", "fnotzero",
                                          "ne4", "stop", "size", "data", "lde", "ste", "ldf", "stf", "ldg", "stg", "ldk", "app", "obj", "alloc", "stvm", "ldvm", "help", "iscls"};
        static const char* const types[] = {"", ":I", ":B", ":H", ":F", ":G", ":A", ":W"};
        const auto name = [&](int v) { return v < 0 ? std::string() : " v" + std::to_string(v); };
        std::string s = "loop at " + std::to_string(loop->pc) + " of " + std::string(fn->name) + (why.empty() ? "" : ", refused: " + why) + "\n";
        for (std::uint32_t pc = loop->pc; !in_unit.empty() && pc < fn->ncode; pc += 1 + words_after(static_cast<Op>(fn->code[pc] & 0xff)))
            if (in_unit[pc] != 0) {
                const std::uint32_t ins = fn->code[pc];
                const Effect& e = effect(pc);
                s += "  " + std::to_string(pc) + ": " + op_name(static_cast<Op>(ins & 0xff)) + " " + std::to_string(opA(ins)) + " " + std::to_string(opB(ins)) + " " + std::to_string(opC(ins))
                     + (e.jump >= 0 ? " -> " + std::to_string(e.jump) : words_after(static_cast<Op>(ins & 0xff)) != 0 ? " w" + std::to_string(fn->code[pc + 1] & 0xff) : "")
                     + (code->came && code->came[pc] != 0 ? " came " + std::to_string(code->came[pc]) : "") + "\n";
            }
        for (const auto& [f, i] : infos)
            if (f != nullptr)
                s += "  calls " + std::string(f->name) + (std::find(assumes.begin(), assumes.end(), f) != assumes.end() ? ": taken in\n" : "\n");
        if (why.empty())
            for (std::size_t b = 0; b < blocks.size(); b++) {
                const Block& x = blocks[b];
                s += " b" + std::to_string(b) + " (pc " + std::to_string(x.pc) + ", loop " + std::to_string(x.loop) + "):";
                for (const int v : x.phis)
                    s += name(v) + types[static_cast<int>(val(v).ty)] + "=r" + std::to_string(val(v).imm);
                s += "\n";
                for (const int v : x.ins) {
                    const Val& i = val(v);
                    s += "   " + name(v) + types[static_cast<int>(i.ty)] + " = " + ops[static_cast<int>(i.op)] + name(i.a) + name(i.b) + name(i.c) + (i.op == V::ki || i.op == V::entry || i.op == V::ldf || i.op == V::stf || i.op == V::stvm || i.op == V::ldvm ? " #" + std::to_string(i.imm) : "");
                    if (i.state >= 0) {
                        s += "  ?" + std::to_string(states[static_cast<std::size_t>(i.state)].pc) + "{";
                        for (const auto& [r, y] : states[static_cast<std::size_t>(i.state)].regs)
                            s += " r" + std::to_string(r) + "=v" + std::to_string(y);
                        for (const Kept& o : states[static_cast<std::size_t>(i.state)].objects) {
                            s += " v" + std::to_string(o.id) + "=" + std::string(o.cls->name) + "(";
                            for (const int y : o.fields)
                                s += name(y);
                            s += " )";
                        }
                        s += " }";
                    }
                    s += "\n";
                }
                if (x.kind == 2)
                    s += "    if " + std::string(ops[static_cast<int>(x.test)]) + "." + std::to_string(x.cond) + name(x.ta) + name(x.tb);
                for (int k = 0; k < 2 && k < x.kind && x.kind != 3; k++) {
                    s += x.to[k] >= 0 ? "    b" + std::to_string(x.to[k]) + "(" : "    out " + std::to_string(states[static_cast<std::size_t>(~x.to[k])].pc) + "(";
                    for (const int v : x.args[k])
                        s += name(v);
                    s += ")";
                }
                if (x.kind == 3)
                    s += "    leaves at " + std::to_string(states[static_cast<std::size_t>(x.left)].pc);
                s += "\n";
            }
        snakehead::write_line(snakehead::Stream::err, s);
    }
};

void make_frames(const std::vector<Inlined>* made);

#include "trace.inc"
#include "opt_x86.inc"

// -- the tier ----------------------------------------------------------------------------------------

// What an exit out of functions taken in needs: their frames, as their calls would have pushed them
void make_frames(const std::vector<Inlined>* made)
{
    Word* const R = frames[nframes - 1].base;
    for (const Inlined& i : *made) {
        Frame& up = frames[nframes - 1];
        up.ip = up.fn->code + i.resume;
        Word* const base = R + i.base;
        if (base + i.fn->nregs > regs_used)
            regs_used = base + i.fn->nregs;
        frames[nframes++] = Frame{i.fn, i.fn->code, base, i.ret, i.mode, nullptr};
    }
}

// A loop whose second count is at its end, about to begin a round: its optimised code; null: the baseline goes on. The
// first time only what came to its operations so far is forgotten: the record is of what comes once it is warm
const void* optimise(Word* R, Frame* fr, OptLoop* loop)
{
    (void)fr;
    const FnCode* const code = loop->fn->jit;
    if (code == nullptr || (loop->asked > 4 && (!opt.trace || loop->asked > 12)) || opt.count) {
        loop->left = INT64_MAX;
        return nullptr;
    }
    loop->left = opt.after;
    if (opt.trace)
        return record_from(R, loop);
    if (loop->asked++ == 0) {
        std::memset(code->came.get(), 0, loop->fn->ncode);
        return nullptr;
    }
    return make_unit(R, loop);
}

const void* make_unit(Word* R, OptLoop* loop)
{
    const std::lock_guard<std::mutex> held(cache_lock);
    struct timespec t0, t1;
    clock_gettime(CLOCK_MONOTONIC, &t0);
    const std::uint32_t old_at = loop->at, old_size = opt.trace ? loop->size : 0;
    if (!opt.trace)
        not_assumed(loop);
    if (loop->size != 0 && !opt.trace) {   // (it left too often)
        give_back(loop->at, loop->size);
        loop->size = 0;
        opt.dropped++;
    }
    Unit u(loop, R);
    bool ok = u.make();
    if (opt.dump)
        u.dump();
    if (ok) {
        X86 x(u);
        ok = x.run();
        if (!ok && opt.dump)
            snakehead::write_line(snakehead::Stream::err, "no code: " + x.why);
    }
    clock_gettime(CLOCK_MONOTONIC, &t1);
    opt.nanoseconds += static_cast<std::uint64_t>((t1.tv_sec - t0.tv_sec) * 1000000000ll + (t1.tv_nsec - t0.tv_nsec));
    if (!ok) {
        opt.refused++;
        not_compiled_yet = u.not_yet;
        if (u.never)
            loop->asked = 5;
        loop->left = std::int64_t{opt.after} * 16;
        return nullptr;
    }
    opt.loops++;
    opt.bytes += loop->size;
    if (opt.trace) {
        not_assumed(loop);
        if (old_size != 0)
            give_back(old_at, old_size);
        Tree& t = *loop->tree;
        t.made = t.paths.size();
        // (making it once more has to be worth it: an exit costs about a microsecond)
        const std::int64_t us = ((t1.tv_sec - t0.tv_sec) * 1000000000ll + (t1.tv_nsec - t0.tv_nsec)) / 1000;
        t.side = static_cast<std::int32_t>(opt.side + (opt.side >= 20 ? us / 4 : 0));
        for (const auto& x : loop->exits)
            x->left = t.side;
    }
    for (const void* x : u.assumes)
        assumed.emplace(x, loop);
    loop->fails = 200;
    loop->code = cache.base + loop->at;
    loop->left = -1;
    return loop->code;
}

void print_opt_stats()
{
    snakehead::write_line(snakehead::Stream::err, "opt: " + std::to_string(opt.loops) + " loops compiled, " + std::to_string(opt.refused) + " refused, " + std::to_string(opt.dropped) + " dropped, "
                          + std::to_string(opt.bytes) + " bytes, " + std::to_string(opt.nanoseconds / 1000) + " us" + (opt.trace ? "; " + std::to_string(opt.recorded) + " ways recorded (" + std::to_string(opt.steps) + " instructions, " + std::to_string(opt.record_ns / 1000) + " us), " + std::to_string(opt.given_up) + " given up, " + std::to_string(opt.ways) + " in the last units" : std::string()));
}

// SNAKEHEAD_VM_OPT: the rounds of a loop in the baseline's code before it is asked for, twice (1000 say), then any of
// ,dump ,stats ,fail=N, and to measure what each part gives: ,nohoist ,norecord ,nocalls ,count (the count and the record alone);
// ,lose leaves a register out of each exit, which the tests must notice
void opt_options(const char* v)
{
    if (v == nullptr)
        return;
    opt.after = static_cast<std::uint32_t>(std::max(0, std::atoi(v)));
    opt.dump = std::strstr(v, "dump") != nullptr;
    opt.stats = std::strstr(v, "stats") != nullptr;
    opt.hoists = std::strstr(v, "nohoist") == nullptr;
    opt.records = std::strstr(v, "norecord") == nullptr;
    opt.inlines = std::strstr(v, "nocalls") == nullptr;
    opt.lose = std::strstr(v, "lose") != nullptr;
    opt.count = std::strstr(v, "count") != nullptr;
    opt.trace = std::strstr(v, "trace") != nullptr;
    opt.objects = std::strstr(v, "noobjects") == nullptr;
    opt.peels = std::strstr(v, "nopeel") == nullptr;
    opt.sides = std::strstr(v, "nosides") == nullptr;
    if (const char* f = std::strstr(v, "side="))
        opt.side = static_cast<std::uint32_t>(std::max(1, std::atoi(f + 5)));
    if (const char* f = std::strstr(v, "fail="))
        opt.fail = std::bit_ceil(static_cast<std::uint32_t>(std::max(1, std::atoi(f + 5))));
}
