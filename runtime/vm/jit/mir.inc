// SPDX-License-Identifier: MIT
// Part of jit.inc: loops compiled by MIR's JIT, a TRIAL (docs/design/mir-vm.md, backend/snkpy/unit.py). Off unless the environment
// has SNAKEHEAD_VM_MIR and the compiler, which is Python compiled by Snakehead, is linked in (backend/vm/build.py).
//
// A request is numbers and an answer is numbers: the compiler follows no pointer of the VM's, and runs on a thread of its own
// (docs/design/mir-thread.md). The program's thread puts the answer in place. The lock of the code cache is held only for that.

// (build.py --mir says that it is linked in: from an archive a linker takes no object for a weak name's sake)
#if defined(SNAKEHEAD_VM_MIR)
#define SNAKEHEAD_MIR_LINKED
#else
#define SNAKEHEAD_MIR_LINKED [[gnu::weak]]
#endif
// The image as the file had it; the compiler's number for it
extern "C" SNAKEHEAD_MIR_LINKED long snkmir_open(const unsigned char* bytes, std::size_t size);
// Code for the loop at `head` of a function: how many numbers are in `out` (0: not taken; why, in `said`)
extern "C" SNAKEHEAD_MIR_LINKED long snkmir_loop(long image, const char* name, std::size_t length, long head, const std::int64_t* held, std::size_t nregs, long fail,
                                          long every, long regs, long lose, long layout, const std::int64_t* seen, std::size_t nseen,
                                          std::int64_t* out, std::size_t room, char* said, std::size_t said_room);
// What the baseline's code met, three numbers each: MirAsk::notes
extern "C" SNAKEHEAD_MIR_LINKED void snkmir_note(long image, const std::int64_t* notes, std::size_t n);
// Nobody waits for the compiler: it may clear up what it left
extern "C" SNAKEHEAD_MIR_LINKED void snkmir_tidy();

constexpr std::size_t mir_room = std::size_t{1} << 20;
constexpr std::int64_t mir_fails = 200 * 64;   // the guards of a loop's code that may fail before it is given up, 64 each (and each word that it records)
constexpr std::int64_t mir_throws = 4096;   // so many exceptions leave the code until it is looked how fast they came,
constexpr std::uint64_t mir_apart = 250;    // ... which has to be so many ns from one to the next, or the baseline's code is the better
constexpr std::int64_t mir_raising = std::int64_t{1} << 41;   // (unit.py, RAISING)
constexpr int mir_learns = 8;             // ... and how often again at once, for what an Any turned out to hold
constexpr int mir_turns = 8;              // ... and because it is entered with other types than before (a function that is called with several)
constexpr int mir_tries = 3;              // how often a loop is compiled, each time for what it holds then
constexpr int mir_waits = 2000;           // ... and how often one may be left for a function that has no code yet
constexpr std::int64_t avoid = std::int64_t{1} << 46;   // (unit.py, AVOID)
constexpr std::int64_t mir_general = -2;   // (unit.py, GENERAL)
constexpr std::int64_t not_seen = 1;     // (no Any's word)
constexpr std::int64_t mir_again = 16, mir_seldom = 4096;    // rounds or calls until it is asked again whether an answer is there
#if defined(SNAKEHEAD_GC_MINI)
bool never_marks = false;
#endif
#if !defined(SNAKEHEAD_GC_MINI) && !defined(SNAKEHEAD_GC_STRESS) && !defined(SNAKEHEAD_GC_DEBUG) && !defined(SNAKEHEAD_THREADS) && !defined(SNAKEHEAD_GC_STORE_ENTRY)
#define SNAKEHEAD_MIR_MAKES 1
#else
#define SNAKEHEAD_MIR_MAKES 0
#endif
bool mir_pending(const Func* f);
// (not by the runtime's streams: a write of theirs gives up the turn, and another thread of the program would come in the middle of this)
void mir_say(std::string line)
{
    line += '\n';
    [[maybe_unused]] const auto done = ::write(2, line.data(), line.size());
}
// Whether a loop's code records, by place: bytes near the code, for each loop that has such. Where there are no more, the last ones are for all and stay set
constexpr std::size_t notes_each = sizeof(MirLoop::seen) / sizeof(std::int64_t);
unsigned char notes[1 << 13][notes_each];
std::size_t notes_used = 0;
unsigned char* mir_notes(MirLoop* loop)
{
    if (loop->notes == nullptr && notes_used + 1 < std::size(notes))
        loop->notes = notes[notes_used++];
    unsigned char* const last = notes[std::size(notes) - 1];
    std::memset(last, 1, notes_each);
    return loop->notes != nullptr ? loop->notes : last;
}
struct Mir {
    std::uint32_t after = 0;   // the rounds of a loop in the baseline's code; 0: off
    long fail = -1, every = 1, regs = 99, lose = 0, only = -1, upto = -1, throws = mir_throws;
    bool stats = false, why = false, code = false, wait = false;
    bool blank = false;        // to compare: the baseline's code notes nothing
    bool anew = false;         // to compare: a unit is made again though it learnt nothing (mir_useful)
    long late = 0;             // a test: how often an answer is not taken yet; and each third is as if something had changed meanwhile
    std::uint64_t loops = 0, refused = 0, dropped = 0, learnt = 0, kept = 0, worse = 0, guards = 0, bytes = 0, ns = 0, first = 0, opened = 0;
    std::uint64_t answers = 0, stale = 0, pauses = 0, longest = 0;   // (`pauses`: the ns that asking and taking the answer took the program's thread; the longest)
    std::int64_t count = 0;    // the guards met, in a test that lets some fail
    std::vector<std::pair<const Image*, long>> images;
    std::unordered_map<std::string, std::uint64_t> ways;   // (,why: how often functions' code was left, and where)
} mir;

std::uint64_t mir_now()
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return static_cast<std::uint64_t>(t.tv_sec) * 1000000000u + static_cast<std::uint64_t>(t.tv_nsec);
}

extern "C" std::int64_t mir_do(Word* R, const std::uint32_t* ip, const Func* f);
extern "C" std::int64_t mir_do_counted(Word* R, const std::uint32_t* ip, const Func* f);
extern "C" std::int64_t mir_dyn(Word* R, const std::uint32_t* ip, const Func* f, Cell* cell);
extern "C" std::int64_t mir_dyn_counted(Word* R, const std::uint32_t* ip, const Func* f, Cell* cell)
{
    mir.ways[std::string(f->name) + " asked the VM at " + std::to_string(ip - f->code) + ", " + std::to_string(*ip & 0xff) + ((*ip & 0xff) == DYN || (*ip & 0xff) == DYN2 || (*ip & 0xff) == QDYN ? " " + std::to_string(dyn_word(f->image, ip) & 0xff) : "")]++;
    return mir_dyn(R, ip, f, cell);
}
// UNBOX of an Any whose type its cell does not hold: 1 if it raised
extern "C" std::int64_t mir_unbox(Word* R, const std::uint32_t* ip, const Func* f, Cell* cell)
{
    return static_cast<std::int64_t>(h_unbox(R, *ip, f->image, ip, cell));
}
static_assert(sizeof(StrObject) == 24);   // (unit.py, compared_texts: the size behind the type, two flags above it, and the text)
// Whether two strs are equal: most differ in length or in the first byte
inline bool mir_same_text(const Object* a, const Object* b)
{
    if (a == b)
        return true;
    const auto *x = static_cast<const StrObject*>(a), *y = static_cast<const StrObject*>(b);
    if (x->size != y->size)
        return false;
    const char *p = x->data(), *q = y->data();
    return x->size == 0 || (*p == *q && (x->size == 1 || std::memcmp(p, q, x->size) == 0));
}
// EQS and NES, and EQT where an object's own __eq__ might be asked: 2, with nothing done, if that could be; else 0, or 1 if it raised
extern "C" std::int64_t mir_eqt(Word* R, const std::uint32_t* ip, const Func* f, Cell* cell)
{
    const std::uint32_t ins = *ip;
    const Word x = R[opB(ins)], y = R[opC(ins)];
    if ((ins & 0xff) != EQT) {
        R[opA(ins)] = wi(mir_same_text(x.p, y.p) == ((ins & 0xff) == EQS) ? 1 : 0);
        return 0;
    }
    // (a str beside another or beside None, which is most of what comes here)
    const auto text = [](Word w) { return anyw::is_ref(w) && w.p->type == &StrObject::gc_type; };
    if ((text(x) && (y.u == 0 || text(y))) || (x.u == 0 && text(y))) {
        const bool same = x.u == y.u || (x.u != 0 && y.u != 0 && mir_same_text(x.p, y.p));
        R[opA(ins)] = wi(same != ((ip[1] >> 31) != 0) ? 1 : 0);
        return 0;
    }
    if (equal_fast((ip[1] >> 31) != 0 ? DOp::Ne : DOp::Eq, x, y, &R[opA(ins)], cell, ip, R))
        return 0;
    const auto quiet = [](Word w) { return any_kind(w) != A_OBJ || w.p->type == &StrObject::gc_type; };
    if (!f->image->types[ip[1] & 0x3fffffffu].any_value() || !quiet(x) || !quiet(y))
        return 2;
    return static_cast<std::int64_t>(h_eqt(R, ins, f->image, ip, nullptr));
}
std::uint64_t mir_epoch = 0;   // how often a class's objects were given methods of their own (hides): what a cell holds of a call is of one
static_assert(M_BOXRET == 8 && offsetof(FnObj, fn) == 8 && offsetof(FnObj, self_) == 16 && offsetof(FnObj, ncap) == 24);   // (unit.py, call_any)
extern "C" void mir_records(Object* o, std::uint64_t field) { record_set(o, static_cast<std::uint32_t>(field)); }
// What a function value holds goes behind the arguments, as the interpreter puts it there
extern "C" void mir_closed(Word* base, FnObj* o)
{
    for (std::uint32_t i = 0; i < o->ncap; i++)
        base[o->fn->nparams + i] = o->caps()[i];
}
// The function that a call of dynamic code leads to, if its arguments and its result pass as they are (by its any_unit); null: another way.
// The cell keeps it, by the object's type or the function value's function
extern "C" const Func* mir_target(Word* R, const std::uint32_t* ip, const Func* f, Cell* cell, Cell* second)
{
    const Image* const im = f->image;
    const std::uint32_t ins = *ip, w = dyn_word(im, ip);
    const Word* const x = R + opB(ins);
    std::uint32_t skip;
    bool fn_value;
    std::uint8_t flags;
    if (!anyw::is_ref(x[0]))
        return nullptr;
    // (what more types than the two cells hold led to, by the place and the type)
    struct Found {
        const std::uint32_t* ip = nullptr;
        const snakehead::gc::Type* type = nullptr;
        const Func* to = nullptr;
        std::uint64_t epoch = 0;
    };
    static Found kept[256];
    Found& same = kept[((reinterpret_cast<std::uintptr_t>(ip) >> 2) ^ (reinterpret_cast<std::uintptr_t>(x[0].p->type) >> 6)) & 255];
    const auto keep = [&](std::uint64_t key, const Func* found) {
        if (cell->place[0] != 0 && cell->place[0] != key)
            cell = second;
        cell->place[0] = key;
        cell->place[1] = reinterpret_cast<std::uint64_t>(found);
        cell->place[2] = mir_epoch;
        return found;
    };
    if (same.ip == ip && same.type == x[0].p->type && same.epoch == mir_epoch)
        return second->place[0] == 0 || second->place[2] != mir_epoch ? keep(reinterpret_cast<std::uint64_t>(same.type), same.to) : same.to;
    const Func* const to = dyn_direct(static_cast<DOp>(w & 0xff), x, opC(ins), im, w, nullptr, &skip, &fn_value, &flags);
    if (to == nullptr || (flags & ~(D_BOX | D_CONVERT)) != D_DIRECT || to->rtype == 0)
        return nullptr;
    const auto* const o = fn_value ? static_cast<const FnObj*>(x[0].p) : nullptr;
    const VClass* const c = fn_value ? nullptr : script_class(x[0]);
    if (o != nullptr ? o->self_ != nullptr : c == nullptr || snakehead::load(c->hides))
        return nullptr;
    const auto key = reinterpret_cast<std::uint64_t>(o != nullptr ? static_cast<const void*>(o->fn) : x[0].p->type);
    if (o == nullptr)
        same = Found{ip, x[0].p->type, to, mir_epoch};
    return keep(key, to);
}
// The function that an operation is asked for by its first operand, an object: a - b, a(b). As mir_target
extern "C" const Func* mir_object_target(Word* R, const std::uint32_t* ip, const Func* f, Cell* cell, Cell* second)
{
    const std::uint32_t ins = *ip, w = dyn_word(f->image, ip);
    const Word a = R[opB(ins)];
    const VClass* const c = script_class(a);
    if (c == nullptr || snakehead::load(c->hides) || hidden_methods(c))
        return nullptr;
    std::uint8_t flags = 0;
    const Func* to;
    if ((ins & 0xff) == DYN2) {
        const Word b = R[opC(ins)];
        const VClass* const d = script_class(b);
        bool own = false;
        to = d != nullptr && d != c ? nullptr : operator_method(static_cast<DOp>(w & 0xff), a, b, &flags, &own);
        if (own)   // (NotImplemented from it leads elsewhere: M_OPERIN)
            return nullptr;
    } else {
        to = call_method(a, opC(ins), &flags);
    }
    if (to == nullptr || (flags & ~(D_BOX | D_CONVERT)) != D_DIRECT || to->rtype == 0)
        return nullptr;
    const auto key = reinterpret_cast<std::uint64_t>(a.p->type);
    if (cell->place[0] != 0 && cell->place[0] != key)
        cell = second;
    cell->place[0] = key;
    cell->place[1] = reinterpret_cast<std::uint64_t>(to);
    cell->place[2] = mir_epoch;
    return to;
}
// Whether the word is an Any that parameter i takes as it is; the cell learns its type
extern "C" std::int64_t mir_param(const Func* f, std::uint64_t i, std::uint64_t word, Cell* cell)
{
    Word w, v;
    w.u = word;
    const std::uint32_t t = f->ptypes[static_cast<std::uint32_t>(i)];
    // (one of several types, as an Any: whether it is made another by that is asked)
    if (t != 0 && (f->image->types[t - 1].tag == T_UNION || f->image->types[t - 1].any_value()) && !(f->image->types[t - 1].tag == T_ANY && f->image->types[t - 1].items.empty() && f->image->types[t - 1].a == 0)) {
        v = dyn_convert(w, f->image, t - 1, nullptr, Given::Keep);
        if (raised()) {
            (void)snakehead::take_raised();
            return 0;
        }
        if (v.u != w.u)
            return 0;
        if (anyw::is_ref(w))
            cell->place[0] = script_class(w) != nullptr || w.p->type == &StrObject::gc_type ? reinterpret_cast<std::uint64_t>(w.p->type) : 0;
        return 1;
    }
    // (0: a method's object, by whose type the method was found)
    if (t == 0 ? i != 0 || !anyw::is_ref(w) : !plain_word(f->image, t - 1, w, &v) || v.u != w.u)
        return 0;
    if (anyw::is_ref(w))
        cell->place[0] = reinterpret_cast<std::uint64_t>(w.p->type);
    return 1;
}
// An int as an Any, where it may be a large one
extern "C" std::uint64_t mir_box(std::uint64_t word)
{
    Word w;
    w.u = word;
    return box_int(iv(w)).u;
}
// -- operations on lists that the code calls with values (unit.py, quick) ------------------------------------------------------

// A list whose items are words. An index comes as an int's word. Each answers 0 where the VM's own way has to do it, with nothing done
struct MirWord {
    std::uint64_t word, done;
};
struct WordList {
    const snakehead::gc::Type* type;
    std::uint64_t* data;
    std::int64_t size, room;
    Object* block;
};
static_assert(sizeof(ListObject<Word>) == sizeof(WordList) || sizeof(void*) != 8);
// A list that is only read by the next operations, all in one block: a slice that is stored into another list, or added to one. No object
// is made of it, and as nothing between runs the collector or the program it is nobody's
struct {
    WordList list;
    std::vector<std::uint64_t> words;
} mir_held[4];
inline bool mir_is_held(const WordList* xs) { return xs >= &mir_held[0].list && xs <= &mir_held[3].list; }
void mir_hold(WordList* xs, std::size_t n)
{
    auto& words = mir_held[reinterpret_cast<decltype(&mir_held[0])>(xs) - &mir_held[0]].words;
    if (words.size() < n)
        words.resize(std::max(n * 2, std::size_t{64}));
    xs->data = words.data();
    xs->room = static_cast<std::int64_t>(words.size());
}
[[gnu::always_inline]] inline void mir_words(std::uint64_t* to, const std::uint64_t* from, std::int64_t n)
{
    if (n > 16) {
        std::memmove(to, from, static_cast<std::size_t>(n) * 8);
        return;
    }
    for (std::int64_t i = 0; i < n; i++) {
        to[i] = from[i];
        __asm__("" : : : "memory");   // (no call of memmove)
    }
}
// Up to so many words are copied without a jump that depends on how many they are: for short slices of any length such a jump is what takes the time
constexpr std::int64_t mir_few = 8;
alignas(16) constexpr std::uint64_t mir_first[2 * mir_few] = {~0ull, ~0ull, ~0ull, ~0ull, ~0ull, ~0ull, ~0ull, ~0ull};
// The first n <= mir_few words of `to`, which has room for all of them, become from[at(0)], from[at(1)] ..; what is behind the n stays as it is.
// All are read before one is written
template <class At>
[[gnu::always_inline]] inline void mir_few_words(std::uint64_t* to, const std::uint64_t* from, std::int64_t n, const At& at)
{
    const auto pair = [&](std::int64_t i) {
        const auto* const low = reinterpret_cast<const double*>(from + at(i));
        const __m128d x = _mm_loadh_pd(_mm_load_sd(low), reinterpret_cast<const double*>(from + at(i + 1)));
        const __m128d mask = _mm_loadu_pd(reinterpret_cast<const double*>(mir_first + mir_few - n + i));
        return _mm_or_pd(_mm_and_pd(mask, x), _mm_andnot_pd(mask, _mm_loadu_pd(reinterpret_cast<const double*>(to + i))));
    };
    const __m128d x0 = pair(0), x2 = pair(2), x4 = pair(4), x6 = pair(6);
    auto* const out = reinterpret_cast<double*>(to);
    _mm_storeu_pd(out, x0);
    _mm_storeu_pd(out + 2, x2);
    _mm_storeu_pd(out + 4, x4);
    _mm_storeu_pd(out + 6, x6);
}
// An index as a number: a large one is beyond any list
inline std::int64_t mir_index(std::uint64_t w)
{
    if ((w & 1) == 0)
        return static_cast<std::int64_t>(w) >> 1;
    Word x;
    x.u = w;
    return iv(x) < Int(0) ? INT64_MIN / 4 : INT64_MAX / 4;
}
struct MirRange {
    std::int64_t start, step, count;
};
inline MirRange mir_range(std::int64_t n, std::uint64_t lo, std::uint64_t hi, std::int64_t step, std::uint64_t flags)
{
    const std::int64_t low = step < 0 ? -1 : 0, high = step < 0 ? n - 1 : n;
    const auto bound = [&](std::uint64_t w) {
        std::int64_t i = mir_index(w);
        i += i < 0 ? n : 0;
        return std::min(std::max(i, low), high);
    };
    const std::int64_t start = (flags & 1) != 0 ? (step < 0 ? high : low) : bound(lo), stop = (flags & 2) != 0 ? (step < 0 ? low : high) : bound(hi);
    const std::int64_t far = step < 0 ? start - stop : stop - start, by = step < 0 ? -step : step;
    return {start, step, far <= 0 ? 0 : by == 1 ? far : (far - 1) / by + 1};
}
// A new list with room for n items, which are to be written at once
WordList* mir_new_list(const snakehead::gc::Type* type, std::int64_t n)
{
    void* const p = snakehead::allocate(sizeof(WordList));
    auto* const out = static_cast<WordList*>(p);
    out->type = type;
    adopt_new(p);
    if (n != 0) {
        void* const q = snakehead::allocate(snakehead::detail::buffer_header + static_cast<std::size_t>(n) * 8);
        *static_cast<const snakehead::gc::Type**>(q) = &snakehead::detail::Buffer::gc_type;
        adopt_new(q);
        out->data = reinterpret_cast<std::uint64_t*>(static_cast<char*>(q) + snakehead::detail::buffer_header);
        out->size = out->room = n;
        out->block = static_cast<Object*>(q);
    }
    return out;
}
#if defined(SNAKEHEAD_GC_MINI) && !defined(SNAKEHEAD_GC_MINI_STEPS)
inline bool mir_marks() { return false; }
#else
inline bool mir_marks() { return snakehead::gc::marking(); }
#endif
Object* mir_made_real(const WordList* xs)
{
    if (!mir_is_held(xs))
        return reinterpret_cast<Object*>(const_cast<WordList*>(xs));
    WordList* const out = mir_new_list(xs->type, xs->size);
    mir_words(out->data, xs->data, xs->size);
    return reinterpret_cast<Object*>(out);
}
// xs[lo:hi:step]. `flags`: 1: no lo, 2: no hi; 256 times 1 and the place of a list that is not made
extern "C" WordList* mir_slice(const WordList* xs, std::uint64_t lo, std::uint64_t hi, std::uint64_t step, std::uint64_t flags, const snakehead::gc::Type* type)
{
    if (step == 2 && ((lo | hi) & 1) == 0 && xs->type == type) {   // (bounds within the list, one behind the other: most are)
        const std::int64_t first = (flags & 1) != 0 ? 0 : static_cast<std::int64_t>(lo) >> 1, end = (flags & 2) != 0 ? xs->size : static_cast<std::int64_t>(hi) >> 1;
        if (static_cast<std::uint64_t>(first) <= static_cast<std::uint64_t>(end) && static_cast<std::uint64_t>(end) <= static_cast<std::uint64_t>(xs->size)) {
            const std::int64_t n = end - first;
            WordList* to;
            if (flags < 256) {
                to = mir_new_list(type, n);
            } else {
                to = &mir_held[(flags >> 8) - 1].list;
                to->type = type;
                to->size = n;
                if (to->room < n)
                    mir_hold(to, static_cast<std::size_t>(n));
            }
            mir_words(to->data, xs->data + first, n);
            return to;
        }
    }
    const std::int64_t by = mir_index(step);
    if (xs->type != type || by == 0 || by < -(std::int64_t{1} << 40) || by > std::int64_t{1} << 40)
        return nullptr;
    const MirRange r = mir_range(xs->size, lo, hi, by, flags);
    WordList* out;
    if (flags >= 256) {
        out = &mir_held[(flags >> 8) - 1].list;
        out->type = type;
        out->size = r.count;
        mir_hold(out, static_cast<std::size_t>(r.count));
    } else {
        out = mir_new_list(type, r.count);
    }
    const std::uint64_t* from = xs->data + r.start;
    if (flags >= 256 && by == -1 && r.count > 0 && r.count <= mir_few) {
        // (what is behind the last is not looked at: the first item stands for those that there are none of)
        const std::uint64_t* const data = xs->data;
        std::uint64_t* const to = out->data;
        for (std::int64_t i = 0; i < mir_few; i++) {
            std::int64_t at = r.start - i;
            at &= ~(at >> 63);
            to[i] = data[at];
            __asm__("" : : : "memory");
        }
    } else if (by == 1) {
        mir_words(out->data, from, r.count);
    } else {
        for (std::int64_t i = 0; i < r.count; i++, from += by)
            out->data[i] = *from;
    }
    return out;
}
extern "C" WordList* mir_copy(WordList* xs, const snakehead::gc::Type* type)
{
    if (mir_is_held(xs))   // (nothing reads the first again)
        return xs;
    if (xs->type != type)
        return nullptr;
    WordList* const out = mir_new_list(type, xs->size);
    mir_words(out->data, xs->data, xs->size);
    return out;
}
// xs.extend(ys): 0, 1: done
extern "C" std::uint64_t mir_extend(WordList* xs, const WordList* ys, const snakehead::gc::Type* type)
{
    if (mir_is_held(xs)) {
        if (ys->type != type)
            return 0;
        const std::int64_t n = ys->size;
        mir_hold(xs, static_cast<std::size_t>(xs->size + n));
        mir_words(xs->data + xs->size, ys->data, n);
        xs->size += n;
        return 1;
    }
    if (xs->type != type || ys->type != type || xs == ys || mir_marks() || xs->room - xs->size < ys->size)
        return 0;
    mir_words(xs->data + xs->size, ys->data, ys->size);
    xs->size += ys->size;
    return 1;
}
// xs[lo:hi:step] = ys: 0, 1: done, 2: it raised
extern "C" std::uint64_t mir_set_slice(WordList* xs, std::uint64_t lo, std::uint64_t hi, std::uint64_t step, std::uint64_t flags, const WordList* ys)
{
    const std::int64_t by = mir_index(step);
    if (by == 1 && xs->type == ys->type && xs != ys && !mir_marks()) {
        MirRange r = mir_range(xs->size, lo, hi, 1, flags);
        const std::int64_t more = ys->size - r.count, behind = xs->size - r.start - r.count;
        if (xs->size + more <= xs->room && more >= -16) {
            std::uint64_t* const at = xs->data + r.start;
            if (more != 0) {
                std::memmove(at + ys->size, at + r.count, static_cast<std::size_t>(behind) * 8);
                xs->size += more;
                for (std::int64_t i = more; i < 0; i++)
                    xs->data[xs->size - 1 - i] = 0;
            }
            if (ys->size <= mir_few && r.start + mir_few <= xs->room && ys->room >= mir_few)
                mir_few_words(at, ys->data, ys->size, [](std::int64_t i) { return i; });
            else
                mir_words(at, ys->data, ys->size);
            return 1;
        }
    }
    if (!mir_is_held(ys))
        return 0;
    // (as the VM's native does)
    Word x, y, low, high, stepped;
    x.p = reinterpret_cast<Object*>(xs);
    y.p = mir_made_real(ys);
    low.u = lo, high.u = hi, stepped.u = step;
    visit_list(x.p, [&](auto l) {
        using T = std::remove_cvref_t<decltype(l.pop())>;
        l.set_slice((flags & 1) != 0 ? Bound(nullptr) : Bound(iv(low)), (flags & 2) != 0 ? Bound(nullptr) : Bound(iv(high)), iv(stepped), list_at<T>(y.p));
    });
    return raised() ? 2 : 1;
}
// xs[lo:hi] = ys[lo:hi:step] in one. `flags`: 1, 2: xs has no lo, no hi; 4, 8: nor has ys; 16: ys's step is -1, else 1. `p`, `q`, `r`: the bounds that
// there are, in order. As mir_set_slice() answers
extern "C" std::uint64_t mir_splice(WordList* xs, const WordList* ys, std::uint64_t p, std::uint64_t q, std::uint64_t r, std::uint64_t flags)
{
    const std::uint64_t given[4] = {p, q, r, 0};
    std::uint64_t w[4];
    std::size_t n = 0;
    for (std::size_t i = 0; i < 4; i++)
        w[i] = (flags >> i & 1) != 0 ? 0 : given[n++];
    const std::int64_t by = (flags & 16) != 0 ? -1 : 1;
    if (xs->type == ys->type && !mir_marks()) {
        const MirRange to = mir_range(xs->size, w[0], w[1], 1, flags & 3), from = mir_range(ys->size, w[2], w[3], by, flags >> 2 & 3);
        if (to.count == from.count && from.count > 0 && from.count <= mir_few && to.start + mir_few <= xs->room) {
            // (what is behind the last is not looked at: the last item stands for those that there are none of)
            const std::int64_t last = ys->size - 1;
            if (by < 0)
                mir_few_words(xs->data + to.start, ys->data, from.count, [&](std::int64_t i) { return (from.start - i) & ~((from.start - i) >> 63); });
            else
                mir_few_words(xs->data + to.start, ys->data, from.count, [&](std::int64_t i) { return std::min(from.start + i, last); });
            return 1;
        }
    }
    const WordList* const some = mir_slice(ys, w[2], w[3], static_cast<std::uint64_t>(by * 2), (flags >> 2 & 3) | 256, ys->type);
    return mir_set_slice(xs, w[0], w[1], 2, flags & 3, some);
}
// The same where the flags are known, for bounds within both lists and up to mir_few items; else as above
template <unsigned flags>
std::uint64_t mir_splice_of(WordList* xs, const WordList* ys, std::uint64_t p, std::uint64_t q, std::uint64_t r)
{
    constexpr unsigned absent[4] = {flags & 1, flags >> 1 & 1, flags >> 2 & 1, flags >> 3 & 1};
    constexpr bool back = (flags & 16) != 0;
    constexpr unsigned some = 4 - absent[0] - absent[1] - absent[2] - absent[3];
    std::uint64_t given[4] = {p, some > 1 ? q : 0, some > 2 ? r : 0, 0};
    const auto bound = [&](unsigned k) {
        unsigned at = 0;
        for (unsigned i = 0; i < k; i++)
            at += 1 - absent[i];
        return static_cast<std::int64_t>(given[at]) >> 1;
    };
    const std::int64_t n = xs->size, m = ys->size;
    const std::int64_t lo = absent[0] ? 0 : bound(0), hi = absent[1] ? n : bound(1);
    const std::int64_t first = absent[2] ? (back ? m - 1 : 0) : bound(2), stop = absent[3] ? (back ? -1 : m) : bound(3);
    const std::int64_t count = back ? first - stop : stop - first;
    const std::int64_t last = back ? first : stop - 1;   // (the greatest index, and it is not negative where there are any)
    const bool within = ((given[0] | given[1] | given[2]) & 1) == 0 && static_cast<std::uint64_t>(lo) <= static_cast<std::uint64_t>(hi) && static_cast<std::uint64_t>(hi) <= static_cast<std::uint64_t>(n)
                        && last < m && first >= 0 && (absent[3] || stop >= 0);
    // (so many words are read and written whatever the count is: in a small list's block and what is before it in its page, which nobody looks at)
    if (!within || hi - lo != count || static_cast<std::uint64_t>(count - 1) >= static_cast<std::uint64_t>(mir_few) || lo + mir_few > xs->room || xs->type != ys->type || mir_marks()
        || (back ? ys->room > 128 || mir_is_held(ys) : first + mir_few > ys->room))
        return mir_splice(xs, ys, p, q, r, flags);
    const auto* const from = reinterpret_cast<const double*>(ys->data) + first;
    auto* const to = reinterpret_cast<double*>(xs->data + lo);
    const auto* const keeps = reinterpret_cast<const double*>(mir_first + mir_few - count);
    const auto pair = [&](std::int64_t i) {
        __m128d x = back ? _mm_loadu_pd(from - i - 1) : _mm_loadu_pd(from + i);
        if (back)
            x = _mm_shuffle_pd(x, x, 1);
        const __m128d mask = _mm_loadu_pd(keeps + i);
        return _mm_or_pd(_mm_and_pd(mask, x), _mm_andnot_pd(mask, _mm_loadu_pd(to + i)));
    };
    const __m128d x0 = pair(0), x2 = pair(2), x4 = pair(4), x6 = pair(6);
    _mm_storeu_pd(to, x0);
    _mm_storeu_pd(to + 2, x2);
    _mm_storeu_pd(to + 4, x4);
    _mm_storeu_pd(to + 6, x6);
    return 1;
}
template <std::size_t... flags>
constexpr std::array<std::uint64_t (*)(WordList*, const WordList*, std::uint64_t, std::uint64_t, std::uint64_t), sizeof...(flags)> mir_splices_of(std::index_sequence<flags...>)
{
    return {&mir_splice_of<flags>...};
}
// n words to where they overlap with themselves, by one word; up to 16 with no loop
[[gnu::always_inline]] inline void mir_shift(std::uint64_t* to, const std::uint64_t* from, std::int64_t n)
{
    auto* const t = reinterpret_cast<double*>(to);
    const auto* const f = reinterpret_cast<const double*>(from);
    if (n > 16 || n < 2) {
        if (n > 1)
            std::memmove(to, from, static_cast<std::size_t>(n) * 8);
        else if (n == 1)
            *to = *from;
        return;
    }
    // (all is read before anything is written: the first and the last of them, which are some of the same)
    if (n <= 4) {
        const __m128d a = _mm_loadu_pd(f), b = _mm_loadu_pd(f + n - 2);
        _mm_storeu_pd(t, a);
        _mm_storeu_pd(t + n - 2, b);
    } else if (n <= 8) {
        const __m128d a = _mm_loadu_pd(f), b = _mm_loadu_pd(f + 2), c = _mm_loadu_pd(f + n - 4), d = _mm_loadu_pd(f + n - 2);
        _mm_storeu_pd(t, a);
        _mm_storeu_pd(t + 2, b);
        _mm_storeu_pd(t + n - 4, c);
        _mm_storeu_pd(t + n - 2, d);
    } else {
        const __m128d a = _mm_loadu_pd(f), b = _mm_loadu_pd(f + 2), c = _mm_loadu_pd(f + 4), d = _mm_loadu_pd(f + 6);
        const __m128d g = _mm_loadu_pd(f + n - 8), h = _mm_loadu_pd(f + n - 6), i = _mm_loadu_pd(f + n - 4), j = _mm_loadu_pd(f + n - 2);
        _mm_storeu_pd(t, a);
        _mm_storeu_pd(t + 2, b);
        _mm_storeu_pd(t + 4, c);
        _mm_storeu_pd(t + 6, d);
        _mm_storeu_pd(t + n - 8, g);
        _mm_storeu_pd(t + n - 6, h);
        _mm_storeu_pd(t + n - 4, i);
        _mm_storeu_pd(t + n - 2, j);
    }
}
extern "C" MirWord mir_pop(WordList* xs, std::uint64_t at, const snakehead::gc::Type* type)
{
    std::int64_t i = mir_index(at);
    i += i < 0 ? xs->size : 0;
    if ((at & 1) != 0 || xs->type != type || i < 0 || i >= xs->size || mir_marks() || xs->room > 4 * xs->size + 64)
        return {0, 0};
    const std::uint64_t x = xs->data[i];
    xs->size--;
    mir_shift(xs->data + i, xs->data + i + 1, xs->size - i);
    xs->data[xs->size] = 0;
    return {x, 1};
}
extern "C" std::uint64_t mir_insert(WordList* xs, std::uint64_t at, std::uint64_t x, const snakehead::gc::Type* type)
{
    if ((at & 1) != 0 || xs->type != type || xs->size == xs->room || mir_marks())   // (a large index is an error)
        return 0;
    std::int64_t i = mir_index(at);
    i = std::min(std::max(i + (i < 0 ? xs->size : 0), std::int64_t{0}), xs->size);
    const std::int64_t n = xs->size - i;
    std::uint64_t* const to = xs->data + i;
    mir_shift(to + 1, to, n);
    *to = x;
    xs->size++;
    return 1;
}
extern "C" MirWord mir_method(std::uint64_t of, std::uint64_t with, std::uint64_t which);
// A small int into a set: 1, if that was done
extern "C" std::uint64_t mir_set_add(Object* s, std::uint64_t with)
{
    Word y;
    y.u = with;
    if (!anyw::is_int48(y))
        return 0;
    const std::int64_t n = static_cast<std::int64_t>(with << 16) >> 16, h = n == -1 ? -2 : n;
    Word* const f = sf(s);
    const std::uint64_t mask = f[SF_MASK].u;
    Word* const t = st(s);
    std::uint64_t j = static_cast<std::uint64_t>(h) & mask;
    for (std::uint64_t left = j + LINEAR_PROBES <= mask ? LINEAR_PROBES + 1 : 1; left != 0; left--, j++) {
        const Word k = t[2 * j];
        if (k.u == with)
            return 1;
        if (k.u == SLOT_EMPTY) {
            if (static_cast<std::uint64_t>(f[SF_FILL].i + 1) * 5 >= mask * 3)
                break;
            t[2 * j] = y;
            t[2 * j + 1].i = h;
            f[SF_FILL].i++;
            f[SF_USED].i++;
            return 1;
        }
        if (!anyw::is_int48(k))   // (something that may be equal, or a place that was given up)
            break;
    }
    return mir_method(wp(s).u, with, 256 + 1).done;
}
// A method of a set or a list of the VM's own (unit.py, METHODS; 256: it has an argument): its result, and whether it was done. No code
// of the program runs: an element whose hash is the key's, but which is another, is not asked
extern "C" MirWord mir_method(std::uint64_t of, std::uint64_t with, std::uint64_t which)
{
    Word x, y;
    x.u = of, y.u = with;
    constexpr MirWord no{0, 0}, none{0, 1};
    if (!anyw::is_ref(x))
        return no;
    if (x.p->type == &ListObject<Word>::gc_type) {
        auto* const xs = reinterpret_cast<WordList*>(x.p);
        if (which == 256 + 2) {
            if (xs->size < xs->room && !mir_marks())
                xs->data[xs->size++] = with;
            else
                list_at<Word>(x.p).append(y);
            return none;
        }
        if (which == 256 + 4) {   // (items that are equal to themselves alone, or ints)
            const auto plain = [](Word w) {
                const VClass* const c = script_class(w);
                return c != nullptr ? by_identity(c) : w.u == 0 || anyw::is_int48(w);
            };
            if (mir_marks() || !plain(y))
                return no;
            for (std::int64_t i = 0; i < xs->size; i++) {
                Word k;
                k.u = xs->data[i];
                if (k.u == with) {
                    (void)mir_pop(xs, static_cast<std::uint64_t>(i) << 1, x.p->type);
                    return none;
                }
                if (!plain(k))
                    return no;
            }
            return no;   // (ValueError)
        }
        if ((which & 255) != 3 || (which >= 256 && !anyw::is_int48(y)))
            return no;
        return mir_pop(xs, which >= 256 ? static_cast<std::uint64_t>(static_cast<std::int64_t>(with << 16) >> 15) : ~std::uint64_t{1}, x.p->type);
    }
    if (which != 256 + 1 || x.p->type != &set_class.gctype)
        return no;
    std::int64_t h;
    const bool text = anyw::is_ref(y) && y.p->type == &StrObject::gc_type;
    if (anyw::is_int48(y))
        h = hash_int(any_Int(y)).value();
    else if (text)
        h = snakehead::detail::hash_text(as_str(y));
    else
        return no;
    Word* const f = sf(x.p);
    Word* const t = st(x.p);
    const std::uint64_t mask = f[SF_MASK].u;
    std::uint64_t perturb = static_cast<std::uint64_t>(h), i = perturb & mask;
    for (;;) {
        std::uint64_t probes = i + LINEAR_PROBES <= mask ? LINEAR_PROBES : 0, j = i;
        for (;;) {
            const Word k = t[2 * j];
            if (k.u == SLOT_EMPTY) {
                if (static_cast<std::uint64_t>(f[SF_FILL].i + 1) * 5 >= mask * 3) {
                    set_add_h(x.p, y, h);
                    return none;
                }
                shade_word(t[2 * j] = y);
                t[2 * j + 1].i = h;
                f[SF_FILL].i++;
                f[SF_USED].i++;
                return none;
            }
            if (k.u == SLOT_DUMMY)
                return no;
            if (t[2 * j + 1].i == h) {
                if (k.u == y.u || (text && anyw::is_ref(k) && k.p->type == y.p->type && mir_same_text(k.p, y.p)))
                    return none;
                if (!anyw::is_int48(k) || !anyw::is_int48(y))   // (-1 and -2 have one hash)
                    return no;
            }
            if (probes-- == 0)
                break;
            j++;
        }
        perturb >>= 5;
        i = (i * 5 + 1 + perturb) & mask;
    }
}
// An operation of dynamic code, or an Any made another type: 0; 1 if it raised; 2, with nothing done, where the way that runs no code of
// the program has no answer. The cell learns an attribute's place, as today's JIT has it (h_attr), or a type that DYNTO leaves as it is
extern "C" std::int64_t mir_dyn(Word* R, const std::uint32_t* ip, const Func* f, Cell* cell)
{
    const Image* const im = f->image;
    const std::uint32_t ins = *ip, a = opA(ins), b = opB(ins);
    const auto answer = [&](bool known, Word v) -> std::int64_t {
        if (raised())
            return 1;
        if (!known)
            return 2;
        R[a] = v;
        return 0;
    };
    if ((ins & 0xff) == DYNTO) {
        const Word w = R[b], v = dyn_convert(w, im, ip[1], nullptr, static_cast<Given>(opC(ins)));
        if (raised())
            return 1;
        const TypeDesc* d = &im->types[ip[1]];
        if (d->tag == T_OPT)
            d = &im->types[d->a];
        if (v.u == w.u && anyw::is_ref(w) && (d->tag == T_CLASS || d->tag == T_STR || ((d->tag == T_UNION || d->any_value()) && script_class(w) != nullptr)))
            learn(cell, reinterpret_cast<std::uint64_t>(w.p->type));
        R[a] = v;
        return 0;
    }
    if ((ins & 0xff) == ISINST) {   // (by its type alone)
        const Object* const o = R[b].p;
        const bool is = o != nullptr && is_instance(o, im->classrefs[ip[1]].desc);
        if (o != nullptr)
            learn(cell, reinterpret_cast<std::uint64_t>(o->type) | static_cast<std::uint64_t>(is) << 48);
        R[a] = wi(is ? 1 : 0);
        return 0;
    }
    if ((ins & 0xff) == ANYIS)
        return static_cast<std::int64_t>(h_anyis(R, ins, im, ip, cell));
    const std::uint32_t w = dyn_word(im, ip);   // (the interpreter makes a DYN a QDYN)
    const auto op = static_cast<DOp>(w & 0xff);
    const Word x[3] = {R[b], (ins & 0xff) == DYN2 ? R[opC(ins)] : opC(ins) > 1 ? R[b + 1] : Word{}, (ins & 0xff) != DYN2 && opC(ins) > 2 ? R[b + 2] : Word{}};
    Word v;
    v.u = 0;
    bool known = false;
    switch (op) {
    case DOp::GetAttr:
    case DOp::SetAttr: {
        const VClass* const c = script_class(x[0]);
        if (c == nullptr)
            return 2;
        FieldEntry own;
        FieldEntry* e = (ins & 0xff) == QDYN ? &im->qslots[ip[1]]->field : entry_at<FieldEntry>(ip + 2, c);
        if (e == nullptr)
            e = &own;
        Word pair[2] = {x[0], x[1]};
        known = dyn_attr_fast(op, pair, const_name(im, w >> 8), e, &v, nullptr, false);   // (a property: the baseline's)
        const auto cls = reinterpret_cast<std::uint64_t>(&c->gctype);
        // (its place, and what it holds: 0 an Any's word, 1 an int, 2 a bool, 3 a float)
        if (known && !raised() && e->c == c && e->i >= 0 && c->set_slot < 0 && (cls >> 48) == 0 && c->image != nullptr
            && static_cast<std::size_t>(e->i) < c->field_types.size()) {
            const std::uint32_t t = c->field_types[static_cast<std::size_t>(e->i)];
            const std::uint64_t how = field_boxes(c->image, t), at = (reinterpret_cast<const char*>(fields_of(x[0].p) + e->i) - reinterpret_cast<const char*>(x[0].p));
            if (at % 8 != 0 || at / 8 > 0x1fff || how == 0)
                return answer(known, v);
            const std::uint64_t place = cls | (at / 8 | how % 4 << 13) << 48;
            if (op == DOp::GetAttr) {
                // (four classes; the third's and the fourth's words have the top bit set, as a method's are there else: below. A fifth takes the second's place)
                constexpr std::uint64_t top = std::uint64_t{1} << 63;
                int i = 0;
                while (i < 4 && cell->place[i] != 0 && ((cell->place[i] ^ place) << 16 != 0 || (i >= 2 && (cell->place[i] & top) == 0)))
                    i++;
                if (i >= 2 && i < 4 && cell->place[2] != 0 && (cell->place[2] & top) == 0)
                    i = 4;
                cell->place[i < 4 ? i : 1] = i >= 2 && i < 4 ? place | top : place;
            } else if (how != 4 || c->image->types[t].tag == T_ANY) {
                // (two of them: the third takes the second's place)
                cell->place[cell->place[0] == 0 || (cell->place[0] ^ place) << 16 == 0 ? 0 : 1] = place;
            } else if (anyw::is_ref(x[1])) {   // (an object of the type that it is declared for: this one's; the sign: or None)
                cell->place[2] = place | static_cast<std::uint64_t>(c->image->types[t].tag == T_OPT) << 63;
                cell->place[3] = reinterpret_cast<std::uint64_t>(x[1].p->type);
            } else if (x[1].u == 0 && c->image->types[t].tag == T_OPT && (cell->place[2] ^ place) << 1 != 0) {
                cell->place[2] = place | std::uint64_t{1} << 63;
                cell->place[3] = 0;
            }
        }
        // (a method as a value; the cell has the last one's class and function, while no class's objects were given their own)
        if (!known && op == DOp::GetAttr && !raised()) {
            const std::uint64_t key = cls | (mir_epoch & 0x7fff) << 48;
            const std::string_view name = const_name(im, w >> 8);
            const auto* f = cell->place[2] == key ? reinterpret_cast<const Func*>(cell->place[3]) : nullptr;
            if (f == nullptr && field_of(c, name) < 0 && class_value(c, name) == nullptr && !c->namedtuple && !is_property(c, name))
                f = seen_method(c, name);
            if (f != nullptr && (c->attrs_slot < 0 || extra_attr(c, x[0].p, name) == nullptr)) {
                cell->place[2] = key;
                cell->place[3] = reinterpret_cast<std::uint64_t>(f);
                return answer(true, wp(new_fn(f, x[0].p, 0)));
            }
        }
        return answer(known, v);
    }
    case DOp::Is:
    case DOp::IsNot:
        if (const VClass* const c = script_class(x[0]); c != nullptr && !c->namedtuple && !is_typebox(x[0])) {
            learn(cell, reinterpret_cast<std::uint64_t>(x[0].p->type));
            v = wi((x[0].u == x[1].u) == (op == DOp::Is) ? 1 : 0);
            return answer(true, v);
        }
        return static_cast<std::int64_t>(h_is_any(R, ins, im, ip, cell));
    case DOp::Len:
        if (!anyw::is_ref(x[0]))
            return 2;
        if (x[0].p->type == &set_class.gctype || is_frozenset_object(x[0].p))
            v = wi(set_used(x[0].p));
        else if (script_class(x[0]) == nullptr && is_list_object(x[0].p))
            v = wi(list_size(x[0].p));
        else if (is_tuple_object(x[0].p))
            v = wi(tuple_size(x[0].p));
        else if (x[0].p->type == &StrObject::gc_type)
            v = wi(as_str(x[0]).size().value());
        else
            return 2;
        return answer(true, v);
    case DOp::GetItem: known = item_fast(x, &v); return answer(known, v);
    case DOp::SetItem: known = setitem_fast(x); v.u = 0; return answer(known, v);
    case DOp::Truth:
        known = dyn_fast(op, x, &v);
        if (!known && anyw::is_ref(x[0]) && x[0].p->type == &StrObject::gc_type) {
            v = wi(as_str(x[0]).size().value() != 0 ? 1 : 0);
            known = true;
        } else if (!known && script_class(x[0]) == nullptr && any_kind(x[0]) == A_OBJ && is_list_object(x[0].p)) {
            v = wi(list_size(x[0].p) != 0 ? 1 : 0);
            known = true;
        }
        return answer(known, v);
    case DOp::Builtin: {   // (an int or a str that has to be one; whether an object has a method of its class: itself then)
        if (const_name(im, w >> 8) == "exact") {
            known = as_str(x[1]).view() == "int" ? any_kind(x[0]) == A_INT : anyw::is_ref(x[0]) && x[0].p->type == &StrObject::gc_type;
            return answer(known, x[0]);
        }
        if (const_name(im, w >> 8) == "set")
            return (ins & 0xff) != DYN2 && opC(ins) == 0 ? answer(true, wp(new_set())) : 2;
        if (const_name(im, w >> 8) == "tuple_of") {   // (of a list that nothing else has)
            if (opC(ins) != 1 || !anyw::is_ref(x[0]) || x[0].p->type != &ListObject<Word>::gc_type)
                return 2;
            const auto* const xs = reinterpret_cast<const WordList*>(x[0].p);
            Object* const t = new_tuple(static_cast<std::uint32_t>(xs->size), TREF_ANY);
            mir_words(reinterpret_cast<std::uint64_t*>(fields_of(t)), xs->data, xs->size);
            return answer(true, wp(t));
        }
        if (const_name(im, w >> 8) == "union") {   // (as dyn_builtin_kw: what is plainly of a member's type)
            const Word* const all = R + b;
            const AnyKind k = any_kind(x[0]);
            const bool object = anyw::is_ref(x[0]);
            const VClass* const own = script_class(x[0]);
            for (std::uint32_t i = 2; i < opC(ins); i++) {
                const auto* const t = reinterpret_cast<const Descriptor*>(fields_of(all[i].p)[0].p);
                if (k == A_NONE ? t == &snakehead::none_type : k == A_INT ? !object && t == &snakehead::int_type : k == A_FLOAT ? t == &snakehead::float_type
                    : k == A_OBJ && (x[0].p->type == &StrObject::gc_type ? t == &StrObject::descriptor : own != nullptr && !is_typebox(x[0]) && own->descp == t)) {
                    if (object)
                        cell->place[0] = reinterpret_cast<std::uint64_t>(x[0].p->type);
                    else
                        cell->place[1] |= k == A_INT ? 1u : k == A_NONE ? 2u : 0u;
                    return answer(true, x[0]);
                }
            }
            return 2;
        }
        const VClass* const c = const_name(im, w >> 8) == "method_there" ? script_class(x[0]) : nullptr;
        if (c == nullptr || seen_method(c, as_str(x[1]).view()) == nullptr)
            return 2;
        learn(cell, reinterpret_cast<std::uint64_t>(x[0].p->type));
        return answer(true, x[0]);
    }
    default:
        known = equal_fast(op, x[0], x[1], &v, nullptr, ip, R) || dyn_ints(op, x[0], x[1], &v) || dyn_fast(op, x, &v) || dyn_strs(op, x[0], x[1], &v);
        return answer(known, v);
    }
}
// A reference (or an Any's word) in rax was stored into an object while the collector marks. The code that calls it keeps its values in
// any register
extern "C" [[gnu::used]] void mir_shade_word(std::uint64_t w)
{
    Word x;
    x.u = w;
    shade_word(x);
}
extern "C" [[gnu::naked]] void mir_shade()
{
    __asm__(R"(
        pushq %rbp
        movq %rsp, %rbp
        pushq %rcx
        pushq %rdx
        pushq %rsi
        pushq %rdi
        pushq %r8
        pushq %r9
        pushq %r10
        pushq %r11
        subq $264, %rsp
        andq $-16, %rsp
        movups %xmm0, (%rsp)
        movups %xmm1, 16(%rsp)
        movups %xmm2, 32(%rsp)
        movups %xmm3, 48(%rsp)
        movups %xmm4, 64(%rsp)
        movups %xmm5, 80(%rsp)
        movups %xmm6, 96(%rsp)
        movups %xmm7, 112(%rsp)
        movups %xmm8, 128(%rsp)
        movups %xmm9, 144(%rsp)
        movups %xmm10, 160(%rsp)
        movups %xmm11, 176(%rsp)
        movups %xmm12, 192(%rsp)
        movups %xmm13, 208(%rsp)
        movq %rax, %rdi
        call mir_shade_word
        movups (%rsp), %xmm0
        movups 16(%rsp), %xmm1
        movups 32(%rsp), %xmm2
        movups 48(%rsp), %xmm3
        movups 64(%rsp), %xmm4
        movups 80(%rsp), %xmm5
        movups 96(%rsp), %xmm6
        movups 112(%rsp), %xmm7
        movups 128(%rsp), %xmm8
        movups 144(%rsp), %xmm9
        movups 160(%rsp), %xmm10
        movups 176(%rsp), %xmm11
        movups 192(%rsp), %xmm12
        movups 208(%rsp), %xmm13
        leaq -64(%rbp), %rsp
        popq %r11
        popq %r10
        popq %r9
        popq %r8
        popq %rdi
        popq %rsi
        popq %rdx
        popq %rcx
        popq %rbp
        ret
    )");
}
// A cell that the code took itself while the collector sweeps (unit.py, cell), in rax; every register stays as it was
extern "C" [[gnu::used]] void mir_taken_cell([[maybe_unused]] char* p)
{
#if SNAKEHEAD_MIR_MAKES
    auto* const page = snakehead::gc::detail::page_of(p);
    snakehead::gc::detail::taken_while_sweeping(snakehead::gc::current_heap(), page, snakehead::gc::detail::cell_index(page, static_cast<std::size_t>(p - reinterpret_cast<char*>(page)) - snakehead::gc::detail::page_header));
#endif
}
extern "C" [[gnu::naked]] void mir_taken()
{
    __asm__(R"(
        pushq %rbp
        movq %rsp, %rbp
        pushq %rcx
        pushq %rdx
        pushq %rsi
        pushq %rdi
        pushq %r8
        pushq %r9
        pushq %r10
        pushq %r11
        subq $264, %rsp
        andq $-16, %rsp
        movups %xmm0, (%rsp)
        movups %xmm1, 16(%rsp)
        movups %xmm2, 32(%rsp)
        movups %xmm3, 48(%rsp)
        movups %xmm4, 64(%rsp)
        movups %xmm5, 80(%rsp)
        movups %xmm6, 96(%rsp)
        movups %xmm7, 112(%rsp)
        movups %xmm8, 128(%rsp)
        movups %xmm9, 144(%rsp)
        movups %xmm10, 160(%rsp)
        movups %xmm11, 176(%rsp)
        movups %xmm12, 192(%rsp)
        movups %xmm13, 208(%rsp)
        movq %rax, %rdi
        call mir_taken_cell
        movups (%rsp), %xmm0
        movups 16(%rsp), %xmm1
        movups 32(%rsp), %xmm2
        movups 48(%rsp), %xmm3
        movups 64(%rsp), %xmm4
        movups 80(%rsp), %xmm5
        movups 96(%rsp), %xmm6
        movups 112(%rsp), %xmm7
        movups 128(%rsp), %xmm8
        movups 144(%rsp), %xmm9
        movups 160(%rsp), %xmm10
        movups 176(%rsp), %xmm11
        movups 192(%rsp), %xmm12
        movups 208(%rsp), %xmm13
        leaq -64(%rbp), %rsp
        popq %r11
        popq %r10
        popq %r9
        popq %r8
        popq %rdi
        popq %rsi
        popq %rdx
        popq %rcx
        popq %rbp
        ret
    )");
}
// A step of the collector that is due, at a loop's head or a function's entry: the code goes on behind it with every register as it was. What it
// holds is on the C stack then, which is scanned. `end`: of its registers, the last that are in use. `saved`: the eight of the machine's that
// a call may change. One that held the place of a list's items is most often left over from the round before, and the list is there by itself;
// by that address alone the collector would take the items for anything, and look at each word (conservative::mark_range). So it does not see it
extern "C" [[gnu::used]] void mir_step_now([[maybe_unused]] Word* end, [[maybe_unused]] std::uint64_t* saved)
{
#if defined(SNAKEHEAD_GC_MINI)
    gc_point();
#else
    std::uint32_t hidden = 0;
    for (std::uint32_t i = 0; i < 8; i++)
        // (the last item's end too, which may be the next object's place)
        if (const auto of_items = [](std::uint64_t a) {
                const auto* const o = snakehead::gc::conservative::holder_of(a);
                return o != nullptr && o->type == &snakehead::detail::Buffer::gc_type;
            };
            of_items(saved[i]) || (of_items(saved[i] - 1) && snakehead::gc::conservative::object_of(saved[i]) == nullptr)) {
            saved[i] = ~saved[i];
            hidden |= 1u << i;
        }
    step_now(end);
    for (std::uint32_t i = 0; i < 8; i++)
        if ((hidden >> i & 1) != 0)
            saved[i] = ~saved[i];
#endif
}
extern "C" [[gnu::naked]] void mir_step_gc()
{
    __asm__(R"(
        pushq %rbp
        movq %rsp, %rbp
        pushq %rcx
        pushq %rdx
        pushq %rsi
        pushq %rdi
        pushq %r8
        pushq %r9
        pushq %r10
        pushq %r11
        subq $264, %rsp
        andq $-16, %rsp
        movups %xmm0, (%rsp)
        movups %xmm1, 16(%rsp)
        movups %xmm2, 32(%rsp)
        movups %xmm3, 48(%rsp)
        movups %xmm4, 64(%rsp)
        movups %xmm5, 80(%rsp)
        movups %xmm6, 96(%rsp)
        movups %xmm7, 112(%rsp)
        movups %xmm8, 128(%rsp)
        movups %xmm9, 144(%rsp)
        movups %xmm10, 160(%rsp)
        movups %xmm11, 176(%rsp)
        movups %xmm12, 192(%rsp)
        movups %xmm13, 208(%rsp)
        movq %rax, %rdi
        leaq -64(%rbp), %rsi
        call mir_step_now
        movups (%rsp), %xmm0
        movups 16(%rsp), %xmm1
        movups 32(%rsp), %xmm2
        movups 48(%rsp), %xmm3
        movups 64(%rsp), %xmm4
        movups 80(%rsp), %xmm5
        movups 96(%rsp), %xmm6
        movups 112(%rsp), %xmm7
        movups 128(%rsp), %xmm8
        movups 144(%rsp), %xmm9
        movups 160(%rsp), %xmm10
        movups 176(%rsp), %xmm11
        movups 192(%rsp), %xmm12
        movups 208(%rsp), %xmm13
        leaq -64(%rbp), %rsp
        popq %r11
        popq %r10
        popq %r9
        popq %r8
        popq %rdi
        popq %rsi
        popq %rdx
        popq %rcx
        popq %rbp
        ret
    )");
}
// Whether calls of the loop's function count for its unit, or go past the count
void mir_counts(const MirLoop* loop, bool counts)
{
    const FnCode* const code = loop->fn->jit;
    if (loop->pc != whole_pc || code == nullptr)
        return;
    const std::uint32_t at = code->at + (counts ? 0u : stencils[ST_WHOLE].hot);
    const_cast<FnCode*>(code)->entries[0].at = at;
    __atomic_store_n(&loop->fn->jit_code, static_cast<const unsigned char*>(cache.base + at), __ATOMIC_RELEASE);
}
// Nobody asks for a unit of this loop again: the baseline's code goes past the count at its head
void mir_quiet(const MirLoop* loop)
{
    const FnCode* const code = loop->fn->jit;
    if (loop->pc >= gen_pc || loop->pc == 0 || code == nullptr)
        return;
    bool own = false;
    for (const auto& l : code->loops)
        own = own || l.get() == loop;
    constexpr std::uint32_t size = 5;   // (jmp rel32)
    if (!own || stencils[ST_HEAD].hot < size)
        return;
    const std::uint32_t on_by = stencils[ST_HEAD].hot - size;
    unsigned char bytes[size] = {0xe9};
    std::memcpy(bytes + 1, &on_by, 4);
    const std::lock_guard<std::mutex> held(cache_lock);
    (void)put(code->entries[loop->pc].at, bytes, size);
}
int mir_hidden = 0;           // by how many frames that are not written frame_limit and frame_last are lowered now
Frame* unit_last = nullptr;   // the last frame that the functions' code under way may reach (unit.py, entry)

// The last that a way out of a function's code does, or of a call of one (docs/design/mir-functions.md, section 3): the registers `zero`
// get 0, the frames that were written count, and the status is given on. `info`: how many registers the innermost has, and 1 << 32 times
// those frames. `absent`: a function that has no code yet: asked for at its next call, or, if it will never have one, a failure
// The code and the cells that were given up while the VM ran for a unit, which may be that unit's own
struct {
    int depth = 0;
    bool deep = false;   // a unit is left because of that
    std::vector<std::pair<std::uint32_t, std::uint32_t>> code;
    std::vector<decltype(MirLoop::cells)> cells;
} mir_under_way;
void mir_free()
{
    if (mir_under_way.depth != 0)
        return;
    const std::lock_guard<std::mutex> held(cache_lock);
    for (const auto& [at, size] : mir_under_way.code)
        give_back(at, size);
    mir_under_way.code.clear();
    mir_under_way.cells.clear();
}
constexpr int mir_deep = 16;   // how often the VM may run for a unit within itself: each takes native stack

// The function without the types of its registers, for a frame whose registers are not written: the collector takes what it finds there for
// what it may be. Kept, as making one takes longer than most of what it is wanted for
const Func* mir_bare(const Func* f)
{
    static std::unordered_map<const Func*, std::unique_ptr<Func>> made;
    static const Func *last = nullptr, *bare = nullptr;
    if (f == last && bare->code == f->code)
        return bare;
    std::unique_ptr<Func>& p = made[f];
    if (p == nullptr || p->code != f->code) {
        p = std::make_unique<Func>();
        Func& top = *p;
        top.name = f->name;
        top.shown = f->shown;
        top.qualname = f->qualname;
        top.file = f->file;
        top.nregs = f->nregs;
        top.code = f->code;
        top.ncode = f->ncode;
        top.lines = f->lines;
        top.image = f->image;
        top.tb = f->tb;
    }
    last = f;
    bare = p.get();
    return bare;
}

// -- generators (unit.py, begin_gen) ----------------------------------------------------------------------------------------

constexpr std::uint64_t gen_ends = std::uint64_t{1} << 36, gen_other = std::uint64_t{1} << 35;   // in a status: it came to its end; no code for where it is
constexpr int mir_nested = 1000;   // (unit.py, NESTED)
static_assert(offsetof(GenObj, fn) == 8 && offsetof(GenObj, pc) == 16 && offsetof(GenObj, nregs) == 20 && offsetof(GenObj, send_reg) == 22 && offsetof(GenObj, state) == 24
              && offsetof(GenObj, exc) == 32 && offsetof(GenObj, caller_exc) == 40 && offsetof(GenObj, resumed_none) == 48 && G_CREATED == 0 && G_SUSPENDED == 1 && G_RUNNING == 2 && M_FOR == 1);
static_assert(offsetof(Func, gen_unit) == offsetof(Func, unit) + 32);   // (unit.py, resumes)
// A generator came to its end in its unit
extern "C" void mir_gen_end(GenObj* g)
{
    g->caller_exc = nullptr;
    finish_gen(g);
}
// Whether f has a unit, or gets one now
bool gen_wanted(const Func* f, Word* R)
{
    if (mir.after == 0 || snkmir_loop == nullptr || !on)
        return false;
    if (f->gen_loop == nullptr) {
        f->gen_loop = new MirLoop();   // (for as long as the function)
        f->gen_loop->fn = f;
        f->gen_loop->pc = gen_pc;
        f->gen_loop->left = mir.after;
    }
    MirLoop* const l = f->gen_loop;
    if (--l->left >= 0)
        return false;
    if (l->code != nullptr && l->fails >= 0) {   // (it was forgotten: what it calls is another now)
        l->fails = -1;
        if (l->notes != nullptr)
            std::memset(l->notes, 0, notes_each);
    }
    (void)optimise(R, nullptr, l);
    return f->gen_unit != nullptr;
}
}  // namespace
// Another thread of the program's goes on (threads.inc)
Units change_units(Units now)
{
    const Units was{unit_last, mir_hidden};
    unit_last = static_cast<Frame*>(now.last);
    frame_limit += mir_hidden - now.hidden;
    frame_last += mir_hidden - now.hidden;
    mir_hidden = now.hidden;
    return was;
}
// The generator from where it is to its next yield, by its unit: dynamic.inc, gen_next
int gen_run(void* gen, Word* base, const Word* sent, Word* v)
{
    auto* const g = static_cast<GenObj*>(static_cast<Object*>(gen));
    const Func* const f = g->fn;
    if (f->gen_unit == nullptr && !gen_wanted(f, base))
        return 0;
    if (base + 62 * (mir_nested + 2) > regs + SNAKEHEAD_VM_REGISTERS || nframes + 8 > frame_limit)
        return 0;
    Frame* const fr = &frames[nframes];
    Frame* const last = unit_last;
    unit_last = std::min(frame_last, fr + mir_nested);
    const GenState state = g->state;
    if (state == G_SUSPENDED && g->send_reg != 0xffff)
        g->regs()[g->send_reg].u = sent != nullptr ? sent->u : 0;
    g->resumed_none = sent == nullptr;
    g->state = G_RUNNING;
    g->caller_exc = ctx().handling;
    const MirWord got = reinterpret_cast<MirWord (*)(Word*, Frame*, GenObj*)>(const_cast<unsigned char*>(f->gen_unit))(base, fr, g);
    unit_last = last;
    if (got.done == 0 || got.done == gen_ends) {
        v->u = got.word;
        return 1;
    }
    f->gen_loop->elsewhere = got.done == gen_other;
    if (got.done == gen_other) {
        g->state = state;
        g->caller_exc = nullptr;
        return 0;
    }
    fr->base = base;
    fr->ret = 0;
    fr->mode = M_NEXT;
    fr->gen = g;
    fr->jret = nullptr;
    nframes++;   // (those above it were counted: mir_left)
    Frame& top = frames[nframes - 1];
    top.ip = top.fn->code + static_cast<std::uint32_t>(got.done);
    return (got.done & raised_bit) != 0 ? 3 : 2;
}
namespace {

// Whether a RESUME is of a generator that the VM has to run, which takes a loop of its own each time: the baseline's code has it go on in the one there is
bool mir_runs_apart(const Word* R, const std::uint32_t* ip)
{
    if ((ip[1] & 0x7f) == M_DROP)
        return false;
    const Object* o = R[opB(*ip)].p;
    if (is_dyniter_type(o->type)) {
        if (static_cast<const DynIter*>(o)->kind != DI_GEN)
            return false;
        o = static_cast<const DynIter*>(o)->src.p;
    }
    // (not while its unit is still to come)
    const MirLoop* const l = static_cast<const GenObj*>(o)->fn->gen_loop;
    return l != nullptr && (l->elsewhere || (l->code == nullptr && l->ask == nullptr && l->left > INT64_MAX / 2));
}
// RESUME of a generator or an iterator of dynamic code, for a loop (mode 1 or 6), or as it lets go of it (5)
void mir_step(Word* R, std::uint32_t ins, std::uint32_t how, Cell* cell)
{
    const std::uint32_t a = opA(ins);
    Object* o = R[opB(ins)].p;
    const bool iterates = is_dyniter_type(o->type);
    if (iterates && static_cast<DynIter*>(o)->kind == DI_GEN)
        o = static_cast<DynIter*>(o)->src.p;
    else if (iterates && (how & 0x7f) != M_DROP) {
        Word x;
        x.u = 0;
        const bool more = (how & 0x200) != 0 ? step_apart(static_cast<DynIter*>(o), &x) : dyn_step(static_cast<DynIter*>(o), &x);
        if (raised())
            return;
        R[a].u = more ? x.u : 0;
        R[a + 1] = wi(more ? 0 : 1);
        return;
    }
    R[a].u = 0;
    if ((how & 0x7f) == M_DROP) {
        if (o->type == &gen_class.gctype && static_cast<GenObj*>(o)->state != G_RUNNING)   // (a loop over it inside itself: left alone)
            close_dropped_gen(static_cast<GenObj*>(o));
        return;
    }
    Word x;
    x.u = 0;
    // (a generator that yields and gives what this place takes, as its registers have it: the code runs its unit itself)
    auto* const g = static_cast<GenObj*>(o);
    const bool raw = (how & 0x7f) == M_FOR && !iterates;
    if (g->fn->gen_unit != nullptr && (raw || yields_anys(o)))
        cell->place[0] = reinterpret_cast<std::uint64_t>(g->fn);
    bool more = gen_next(g, &x, nullptr, nullptr, raw);
    if (raised()) {
        if (!g->fn->file.empty() || !snakehead::raised_is<StopIteration>())
            return;
        (void)snakehead::take_raised();   // (map()'s or filter()'s function raised it: the iterator's end to a loop)
        x.u = 0;
        more = false;
    }
    R[a] = x;   // (at its end: what it returned)
    R[a + 1] = wi(more ? 0 : 1);
}

// A call that a unit asks the VM to make, for a function without one: 0, with the result in its register; 1 if it raised; 2, with nothing
// done, if the unit had better be left. `frame`: where the function's frame would be, had each unit under way written its own
// (`to` is 1: an operator's method said NotImplemented, which is behind the function's registers)
extern "C" std::int64_t mir_outside(Word* R, const std::uint32_t* ip, const Func* f, Frame* frame, MirLoop* loop, const Func* to)
{
    const bool declined = reinterpret_cast<std::uintptr_t>(to) == 1;
    if (declined) {
        to = nullptr;
        if (reinterpret_cast<const Descriptor*>(fields_of(R[f->nregs].p)[0].p) != &snakehead::dyn::not_implemented) {   // (another type)
            R[opA(*ip)] = R[f->nregs];
            return 0;
        }
    }
    const bool resumes = (*ip & 0xff) == RESUME;   // (`to` is its cell)
    if (to != nullptr && ((*ip & 0xff) == CALL || (*ip & 0xff) == CALLV || (*ip & 0xff) == CALLF) && (to->code[0] & 0xff) == GEN) {   // a generator: its arguments, and what the function value holds
        const bool value = (*ip & 0xff) == CALLF;
        const Word* const base = R + opA(*ip);
        GenObj* const g = new_gen(to);
        copy_words(g->regs(), base + (value ? 1 : 0), to->nparams);
        if (value) {
            auto* const o = static_cast<FnObj*>(base->p);
            for (std::uint32_t i = 0; i < o->ncap; i++)
                g->regs()[to->nparams + i] = o->caps()[i];
        }
        g->pc = 1;
        R[opA(*ip)] = wp(g);
        return 0;
    }
    if ((mir_under_way.depth >= mir_deep && !declined) || (to != nullptr && !resumes && !to->no_unit && to->unit == nullptr && (mir_pending(to) || ++loop->waits <= mir_waits))) {
        mir_under_way.deep = mir_under_way.depth >= mir_deep;
        return 2;
    }
    if (c_stack_low())
        return 1;
    if (mir.why)
        mir.ways[std::string(f->name) + " had the VM run " + std::string(to != nullptr && !resumes ? to->name : "an operation") + " at " + std::to_string(ip - f->code)]++;
    const std::uint32_t ins = *ip, a = opA(ins);
    const Image* const im = f->image;
    // (the frames that were not written count towards the recursion limit)
    const int hidden = static_cast<int>(frame - &frames[nframes]);
    if ((ins & 0xff) == RESUME && mir_runs_apart(R, ip) && --loop->thrown < 0) {   // (as if so many exceptions had left it: mir_pays)
        loop->fails = -1;
        loop->last = mir_raising;
        return 2;
    }
    Frame* const last = unit_last;
    mir_hidden += hidden;
    frame_limit -= hidden;
    frame_last -= hidden;
    const int limit = frame_limit;
    const auto shown = [&] {
        mir_hidden -= hidden;
        if (frame_limit == limit) {   // (else the program said how many there may be: sys.setrecursionlimit)
            frame_limit += hidden;
            frame_last += hidden;
        }
    };
    mir_under_way.depth++;
    Word v;
    v.u = 0;
    if ((ins & 0xff) == RESUME) {   // (an iterator, whose step may call functions of the program)
        const Func* const top = mir_bare(f);
        if (R + f->nregs > regs_used)
            regs_used = R + f->nregs;
        frames[nframes++] = Frame{top, ip + 2, R, 0, M_NEXT, nullptr};
        mir_step(R, ins, ip[1], const_cast<Cell*>(reinterpret_cast<const Cell*>(to)));
        nframes--;
        mir_under_way.depth--;
        shown();
        unit_last = last;
        return raised() ? 1 : 0;
    }
    const bool native = (ins & 0xff) == CALLN || (ins & 0xff) == TRUTH;
    if (native || (ins & 0xff) == DYN || (ins & 0xff) == QDYN || (ins & 0xff) == DYN2) {
        // (the arguments are copied behind the top frame's registers: behind this function's)
        const Func* const top = mir_bare(f);
        if (R + f->nregs > regs_used)
            regs_used = R + f->nregs;
        frames[nframes++] = Frame{top, ip + 2, R, 0, M_NEXT, nullptr};
        if (native) {   // (which puts its result there itself)
            if (((ins & 0xff) == CALLN ? h_calln(R, ins, im, ip, nullptr) : h_more(R, ins, im, ip, nullptr)) == 0)
                v = R[a];
            nframes--;
        } else {
        const std::uint32_t w = dyn_word(im, ip);
        Word two[2] = {R[opB(ins)], R[opC(ins)]};
        const bool pair = (ins & 0xff) == DYN2;
        if (declined) {   // (as operator_result)
            const auto what = static_cast<int>(w & 0xff), in = static_cast<int>(DOp::IAdd);
            v = dyn_binary(static_cast<DOp>(what >= in ? what - in : what), two[0], two[1], what >= in, 1);
        } else {
            const auto op = static_cast<DOp>(w & 0xff);
            Word* const x = pair ? two : R + opB(ins);
            const VClass* const c = op == DOp::GetAttr || op == DOp::SetAttr ? script_class(x[0]) : nullptr;   // (a property's function: h_attr)
            if (c == nullptr || !dyn_attr_fast(op, x, const_name(im, w >> 8), (ins & 0xff) == QDYN ? &im->qslots[ip[1]]->field : entry_at<FieldEntry>(ip + 2, c), &v))
                v = dyn_exec(op, const_name(im, w >> 8), x, pair ? 2 : opC(ins));
        }
        nframes--;
        }
    } else {
        Word* base = R + a;
        const FnObj* o = nullptr;
        if ((ins & 0xff) == CALLF) {
            o = static_cast<const FnObj*>(R[a].p);
            base++;
        }
        const int stop = nframes;
        if (push_frame(to, base, 0)) {
            if (o != nullptr)
                mir_closed(base, const_cast<FnObj*>(o));
            v = execute(stop);
        }
    }
    mir_under_way.depth--;
    shown();
    unit_last = last;
    if (raised())
        return 1;
    R[a] = v;
    return 0;
}

extern "C" std::uint64_t mir_left(Word* R, std::uint64_t zero, std::uint64_t info, std::uint64_t status, MirLoop* loop, const Func* absent)
{
    for (; zero != 0; zero &= zero - 1)
        R[std::countr_zero(zero)].u = 0;
    Word* const end = R + static_cast<std::uint32_t>(info);
    if (end > regs_used)
        regs_used = end;
    nframes += static_cast<int>(info >> 32);
    if (mir.why)
        mir.ways[std::string(loop->fn->name) + (loop->pc >= gen_pc ? "" : " at " + std::to_string(loop->pc)) + " left at " + std::to_string(static_cast<std::uint32_t>(status))
                 + ((status & raised_bit) != 0 ? " raising" : absent != nullptr ? " for " + std::string(absent->name) + (absent->no_unit ? ", never" : ", none yet") : "")]++;
    if (std::exchange(mir_under_way.deep, false)) {
    } else if (absent != nullptr) {
        if (absent->no_unit || absent->unit != nullptr || (loop->waits > mir_waits && !mir_pending(absent))) {
            loop->fails -= 64;
            loop->last = -1 - static_cast<std::int64_t>(static_cast<std::uint32_t>(status));
        } else if (absent->jit == nullptr) {
            absent->met = true;
            absent->countdown = 1;
        } else {
            for (const auto& l : absent->jit->loops)
                if (l->pc == whole_pc && l->code == nullptr) {
                    l->left = 0;
                    mir_counts(l.get(), true);
                }
        }
    }
    if (loop->fails < 0 && loop->pc == whole_pc) {   // (its next call from outside asks for another)
        loop->fn->unit = loop->fn->any_unit = nullptr;
        loop->left = 0;
        mir_counts(loop, true);
    } else if (loop->fails < 0 && loop->pc == gen_pc) {
        loop->fn->gen_unit = nullptr;
        loop->left = 0;
    }
    return status;
}
// A type as an Any: one object for all the code that names it
const void* mir_type_box(const Descriptor* d)
{
    static std::unordered_map<const Descriptor*, Object*> made;
    if (made.empty() && snakehead::gc::add_root_tracer([](Tracer& t, void*) noexcept {
            for (const auto& [of, o] : made)
                t.edge(o);
        }, nullptr) != snakehead::gc::Status::ok)
        vm_fatal("the JIT could not add its types' trace");
    Object*& o = made[d];
    if (o == nullptr)
        o = box_type(d).p;
    return o;
}
static_assert(align8(sizeof(FnObj)) == 64 && offsetof(FnObj, ncap) == 24 && offsetof(FnObj, loose) == 56 && offsetof(VTuple, tref) == 12 && TREF_UNKNOWN <= 0xFFFFFFFFu);   // (unit.py, makes_other)
// What the code needs to make an object itself, as new_object() and new_list() do (unit.py, cell and makes)
const void* mir_made(std::int64_t what, std::uint32_t n, const Image* im)
{
#if SNAKEHEAD_MIR_MAKES
    namespace gd = snakehead::gc::detail;
    using List = ListObject<Word>;
    static_assert(snakehead::gc::page_size == 0x10000 && gd::page_header == 0x630 && offsetof(gd::PageHeader, alloc) == 0x28 && snakehead::gc::alignment == 16);
    static_assert(sizeof(gd::SizeClass) == 24 && offsetof(gd::SizeClass, limit) == 8 && offsetof(gd::SizeClass, free) == 16);
    static_assert(offsetof(gd::State, sweeping) == offsetof(gd::State, marking) + 1 && offsetof(gd::State, marking) % 8 == 0);
    static_assert(sizeof(List) == 40 && snakehead::detail::buffer_header == 16 && align8(sizeof(VObj)) == 16);
    // (the code takes cells of whole pairs of words, though there are smaller ones, in steps of cell_step: as jit.inc's in_cell)
    const auto cells_of = [](std::size_t pairs) -> const void* { return &snakehead::gc::current_heap().state.classes[snakehead::gc::small_class(16 * pairs)]; };
#endif
    static const std::uint64_t none[3] = {};   // (no cell is free: the VM makes it)
    switch (what) {
    case 0: return &im->classrefs[n].vc->gctype;
    case 2: return list_type_of(static_cast<int>(n));
    case 3: return &snakehead::detail::Buffer::gc_type;
    case 5: case 6: {
        const auto of = static_cast<std::int32_t>(n);
        const Descriptor* const d = of < 0 ? type_ref(of) : im->classrefs[n].desc;
        return what == 5 ? static_cast<const void*>(d) : mir_type_box(d);
    }
    case 7: return function_value(im->funcrefs[n]);
    case 8: return reinterpret_cast<const void*>(std::uint64_t{tref_of(im, n)} << 32);
    case 10: return box_type(&snakehead::dyn::omitted).p;   // (one object, kept)
    case 12: return &range_class.gctype;
    case 16: return &dyniter_classes[6].gctype;   // (unit.py, RANGE_STEPS)
    case 13: {   // (inline.py, by_name: the method that this name means for the class's objects, or no object's type)
        const VClass* const c = im->classrefs[n >> 20].vc;
        const Func* const f = im->funcs[n & 0xFFFFF];
        // (an operator's: operator_method)
        const bool operates = std::string_view(f->name).substr(f->name.rfind('.') + 1).starts_with("__");
        if (c == nullptr || c->image == nullptr || (operates && snakehead::dyn::of_declining_module(c->descp)) || snakehead::load(c->hides) || hidden_methods(c) || called_method(c, std::string_view(f->name).substr(f->name.rfind('.') + 1)) != f
            || (direct_flags(f, f->nparams, 1) & ~(D_BOX | D_CONVERT)) != D_DIRECT || f->rtype == 0)
            return none;
        return &c->gctype;
    }
    case 14: return reinterpret_cast<const void*>(mir_epoch);
    case 15: return &typebox_class.gctype;
    case 9: init_tuple_class(); return &tuple_class.gctype;
    default: break;
    }
#if SNAKEHEAD_MIR_MAKES
    {
        if (what == 4)
            return cells_of(n + 1);
        if (what == 11) {   // (the class of objects is made ready with the first)
            static_assert(offsetof(DynIter, count) == 16 && offsetof(DynIter, mode) == 52);
            if (sizeof(DynIter) != 64)   // (for a program that holds the VM it has one word more)
                return none;
            for (const DynIterKind kind : {DI_SEQ, DI_RANGE})
                if (const DynIterName c = dyniter_name(kind); dyniter_classes[c.at].gctype.trace == nullptr)
                    (void)new_dyniter_of(dyniter_classes[c.at], c.name, wp(nullptr), kind, 0);
            return cells_of(64 / 16);
        }
        const VClass* const c = im->classrefs[n & 0xFFFFF].vc;
        const std::size_t fields = n >> 20;
        if (c != nullptr && !c->exception && c->field_offset == 16 && c->fields.size() == fields && !c->gctype.rescan && c->gctype.finalize == nullptr)
            return cells_of((16 + 8 * fields + 15) / 16);
    }
#endif
    return none;
}
// A typed tuple as an Any
extern "C" std::uint64_t mir_box_typed(Object* o, std::uint64_t type, const Func* f) { return box_as(wp(o), f->image, static_cast<std::uint32_t>(type)).u; }
struct MirFloat {
    double value;
    std::uint64_t done;
};
// tuple(x) of a list of Anys, its word; 0: it is another, or the collector marks
extern "C" std::uint64_t mir_tuple_of(std::uint64_t of)
{
    Word x;
    x.u = of;
    if (!anyw::is_ref(x) || x.p->type != &ListObject<Word>::gc_type || mir_marks())
        return 0;
    const auto* const xs = reinterpret_cast<const WordList*>(x.p);
    if (mir_is_held(xs) || xs->size > 1 << 20)
        return 0;
    Object* const to = new_tuple(static_cast<std::uint32_t>(xs->size), TREF_ANY);
    if (mir_marks())   // (it began just now)
        return 0;
    mir_words(&fields_of(to)[0].u, xs->data, xs->size);
    return wp(to).u;
}
// What a walk reads in the code itself (unit.py, walks): in a dict, of whatever keys, its entries as a list has its items, how many live, and in an entry its key,
// its value and whether it is there
template <class D>
constexpr bool mir_walkable(std::size_t size)
{
    using T = decltype(D::table);
    using E = typename T::Entry;
    return offsetof(D, table) == 8 && offsetof(T, entries) == 0 && offsetof(T, used) == 64 && sizeof(E) == size && offsetof(E, value) == 8 && offsetof(E, live) == 16;
}
static_assert(sizeof(void*) != 8 || (mir_walkable<VDictS>(24) && mir_walkable<VDictI>(24) && mir_walkable<VDictA>(32)));
// A step of the native dict.walk: {2: there is an entry, 0: none is left, 4: it would raise, and nothing was done; the place behind it}. The key is in a[5], the
// value in a[6]
extern "C" MirWord mir_walk(Word* a, Object* d, Word at, Word left, Word size)
{
    const auto step = [&](const auto& t, const auto& key_word) -> MirWord {
        if (static_cast<std::int64_t>(t.used) != iv(size).value()) [[unlikely]]
            return {4, 0};
        std::size_t i = std::max(static_cast<std::size_t>(iv(at).value()), t.front);
        const std::size_t n = t.entries.size();
        const auto* const all = t.entries.begin();
        while (i < n && !all[i].live)
            ++i;
        if (i >= n)
            return {0, at.u};
        if (iv(left).value() == 0) [[unlikely]]
            return {4, 0};
        a[5] = key_word(all[i].key);
        a[6] = all[i].value;
        return {2, wi(static_cast<std::int64_t>(i) + 1).u};
    };
    if (is_dict_s(d))
        return step(static_cast<VDictS*>(d)->table, [](const str& k) { return of_str(k); });
    if (d->type == &VDictA::gc_type || is_a_dict(d))
        return step(static_cast<VDictA*>(d)->table, [](const AnyKey& k) { return k.w; });
    return step(static_cast<VDictI*>(d)->table, [](Int k) { return wI(k); });
}
// APPEND and SHARE
extern "C" MirWord mir_append(Word s, Word room, Word piece)
{
    const Word r = str_append(s, piece, room);
    return {r.u, room.u};
}
extern "C" void mir_share(Word s, Word room) { str_share(s, room); }
extern "C" std::uint64_t mir_new_set() { return wp(new_set()).u; }
static_assert(SF_USED == 2);   // (unit.py, length: behind the 16 bytes that an object begins with)
// x ** y where nothing can be raised
extern "C" MirFloat mir_pow(double x, double y)
{
    if (!std::isfinite(x) || !std::isfinite(y))
        return {0, 0};
    const double r = snakehead::library_pow(x, y);   // (as fpow)
    return {r, std::isfinite(r) ? 1u : 0u};
}
// ... and where y is a constant 2: the compiler asks for it
extern "C" MirFloat mir_square(double x)
{
    const double r = snakehead::squared(x);
    return {r, std::isfinite(r) ? 1u : 0u};
}
// int.bit_length() of a small one; 1: it is large
extern "C" std::uint64_t mir_bits(std::uint64_t x)
{
    const auto v = static_cast<std::int64_t>(x) >> 1;
    return (x & 1) != 0 ? 1 : static_cast<std::uint64_t>(std::bit_width(static_cast<std::uint64_t>(v < 0 ? -v : v))) << 1;
}
extern "C" std::uint64_t mir_random() { return static_cast<std::uint64_t>(wI(snakehead::random::word()).u); }
// int(x), if that is a small one
extern "C" MirWord mir_to_int(double x)
{
    if (!(x > -4e18 && x < 4e18))
        return {0, 0};
    return {static_cast<std::uint64_t>(static_cast<std::int64_t>(x)) << 1, 1};
}
// [x] * n, into the list that was just made
extern "C" std::uint64_t mir_fill(WordList* xs, std::uint64_t x, std::uint64_t times, const snakehead::gc::Type* type)
{
    const auto n = static_cast<std::int64_t>(times) >> 1;
    if ((times & 1) != 0 || n <= 0 || n > 256 || xs->size != 0 || xs->room != 0 || xs->type != type || mir_marks())
        return 0;
    void* const q = snakehead::allocate(snakehead::detail::buffer_header + static_cast<std::size_t>(n) * 8);
    *static_cast<const snakehead::gc::Type**>(q) = &snakehead::detail::Buffer::gc_type;
    adopt_new(q);
    xs->data = reinterpret_cast<std::uint64_t*>(static_cast<char*>(q) + snakehead::detail::buffer_header);
    xs->size = xs->room = n;
    xs->block = static_cast<Object*>(q);
    std::fill_n(xs->data, n, x);
    return 1;
}
// An iterator of dynamic code as the code reads it (unit.py, steps)
static_assert(offsetof(DynIter, src) == 8 && offsetof(DynIter, index) == 24 && offsetof(DynIter, stop) == 32 && offsetof(DynIter, step) == 40 && offsetof(DynIter, kind) == 48
              && offsetof(DynIter, back) == 56 && DI_RANGE == 4 && DI_SEQ == 0);
// What the code names (unit.py, PLACES)
const void* mir_place(std::int64_t which, MirLoop* loop)
{
    switch (which) {
    case 0: return &snakehead::detail::interrupt_state;
#if defined(SNAKEHEAD_GC_MINI)
    case 1: return &never_due;
#elif defined(SNAKEHEAD_GC_STRESS)
    case 1: return &always_due;
#else
    case 1: return &snakehead::gc::current_heap().state.to_step;
#endif
    case 2: return &loop->fails;
    case 3: return &mir.count;
#if defined(SNAKEHEAD_GC_MINI)
    case 4: return &never_marks;
#else
    case 4: return &snakehead::gc::current_heap().state.marking;
#endif
    case 5: {
        static const void* const words = &ListObject<Word>::gc_type;
        return &words;
    }
    case 6: return &loop->last;
    case 7: return &nframes;
    case 8: return &frame_last;
    case 9: return regs + SNAKEHEAD_VM_REGISTERS;
    case 10: return &regs_used;
    case 11: case 12: return reinterpret_cast<const void*>(mir.why ? &mir_do_counted : &mir_do);
    case 13: return &unit_last;
    case 14: return reinterpret_cast<const void*>(&mir_left);
    case 15: return loop;
    case 16: return reinterpret_cast<const void*>(&mir_unbox);
    case 17: return reinterpret_cast<const void*>(&mir_shade);
    case 18: return reinterpret_cast<const void*>(&mir_eqt);
    case 19: return &StrObject::gc_type;
    case 20: case 26: return reinterpret_cast<const void*>(mir.why ? &mir_dyn_counted : &mir_dyn);
    case 21: return reinterpret_cast<const void*>(&mir_target);
    case 22: return reinterpret_cast<const void*>(&mir_param);
    case 23: return reinterpret_cast<const void*>(&mir_box);
    case 24: return &mir_epoch;
    case 29: return reinterpret_cast<const void*>(&mir_records);
    case 28: return reinterpret_cast<const void*>(&mir_outside);
    case 27: return reinterpret_cast<const void*>(&mir_closed);
    case 25: return &fn_class_gctype();
    case 30: return mir_notes(loop);
    case 31: return reinterpret_cast<const void*>(&mir_object_target);
    default:
        if (which >= std::int64_t{1} << 44)
            return mir_made((which >> 40) - 16, static_cast<std::uint32_t>(which), loop->fn->image);
        if (which >= std::int64_t{1} << 43) {
            auto& c = loop->cells[which];
            if (c == nullptr)
                c = std::make_unique<Cell>();
            return c.get();
        }
        if (which >> 39 == 1) {   // (unit.py, SPLICES)
            static constexpr auto splices = mir_splices_of(std::make_index_sequence<32>());
            return reinterpret_cast<const void*>(splices[static_cast<std::size_t>(which & 31)]);
        }
        if (which >= std::int64_t{1} << 42)
            return &loop->fn->image->funcs[static_cast<std::size_t>(which - (std::int64_t{1} << 42))]->unit;
        // a function (of the image, or the loop's own) or a word of its code (inline.py)
        if (which >= std::int64_t{1} << 40) {
            const std::int64_t k = (which >= std::int64_t{1} << 41 ? which >> 20 : which) & 0xFFFFF;
            const Func* const f = k == 0xFFFFF ? loop->fn : loop->fn->image->funcs[static_cast<std::size_t>(k)];
            return which >= std::int64_t{1} << 41 ? static_cast<const void*>(f->code + (which & 0xFFFFF)) : f;
        }
        if (which >= 60 && which < 100) {   // (unit.py, QUICK)
            static const void* const quick[] = {reinterpret_cast<const void*>(&mir_slice), reinterpret_cast<const void*>(&mir_copy), reinterpret_cast<const void*>(&mir_extend),
                                                reinterpret_cast<const void*>(&mir_set_slice), reinterpret_cast<const void*>(&mir_pop), reinterpret_cast<const void*>(&mir_insert), reinterpret_cast<const void*>(&mir_method),
                                                &dyniter_classes[0].gctype, &gen_class.gctype, reinterpret_cast<const void*>(&mir_gen_end), &handling_here,
                                                reinterpret_cast<const void*>(&mir_box_typed), reinterpret_cast<const void*>(&mir_pow), reinterpret_cast<const void*>(&mir_to_int), reinterpret_cast<const void*>(&mir_bits),
                                                reinterpret_cast<const void*>(&mir_random), reinterpret_cast<const void*>(&mir_step_gc), reinterpret_cast<const void*>(&mir_fill), reinterpret_cast<const void*>(&mir_taken), reinterpret_cast<const void*>(&mir_splice),
                                                reinterpret_cast<const void*>(&mir_tuple_of), reinterpret_cast<const void*>(&mir_new_set), &set_class.gctype, reinterpret_cast<const void*>(&mir_square), reinterpret_cast<const void*>(&mir_walk),
                                                reinterpret_cast<const void*>(&mir_append), reinterpret_cast<const void*>(&mir_share), &VDictA::gc_type, dict_a_strs(), reinterpret_cast<const void*>(&mir_set_add)};
            if (which == 90)   // (unit.py, THROWN)
                return &loop->thrown;
            return quick[which - 60];
        }
        if (which < 60)
            return &loop->seen[which - 32];
        if (which >= 1 << 20)
            return &loop->fn->image->consts[static_cast<std::size_t>(which - (1 << 20))];
        return loop->fn->image->globals[static_cast<std::size_t>(which - 100)];
    }
}

// The compiler's thread: one, started at the first request and never ended nor waited for: the process ends without it (it writes nothing of the VM's, and the compiler
// has nothing that is taken down at the end: shim.cpp). What it has is never destroyed
struct MirWorker {
    std::mutex lock;
    std::condition_variable asked, answered;
    std::deque<std::shared_ptr<MirAsk>> asks;
    bool started = false;
    // (the thread's own)
    std::vector<long> images;   // the compiler's numbers for them
    std::unique_ptr<std::int64_t[]> out{new std::int64_t[mir_room]};   // (not cleared: its pages cost nothing until they are used)

    void compile(MirAsk& a)
    {
        const std::uint64_t t0 = mir_now();
        if (!a.bytes.empty()) {
            images.push_back(snkmir_open(a.bytes.data(), a.bytes.size()));
            a.opened = mir_now() - t0;
        }
        const long image = images[static_cast<std::size_t>(a.image)];
        if (image < 0) {
            std::strcpy(a.said, "an image that the compiler cannot read");
            return;
        }
        const std::uint64_t t1 = mir_now();
        if (!a.notes.empty())
            snkmir_note(image, a.notes.data(), a.notes.size());
        const long n = snkmir_loop(image, a.name.data(), a.name.size(), a.head, a.held.data(), a.held.size(), a.fail, a.every, a.regs, a.lose, a.layout, a.known.data(), a.known.size(),
                                   out.get(), mir_room, a.said, sizeof a.said);
        if (n > 0) {
            const std::size_t places = static_cast<std::size_t>(out[4]), from = 5 + 2 * places, records = static_cast<std::size_t>(out[n - 1]),
                size = static_cast<std::size_t>(n) - 1 - records - from;
            a.guards = out[0], a.unit = out[1], a.form = out[2], a.anys = out[3];
            for (std::size_t i = 0; i < places; i++)
                a.places.emplace_back(out[5 + 2 * i], out[6 + 2 * i]);
            a.recorded.assign(&out[from + size], &out[from + size + records]);
            a.code.resize(size);
            for (std::size_t i = 0; i < size; i++)
                a.code[i] = static_cast<unsigned char>(out[from + i]);
        }
        a.ns = mir_now() - t1;
    }
    static void* run(void* self)
    {
        auto& w = *static_cast<MirWorker*>(self);
        std::unique_lock<std::mutex> held(w.lock);
        for (;;) {
            w.asked.wait(held, [&] { return !w.asks.empty(); });
            const std::shared_ptr<MirAsk> a = std::move(w.asks.front());
            w.asks.pop_front();
            held.unlock();
            w.compile(*a);
            held.lock();
            a->done.store(true, std::memory_order_release);
            w.answered.notify_all();
            held.unlock();
            if (snkmir_tidy != nullptr)
                snkmir_tidy();
            held.lock();
        }
        return nullptr;
    }
    // Whether there is a thread for it
    bool give(std::shared_ptr<MirAsk> a)
    {
        const std::lock_guard<std::mutex> held(lock);
        if (!started) {
            pthread_attr_t attr;
            pthread_attr_init(&attr);
            pthread_attr_setstacksize(&attr, std::size_t{16} << 20);   // (some of its passes recurse)
            pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
            // (the program's signals go to the program)
            sigset_t all, before;
            sigfillset(&all);
            for (const int s : {SIGSEGV, SIGBUS, SIGFPE, SIGILL, SIGABRT, SIGTRAP})
                sigdelset(&all, s);
            pthread_sigmask(SIG_SETMASK, &all, &before);
            pthread_t t;
            started = pthread_create(&t, &attr, &run, this) == 0;
            pthread_sigmask(SIG_SETMASK, &before, nullptr);
            pthread_attr_destroy(&attr);
            if (!started)
                return false;
        }
        asks.push_back(std::move(a));
        asked.notify_one();
        return true;
    }
    void wait(const MirAsk& a)
    {
        std::unique_lock<std::mutex> held(lock);
        answered.wait(held, [&] { return a.done.load(std::memory_order_acquire); });
    }
};
MirWorker& mir_worker()
{
    static auto* const w = new MirWorker();
    return *w;
}

// Whether a unit of f is being made
bool mir_pending(const Func* f)
{
    if (f->jit != nullptr)
        for (const auto& l : f->jit->loops)
            if (l->pc == whole_pc)
                return l->ask != nullptr;
    return false;
}

// Which image it is, for a request, which has its bytes with it where the compiler has not seen it; -1: none for it
long mir_image(const Image* im, std::vector<std::uint8_t>& bytes)
{
    for (const auto& [i, number] : mir.images)
        if (i == im)
            return number;
    // (the compiler knows a function by its place in the image: each one that is called has to be that one, not another image's of its name)
    bool own = im->bytes != nullptr;
    std::unordered_map<std::string_view, const Func*> by_name;
    for (const Func* f : im->funcs)
        by_name[f->name] = f;
    for (const Func* f : im->funcrefs)
        if (const auto it = f == nullptr ? by_name.end() : by_name.find(f->name); it != by_name.end() && it->second != f)
            own = false;
    // (as the compiler wrote it: the interpreter has made a QDYN of a DYN where it ran)
    bytes.assign(im->bytes, im->bytes + (own ? im->nbytes : 0));
    for (const Func* f : im->funcs) {
        const auto* const at = reinterpret_cast<const std::uint8_t*>(f->code);
        if (!own || at < im->bytes || at >= im->bytes + im->nbytes)
            continue;
        auto* const code = reinterpret_cast<std::uint32_t*>(bytes.data() + (at - im->bytes));
        for (std::uint32_t pc = 0; pc < f->ncode; pc += 1 + words_after(static_cast<Op>(f->code[pc] & 0xff)))
            if ((f->code[pc] & 0xff) == QDYN) {
                code[pc] = (code[pc] & ~std::uint32_t{0xff}) | DYN;
                code[pc + 1] = dyn_word(im, f->code + pc);
            }
    }
    long number = own ? 0 : -1;
    for (const auto& [i, before] : mir.images)
        number += own && before >= 0;
    mir.images.emplace_back(im, number);
    if (mir.why && number < 0)
        mir_say("mir: an image that the compiler cannot read");
    return number;
}

// Where the fields of an object start, if that is the same for all but exceptions (whose classes the compiler knows by their bases), and
// for tuples; 0: it is not (a host's class). And 65536 times where a class has its set_slot
long mir_layout()
{
    const std::size_t plain = align8(sizeof(VObj));
    for (const auto& [name, c] : linker.classes)
        if (!c->exception && c->field_offset != plain)
            return 0;
    static_assert(align8(sizeof(VTuple)) == align8(sizeof(VObj)) && offsetof(VClass, set_slot) < 65536);
    static_assert(sizeof(Frame) == 48 && offsetof(Frame, ip) == 8 && offsetof(Frame, base) == 16 && offsetof(Frame, ret) == 24 && offsetof(Frame, mode) == 26
                  && offsetof(Frame, gen) == 32 && offsetof(Frame, jret) == 40);   // (unit.py, write_frames)
    static_assert(offsetof(VClass, vtable) < 65536 && offsetof(Func, unit) < 32768 && offsetof(Func, unit_form) == offsetof(Func, unit) + 16 && offsetof(Func, any_unit) == offsetof(Func, unit) + 24);
    static_assert(align8(sizeof(VObj)) < 256 && align8(sizeof(GenObj)) < 256);
    return static_cast<long>(plain | align8(sizeof(GenObj)) << 8 | offsetof(VClass, set_slot) << 16 | offsetof(VClass, vtable) << 32 | offsetof(Func, unit) << 48);
}

// An instruction that the code of a loop has the VM do (unit.py, HELPED): 1 if it raised. None of them runs code of the program or takes a
// step of the collector
extern "C" std::int64_t mir_do(Word* R, const std::uint32_t* ip, const Func* f)
{
    const std::uint32_t ins = *ip, a = opA(ins), b = opB(ins);
    const Image* const im = f->image;
    switch (static_cast<Op>(ins & 0xff)) {
    case NEW: R[a] = wp(new_object(im->classrefs[opBx(ins)].vc)); return 0;
    case NEWLIST: {
        // (as the code makes one, not with its items in its own cell: the allocation finds free cells of these sizes for the code's next)
        const std::uint32_t kind = ip[1], n = opC(ins);
        if (SNAKEHEAD_MIR_MAKES && (kind <= 2 || kind == 4) && !mir_marks()) {
            WordList* const xs = mir_new_list(list_type_of(static_cast<int>(kind)), n);
            if (!mir_marks()) {   // (nor did a mark begin just now)
                mir_words(xs->data, &R[b].u, n);
                R[a] = wp(reinterpret_cast<Object*>(xs));
                return 0;
            }
        }
        return static_cast<std::int64_t>(h_more(R, ins, im, ip, nullptr));
    }
    case NEWTUP: return static_cast<std::int64_t>(h_newtup(R, ins, im, ip, nullptr));
    case STRLEN: return static_cast<std::int64_t>(h_strlen(R, ins, im, ip, nullptr));
    case SGET: return static_cast<std::int64_t>(h_sget(R, ins, im, ip, nullptr));
    case CONCAT: return static_cast<std::int64_t>(h_concat(R, ins, im, ip, nullptr)) != 0 || raised() ? 1 : 0;
    case EQS: return static_cast<std::int64_t>(h_eqs(R, ins, im, ip, nullptr));
    case NES: return static_cast<std::int64_t>(h_nes(R, ins, im, ip, nullptr));
    case DGET: return static_cast<std::int64_t>(h_dget(R, ins, im, ip, nullptr));
    case DSET: return static_cast<std::int64_t>(h_dset(R, ins, im, ip, nullptr)) != 0 || raised() ? 1 : 0;
    case DIN: return static_cast<std::int64_t>(h_din(R, ins, im, ip, nullptr));
    case LIN: return static_cast<std::int64_t>(h_whole<op_lin>(R, ins, im, ip, nullptr));
    case ISINST: return static_cast<std::int64_t>(h_isinst(R, ins, im, ip, nullptr));
    case POWF: return static_cast<std::int64_t>(h_powf(R, ins, im, ip, nullptr));
    case EQT: return static_cast<std::int64_t>(h_eqt(R, ins, im, ip, nullptr));
    case CALLN: return static_cast<std::int64_t>(h_calln(R, ins, im, ip, nullptr));
    case LAPPEND: case LAPPENDI: case LAPPENDF: case LAPPENDB: case LAPPENDR: return static_cast<std::int64_t>(h_append(R, ins, im, ip, nullptr));
    case F2I: {
        const Word v = wI(to_int(R[b].f));
        if (raised())
            return 1;
        R[a] = v;
        return 0;
    }
    case ABSI: {
        const Word v = wI(abs_int(iv(R[b])));
        if (raised())
            return 1;
        R[a] = v;
        return 0;
    }
    case BOX: return static_cast<std::int64_t>(h_box(R, ins, im, ip, nullptr));
    case TOSTR: {   // (a small int's digits, written in place)
        if (im->types[ip[1]].tag != T_INT || (R[b].u & 1) != 0)
            return static_cast<std::int64_t>(h_more(R, ins, im, ip, nullptr));
        char digits[24];
        const auto done = std::to_chars(digits, digits + sizeof digits, R[b].i >> 1);
        R[a] = of_str(str(std::string_view(digits, static_cast<std::size_t>(done.ptr - digits))));
        return 0;
    }
    case JOIN: {
        char text[256];
        std::size_t size = 0;
        for (std::uint32_t i = 0; i < opC(ins); i++) {
            const std::string_view piece = as_str(R[b + i]).view();
            if (piece.size() > sizeof text - size)
                return static_cast<std::int64_t>(h_more(R, ins, im, ip, nullptr));
            if (!piece.empty())
                std::memcpy(text + size, piece.data(), piece.size());
            size += piece.size();
        }
        R[a] = of_str(str(std::string_view(text, size)));
        return raised() ? 1 : 0;
    }
    case BIND: case BINDV: {
        Object* const self = R[b].p;
        R[a] = wp(new_fn((ins & 0xff) == BIND ? im->funcrefs[ip[1]] : class_of(self)->vtable[ip[1]], self, 0));
        return 0;
    }
    default: return static_cast<std::int64_t>(h_more(R, ins, im, ip, nullptr));
    }
}

// (,why: which instructions it did, for which functions, and how often)
extern "C" std::int64_t mir_do_counted(Word* R, const std::uint32_t* ip, const Func* f)
{
    mir.ways[std::string(f->name) + " had the VM do " + std::to_string(ip - f->code) + ", " + std::to_string(*ip & 0xff)]++;
    return mir_do(R, ip, f);
}

// The code at hand is the loop's from now on, or again: what enters it, or null if that is for other code alone
const void* mir_on(MirLoop* loop)
{
    const Func* const fn = loop->fn;
    loop->fails = mir_fails;
    loop->thrown = mir.throws;
    loop->since = mir_now();
    loop->asked = false;
    loop->code = cache.base + loop->at;
    loop->left = -1;
    if (loop->pc == gen_pc)
        fn->gen_unit = cache.base + loop->at;
    if (loop->pc == whole_pc) {
        fn->unit = cache.base + loop->at + static_cast<std::uint32_t>(loop->unit);   // (behind the way in from the VM)
        fn->any_unit = loop->anys != 0 ? cache.base + loop->at + loop->anys : nullptr;
    }
    if ((loop->unit >> 32) != 0) {   // (too small to be worth the way in: for the code of others alone)
        loop->left = INT64_MAX;
        mir_counts(loop, false);
        return nullptr;
    }
    return loop->code;
}
// Whether what the code met is a reason for another: a number among the Anys, or that an UNBOX met objects of one type alone. Objects, None and bools
// at places that are read as Anys are none (unit.py, step: they change no type)
bool mir_useful(const MirLoop* loop)
{
    for (std::size_t i = 0; i < loop->recorded.size(); i++)
        if (loop->seen[i] != not_seen && static_cast<std::uint64_t>(loop->seen[i]) >> 48 != 0)
            return true;
    for (const auto& [which, c] : loop->cells) {
        bool there = false;
        for (std::size_t i = 0; i < loop->known.size(); i += 2)
            there = there || loop->known[i] == ((which & 0x1fffffff) | std::int64_t{1} << 44);
        if (!there && which >> 43 == 1 && (which >> 29 & 1) == 0 && c->place[0] != 0 && c->place[0] >> 48 == 0 && c->place[1] == 0)
            return true;
    }
    return false;
}
// What the baseline met that the compiler was not told yet: of this function, and of those that ran half as often as a unit takes, as they may go into it
void mir_gather(const Func* fn, std::vector<std::int64_t>& out)
{
    const Image* const im = fn->image;
    for (std::size_t i = 0; i < im->funcs.size(); i++) {
        const Func* const f = im->funcs[i];
        if (f->jit == nullptr || f->jit->notes.empty())
            continue;
        bool often = f == fn;
        for (const auto& l : f->jit->loops)
            often = often || l->code != nullptr || l->ask != nullptr || l->left == INT64_MAX || l->left < static_cast<std::int64_t>(mir.after / 2);
        if (!often)
            continue;
        for (MirNote& n : f->jit->notes) {
            if (n.sent)
                continue;
            const std::uint64_t first = n.cell != nullptr ? n.cell->place[0] : 0, second = n.cell != nullptr ? n.cell->place[1] : 0;
            std::uint64_t word;
            if (n.any) {   // (None and bools say little: the next is often another. Of an object it is enough that it is one)
                if (first < 8)
                    continue;
                word = first >> 48 != 0 ? first : 4096;
            } else {
                word = n.sure != 0 && first == 0 ? n.sure : n.sure == 0 && second == 0 ? first & 0xffffffffffff : 0;
                if (word == 0)
                    continue;
            }
            n.sent = true;
            out.insert(out.end(), {static_cast<std::int64_t>(i), n.any ? std::int64_t{n.pc} : std::int64_t{n.pc} | std::int64_t{1} << 44, static_cast<std::int64_t>(word)});
        }
    }
}
// Whether code that exceptions leave is worth having: each of them costs the way out, the search for who handles it and the way in again, where the
// baseline's code goes on sooner
bool mir_pays(const MirLoop* loop)
{
    if (mir.throws != mir_throws)   // (a test: each second time it does)
        return ++mir.answers % 2 == 0;
    return (mir_now() - loop->since) / static_cast<std::uint64_t>(mir_throws) >= mir_apart;
}
// The code is given up for good: the baseline's runs, and nobody asks for another
void mir_give_up(MirLoop* loop)
{
    loop->code = nullptr;
    if (loop->pc == gen_pc)
        loop->fn->gen_unit = nullptr;
    if (loop->pc == whole_pc) {
        loop->fn->unit = loop->fn->any_unit = nullptr;
        loop->fn->no_unit = true;
        mir_counts(loop, false);
    }
    mir_under_way.code.emplace_back(loop->at, loop->size);
    loop->size = 0;
    mir_free();
    loop->asked = true;
    loop->left = INT64_MAX;
    mir_quiet(loop);
    mir.worse++;
    if (mir.why)
        mir_say("mir: " + std::string(loop->fn->name) + " at " + std::to_string(static_cast<std::int32_t>(loop->pc)) + ": given up, exceptions or generators leave it too often");
}
const void* mir_take(MirLoop* loop);
const void* mir_optimise(Word* R, MirLoop* loop)
{
    if (loop->ask != nullptr) {
        MirAsk& a = *loop->ask;
        // (each time twice as long until the next question: so it comes late by no more than what it took)
        loop->left = a.again = std::min(a.again * 2, mir_seldom);
        if (!a.done.load(std::memory_order_acquire) || a.polls++ < mir.late)
            return nullptr;
        const bool changed = mir.late > 0 && ++mir.answers % 3 == 0;
        if (!changed && a.epoch == mir_epoch && a.layout == mir_layout())
            return mir_take(loop);
        mir.stale++;   // (something that it took for true is another now: once more)
        loop->ask.reset();
        loop->asked = false;
    }
    if (loop->code != nullptr && loop->fails < 0 && loop->last == mir_raising) {
        if (mir_pays(loop))
            return mir_on(loop);
        mir_give_up(loop);
        return nullptr;
    }
    if (const auto at = static_cast<std::size_t>(std::find(loop->recorded.begin(), loop->recorded.end(), loop->last) - loop->recorded.begin());
        loop->code != nullptr && loop->fails < 0 && at < loop->recorded.size() && loop->notes != nullptr && loop->notes[at] != 0 && loop->learns < mir_learns && !mir.anew && !mir_useful(loop)) {
        // (where nothing was met yet it goes on: a number may come there)
        for (std::size_t i = 0; i < loop->recorded.size(); i++)
            if (loop->seen[i] != not_seen)
                loop->notes[i] = 0;
        mir.kept++;
        return mir_on(loop);
    }
    if (loop->code != nullptr) {   // it left by guards too often, or where it wants to know what an Any holds
        loop->code = nullptr;
        if (loop->pc == gen_pc)
            loop->fn->gen_unit = nullptr;
        if (loop->pc == whole_pc)
            loop->fn->unit = loop->fn->any_unit = nullptr;   // (no function's code is under way when the VM is at work)
        mir_under_way.code.emplace_back(loop->at, loop->size);
        loop->size = 0;
        mir_free();
        const std::size_t before = loop->known.size();
        if (loop->learns < mir_learns)
            for (std::size_t i = 0; i < loop->recorded.size(); i++)
                if (loop->seen[i] != not_seen) {
                    loop->known.push_back(loop->recorded[i]);
                    loop->known.push_back(loop->seen[i]);
                }
        // (a second Any of another type at one place: from now on it is taken for no number there)
        constexpr std::int64_t no_number = 4096;
        bool mixed = false;
        for (std::size_t i = 0; i < before && loop->known.size() == before && !mixed; i += 2)
            if (loop->known[i] == (loop->last | std::int64_t{1} << 44) && loop->last >= 0 && loop->known[i + 1] != 0) {
                mixed = true;   // (an object of another type: below)
            } else if (loop->known[i] == loop->last && (loop->known[i + 1] >> 48) != 0) {
                loop->known[i + 1] = no_number;
                mixed = true;
            }
        if (loop->last > 0 && (loop->last >> 45) == 1) {   // (an index that is negative, or beyond the end: unit.py, item)
            loop->known.push_back(std::exchange(loop->last, loop->last & 0xffffffff));
            loop->known.push_back(1);
            mixed = true;
        }
        // (a guard on what was met in another unit: unit.py, shared)
        if (loop->known.size() == before && !mixed && loop->last > 0 && (loop->last >> 40) == 0) {
            bool there = false;
            for (std::size_t i = 0; i < before; i += 2)
                there = there || loop->known[i] == loop->last || loop->known[i] == (loop->last | std::int64_t{1} << 44);
            if (!there) {
                loop->known.insert(loop->known.end(), {loop->last, no_number, loop->last | std::int64_t{1} << 44, 0});
                mixed = true;
            }
        }
        // (or by an operation of Anys of which nothing is to be learnt: with the VM for those)
        if (loop->known.size() == before && !mixed && loop->last < 0 && -1 - loop->last < static_cast<std::int64_t>(loop->fn->ncode) && !loop->general) {
            loop->known.insert(loop->known.end(), {mir_general, 1});
            loop->general = mixed = true;
            loop->last = 0;
        }
        // (it was left for good in a body that went in: that function stays a call; unit.py, avoids)
        if (loop->known.size() == before && !mixed && loop->last < 0 && -1 - loop->last >= static_cast<std::int64_t>(loop->fn->ncode) && loop->avoided < mir_learns) {
            loop->known.insert(loop->known.end(), {avoid | (-1 - loop->last), 1});
            loop->avoided++;
            loop->last = 0;
            mixed = true;
        }
        if (loop->known.size() == before && !mixed) {
            mir.dropped++;
            const bool entered = loop->last == static_cast<std::int64_t>(loop->pc >= gen_pc ? 0 : loop->pc);
            std::string known;
            for (std::size_t i = 0; mir.why && i < loop->known.size(); i += 2)
                known += (i == 0 ? " {" : ", ") + std::to_string(loop->known[i]) + ": " + std::to_string(loop->known[i + 1]) + (i + 2 == loop->known.size() ? "}" : "");
            loop->known.clear();
            loop->learns = 0;
            loop->asked = (entered ? ++loop->turned >= mir_turns : ++loop->tries >= mir_tries) || loop->last < 0;
            if (mir.why)
                mir_say("mir: " + std::string(loop->fn->name) + " at " + std::to_string(static_cast<std::int32_t>(loop->pc)) + ": dropped, left at "
                                      + (loop->last < 0 ? std::to_string(-1 - loop->last) + ", which it does not have" : std::to_string(loop->last)) + known);
            loop->left = loop->asked ? INT64_MAX : mir.after;
            if (loop->asked && loop->pc == whole_pc) {
                loop->fn->no_unit = true;
                mir_counts(loop, false);
            }
            if (loop->asked)
                mir_quiet(loop);
            if (loop->asked || !entered)
                return nullptr;
            // (with the types it is entered with now)
        }
        loop->learns += mixed ? 0 : 1;
        // (the types that an UNBOX met, where it was one: the next code asks for that alone; 0 once that failed)
        constexpr std::int64_t met = std::int64_t{1} << 44;
        for (std::size_t i = 0; i < loop->known.size(); i += 2)
            if (loop->known[i] == (loop->last | met) && loop->last >= 0)
                loop->known[i + 1] = 0;
        for (const auto& [which, c] : loop->cells) {
            const std::int64_t at = which & 0x1fffffff;
            bool there = false;
            for (std::size_t i = 0; i < loop->known.size(); i += 2)
                there = there || loop->known[i] == (at | met);
            if (!there && which >> 43 == 1 && (which >> 29 & 1) == 0 && c->place[0] != 0 && c->place[0] >> 48 == 0 && c->place[1] == 0) {
                loop->known.push_back(at | met);
                loop->known.push_back(static_cast<std::int64_t>(c->place[0]));
            }
        }
        mir.learnt++;
    }
    const bool avoids = !loop->known.empty() && (loop->known[loop->known.size() - 2] & avoid) != 0 && loop->known[loop->known.size() - 2] > 0;
    loop->left = INT64_MAX;
    if (loop->asked || (mir.upto >= 0 && mir.loops >= static_cast<std::uint64_t>(mir.upto)) || (mir.only >= 0 && mir.only != static_cast<long>(loop->pc)))
        return nullptr;
    loop->asked = true;
    const Func* const fn = loop->fn;
    auto ask = std::make_shared<MirAsk>();
    ask->image = mir_image(fn->image, ask->bytes);
    if (ask->image < 0)
        return nullptr;
    static_assert(sizeof(Word) == 8);
    mir_under_way.cells.push_back(std::move(loop->cells));   // (their pcs are the code's, with what was put in)
    loop->cells.clear();
    mir_free();
    // (a function that is called with numbers and with others: as with others)
    static std::int64_t none_known[256];
    std::fill(std::begin(none_known), std::end(none_known), std::int64_t{4096});
    const std::int64_t* const held = loop->pc == gen_pc || (loop->pc == whole_pc && loop->turned >= 2) ? none_known : reinterpret_cast<const std::int64_t*>(R);
    ask->name = fn->name;
    ask->head = loop->pc >= gen_pc ? -1 : long{loop->pc};
    ask->held.assign(held, held + fn->nregs);
    ask->fail = mir.fail, ask->every = mir.every, ask->regs = mir.regs;
    ask->lose = mir.lose | (loop->learns < mir_learns - 2 ? 0 : 2);
    ask->layout = mir_layout();
    ask->known = loop->known;
    ask->epoch = mir_epoch;
    if (!mir.blank)
        mir_gather(fn, ask->notes);
    if (avoids) {   // (the bodies have other places now: what is known of them is the compiler's)
        std::vector<std::int64_t> own;
        for (std::size_t i = 0; i < loop->known.size(); i += 2)
            if (loop->known[i] < 0 || ((loop->known[i] & avoid) == 0 && (loop->known[i] & ((std::int64_t{1} << 40) - 1)) < static_cast<std::int64_t>(fn->ncode)))
                own.insert(own.end(), {loop->known[i], loop->known[i + 1]});
        loop->known = std::move(own);
    }
    if (!mir_worker().give(ask))
        return nullptr;
    loop->ask = std::move(ask);
    loop->left = loop->ask->again = mir_again;
    if (!mir.wait)
        return nullptr;
    mir_worker().wait(*loop->ask);
    return mir_take(loop);
}

// The answer is put in place, and made known
const void* mir_take(MirLoop* loop)
{
    const std::shared_ptr<MirAsk> ask = std::move(loop->ask);
    loop->ask.reset();
    MirAsk& a = *ask;
    const Func* const fn = loop->fn;
    loop->left = INT64_MAX;
    mir.opened += a.opened;
    // (an exception of the compiler's own, IndexError, is a fault of it, and no refusal: the tests, which ask for the figures, see it)
    if (mir.why || (mir.stats && a.code.empty() && std::string_view(a.said).ends_with("Error") && std::strchr(a.said, ' ') == nullptr))
        mir_say("mir: " + std::string(fn->name) + " at " + std::to_string(static_cast<std::int32_t>(loop->pc)) + (!a.code.empty() ? ": compiled" : std::string(": ") + a.said));
    if (a.code.empty()) {
        mir.refused++;
        if (loop->pc == whole_pc) {
            fn->no_unit = true;
            mir_counts(loop, false);
        }
        mir_quiet(loop);
        return nullptr;
    }
    std::vector<unsigned char>& b = a.code;
    const std::size_t size = b.size();
    loop->recorded = std::move(a.recorded);
    std::fill(std::begin(loop->seen), std::end(loop->seen), not_seen);
    std::vector<std::pair<std::size_t, std::uint64_t>> near;   // (reached from the code: asm.py, NEAR)
    for (const auto& [at, which] : a.places) {
        const auto to = reinterpret_cast<std::uint64_t>(mir_place(which, loop));
        if ((at >> 40) != 0)
            near.emplace_back(static_cast<std::size_t>(at & 0xffffffff), to);
        else
            std::memcpy(&b[static_cast<std::size_t>(at)], &to, 8);
    }
    {
        const std::lock_guard<std::mutex> held(cache_lock);
        const std::size_t start = room(size);
        for (const auto& [at, to] : near) {
            std::int32_t more;
            std::memcpy(&more, &b[at], 4);
            const auto far = static_cast<std::int64_t>(to - reinterpret_cast<std::uint64_t>(cache.base + start + at)) + more;
            more = static_cast<std::int32_t>(far);
            if (more != far)
                return nullptr;
            std::memcpy(&b[at], &more, 4);
        }
        if (start + size > cache.size || !put(start, b.data(), size))
            return nullptr;
        taken(start, size);
        loop->at = static_cast<std::uint32_t>(start);
        loop->size = static_cast<std::uint32_t>(size);
    }
    if (mir.loops++ == 0)
        mir.first = a.ns;
    mir.ns += a.ns;
    mir.bytes += size;
    mir.guards += static_cast<std::uint64_t>(a.guards);
    if (loop->notes != nullptr)
        std::memset(loop->notes, 1, notes_each);
    loop->unit = a.unit, loop->anys = a.anys;
    if (loop->pc == whole_pc)
        fn->unit_form = static_cast<std::uint64_t>(a.form);
    const void* const code = mir_on(loop);
    if (mir.why || mir.code)   // (for whoever samples where the time goes)
        mir_say("mir code: " + std::to_string(reinterpret_cast<std::uint64_t>(loop->code)) + " " + std::to_string(size) + " " + std::string(fn->name)
                              + " at " + std::to_string(static_cast<std::int32_t>(loop->pc)));
    return code;
}

const void* optimise(Word* R, Frame*, MirLoop* loop)
{
    if (!mir.stats)
        return mir_optimise(R, loop);
    const std::uint64_t t0 = mir_now();
    const void* const code = mir_optimise(R, loop);
    const std::uint64_t ns = mir_now() - t0;
    mir.pauses += ns;
    mir.longest = std::max(mir.longest, ns);
    return code;
}

void print_mir_stats()
{
    std::vector<std::pair<std::uint64_t, std::string>> most;
    for (const auto& [where, n] : mir.ways)
        most.emplace_back(n, where);
    std::sort(most.rbegin(), most.rend());
    for (std::size_t i = 0; i < std::min(most.size(), std::size_t{40}); i++)
        snakehead::write_line(snakehead::Stream::err, "mir: " + std::to_string(most[i].first) + " times: " + most[i].second);
    snakehead::write_line(snakehead::Stream::err, "mir: " + std::to_string(mir.loops) + " loops compiled, " + std::to_string(mir.refused) + " refused, " + std::to_string(mir.dropped)
                          + " dropped, " + std::to_string(mir.learnt) + " learnt, " + std::to_string(mir.guards) + " guards, " + std::to_string(mir.bytes) + " bytes, " + std::to_string(mir.ns / 1000) + " us, the first "
                          + std::to_string(mir.first / 1000) + ", reading images " + std::to_string(mir.opened / 1000) + "; the program's thread "
                          + std::to_string(mir.pauses / 1000) + " us, at most " + std::to_string(mir.longest / 1000) + ", " + std::to_string(mir.stale) + " out of date, " + std::to_string(mir.kept) + " kept as nothing was learnt, " + std::to_string(mir.worse) + " given up as they were left too often");
}

// SNAKEHEAD_VM_MIR: the rounds of a loop in the baseline's code before it is compiled, then any of ,stats ,code (where each piece is) ,why (each loop, and why it is
// not taken) ,wait (for each answer at once, so that each run is the same) and for tests ,late=N (an answer is taken at the N-th question after it came, and each third is
// dropped as if something had changed) ,fail=K (that guard; -2: all) ,every=N ,regs=N ,throws=N (after so many exceptions it is asked whether the code pays) ,only=PC (the loops there) ,upto=N (no more than so many) ,lose (a register is not
// written back)
void mir_options(const char* v)
{
    if (v == nullptr || snkmir_loop == nullptr)
        return;
    const auto number = [&](const char* name, long otherwise) {
        const char* const f = std::strstr(v, name);
        return f != nullptr ? std::atol(f + std::strlen(name)) : otherwise;
    };
    mir.after = static_cast<std::uint32_t>(std::max(0, std::atoi(v)));
    mir.stats = std::strstr(v, "stats") != nullptr;
    mir.why = std::strstr(v, "why") != nullptr;
    mir.code = std::strstr(v, "code") != nullptr;
    mir.late = number("late=", 0);
    mir.blank = std::strstr(v, "blank") != nullptr || snkmir_note == nullptr;
    mir.anew = std::strstr(v, "anew") != nullptr;
    mir.wait = std::strstr(v, "wait") != nullptr || std::thread::hardware_concurrency() == 1;   // (one processor: the program would wait all the same, in pieces)
    mir.lose = std::strstr(v, "lose") != nullptr ? 1 : 0;
    mir.regs = number("regs=", 99);
    mir.throws = number("throws=", mir_throws);
    mir.only = number("only=", -1);
    mir.upto = number("upto=", -1);
    mir.fail = number("fail=", -1);
    mir.every = static_cast<long>(std::bit_ceil(static_cast<std::uint32_t>(std::max(1l, number("every=", 1)))));
}
