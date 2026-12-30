// SPDX-License-Identifier: MIT
// Part of jit.inc: step 0 of MIR, an EXPERIMENT to be thrown away (docs/design/mir-step0.md, backend/step0). Off unless
// the environment has SNAKEHEAD_VM_MIR and the compiler, which is Python compiled by Snakehead, is linked in.
//
// Here is only what the compiler is given and what is done with its answer: numbers in, bytes and places out.

extern "C" [[gnu::weak]] long snkmir_compile(const std::uint32_t* code, std::size_t ncode, const std::int64_t* consts, std::size_t nconsts,
                                             int nregs, int entry, int loop, int regs, int fail, int every, int flags, std::int64_t* out,
                                             std::size_t room, long* ns, int explain);

constexpr std::size_t out_room = std::size_t{1} << 20;
struct Mir {
    std::uint32_t after = 0;   // the rounds of a loop in the baseline's code; 0: off
    int regs = 100, fail = -1, every = 1, only = -1;
    bool dump = false, stats = false, lose = false, whole = false, go = false, nohome = false, weight = false;
    std::uint64_t loops = 0, refused = 0, dropped = 0, bytes = 0, ns = 0, own = 0, guards = 0, left = 0, first = 0;
    bool blocks = false;
    int limit = 4;
    std::uint64_t units = 0, requests = 0, made = 0, pcs = 0, most = 0, edges = 0, reached = 0, cold = 0, opened = 0;
} mir;
extern "C" [[gnu::weak]] long snkmir_blocks(int what, int unit, long n, const std::int64_t* const* in, const std::size_t* sizes, std::int64_t* out,
                                            std::size_t room, long* ns);
std::uint32_t mir_count = 0;   // the guards met, in a test that lets some fail

const void* mir_place(int what)
{
#if defined(SNAKEHEAD_GC_MINI)
    return what == 0 ? static_cast<const void*>(&snakehead::detail::interrupt_state) : static_cast<const void*>(&never_due);
#elif defined(SNAKEHEAD_GC_STRESS)
    return what == 0 ? static_cast<const void*>(&snakehead::detail::interrupt_state) : static_cast<const void*>(&always_due);
#else
    return what == 0 ? static_cast<const void*>(&snakehead::detail::interrupt_state) : static_cast<const void*>(&snakehead::gc::current_heap().state.to_step);
#endif
}

// -- basic blocks (backend/step0/bbv.py) ---------------------------------------------------------------

constexpr std::uint32_t mir_arena = 32768;
constexpr std::int64_t mir_misses = 5000;   // the guards of a function that may fail before its blocks are given up
std::vector<MirUnit*> mir_units;
std::unique_ptr<std::int64_t[]> mir_out;

// the instructions that bbv.py has code for (its `known`)
bool mir_knows(const Func* fn, std::uint32_t pc)
{
    const std::uint32_t ins = fn->code[pc];
    const auto op = static_cast<Op>(ins & 0xff);
    const auto fused = [&](std::uint32_t nx) {
        const std::uint32_t then = nx < fn->ncode ? fn->code[nx] : 0;
        return ((then & 0xff) == JT || (then & 0xff) == JF) && opA(then) == opA(ins);
    };
    if (op == FDIVI)
        return true;
    if (op >= EQI && op <= GEF)
        return fused(pc + 1);
    if (op == DYN && opC(ins) == 1)
        return (fn->code[pc + 1] & 0xff) == 28;
    if (op == DYN2 || (op == DYN && opC(ins) == 2)) {
        std::uint32_t w = fn->code[pc + 1] & 0xff;
        w -= w >= 50 ? 50 : 0;
        if (w >= 13 && w <= 18)
            return fused(pc + 2);
        return w <= 2 || (w >= 4 && w <= 6) || (w >= 10 && w <= 12) || w == 38;
    }
    if (op == BOX || op == UNBOX || op == DYNTO)
        return opC(ins) == 0 && fn->image->types[fn->code[pc + 1]].tag <= T_FLOAT;
    return op <= LOADB || op == JT || op == JF || op == LGET || (op >= LGETI && op <= LGETR) || op == LSETF || op == LSETB || op == LLEN || (op >= ADDI && op <= MULI) || op == MODI || (op >= BAND && op <= BXOR) || (op >= ADDF && op <= MULF) || op == NEGF || op == I2F
           || op == JMP || op == LOOP || (op >= JFEQI && op <= FORGT);
}

void mir_figures(MirUnit* u)
{
    long own = 0;
    const long n = snkmir_blocks(3, u->number, 0, nullptr, nullptr, mir_out.get(), out_room, &own);
    if (n < 7)
        return;
    const std::int64_t* const o = mir_out.get();
    mir.made += static_cast<std::uint64_t>(o[0]);
    mir.edges += static_cast<std::uint64_t>(o[1]);
    mir.reached += static_cast<std::uint64_t>(o[2]);
    mir.most = std::max(mir.most, static_cast<std::uint64_t>(o[3]));
    mir.pcs += static_cast<std::uint64_t>(o[4]);
    mir.bytes += static_cast<std::uint64_t>(o[5]);
    mir.cold += static_cast<std::uint64_t>(o[6]);
}
void mir_close(MirUnit* u)
{
    mir_figures(u);
    mir_units[static_cast<std::size_t>(u->number)] = nullptr;
}

std::uint64_t mir_edge(Word* R, Frame* fr, std::uint64_t which);
std::uint64_t mir_left(Word* R, Frame* fr, std::uint64_t which)
{
    (void)R, (void)fr;
    MirUnit* const u = mir_units[which >> 16];
    mir.left++;
    if (++u->fails == mir_misses) {
        mir.dropped++;
        for (const auto& l : u->fn->jit->loops)
            l->code = nullptr, l->asked = true, l->left = INT64_MAX;
    }
    return which & 0xffff;
}

// Asks for code and writes it: the place it begins at (what 1) or the pc to go on at (2); negative: none
std::int64_t mir_ask(MirUnit* u, int what, long n, const Word* R)
{
    static_assert(sizeof(Word) == 8);
    struct timespec t0, t1;
    clock_gettime(CLOCK_MONOTONIC, &t0);
    const std::int64_t* const in[] = {reinterpret_cast<const std::int64_t*>(R)};
    const std::size_t sizes[] = {u->fn->nregs};
    long own = 0;
    const long got = snkmir_blocks(what, u->number, n, in, sizes, mir_out.get(), out_room, &own);
    mir.own += static_cast<std::uint64_t>(own);
    mir.requests++;
    if (got <= 0)
        return -1;
    const std::int64_t* o = mir_out.get();
    const std::int64_t answer = *o++;
    std::size_t low = SIZE_MAX, high = 0;
    unsigned char* const b = u->bytes.data();
    const auto wrote = [&](std::size_t at, std::size_t size) {
        low = std::min(low, at);
        high = std::max(high, at + size);
    };
    for (int part = 0; part < 2; part++) {
        const auto at = static_cast<std::size_t>(*o++), size = static_cast<std::size_t>(*o++);
        for (std::size_t i = 0; i < size; i++)
            b[at + i] = static_cast<unsigned char>(*o++);
        if (size != 0)
            wrote(at, size);
    }
    const auto word = [&](std::size_t at, std::int64_t v) {
        const auto d = static_cast<std::int32_t>(v);
        std::memcpy(b + at, &d, 4);
        wrote(at, 4);
    };
    for (std::int64_t k = *o++; k > 0; k--, o += 2)
        word(static_cast<std::size_t>(o[0]), o[1]);
    for (std::int64_t k = *o++; k > 0; k--, o += 2) {
        b[o[0]] = static_cast<unsigned char>(o[1]);
        wrote(static_cast<std::size_t>(o[0]), 1);
    }
    const auto home = static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(cache.base)) + u->at;
    for (std::int64_t k = *o++; k > 0; k--, o += 3) {
        const std::int64_t what_ = o[1];
        const void* const to = what_ < 2 ? mir_place(static_cast<int>(what_))
            : what_ == 4 ? reinterpret_cast<const void*>(&mir_edge)
            : what_ == 6 ? static_cast<const void*>(&ListObject<Word>::gc_type)
            : what_ == 5 ? reinterpret_cast<const void*>(&mir_left)
                         : static_cast<const void*>(cache.base + u->fn->jit->entries[static_cast<std::size_t>(what_ - 16)].at);
        const std::int64_t d = static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(to)) - (home + o[0] + 4 + o[2]);
        if (d < INT32_MIN || d > INT32_MAX)
            std::abort();
        word(static_cast<std::size_t>(o[0]), d);
    }
    if (high > low && !put(u->at + low, b + low, high - low))
        std::abort();   // (an experiment: the old code would be left with half of the new)
    clock_gettime(CLOCK_MONOTONIC, &t1);
    mir.ns += static_cast<std::uint64_t>((t1.tv_sec - t0.tv_sec) * 1000000000ll + (t1.tv_nsec - t0.tv_nsec));
    return answer;
}

std::uint64_t mir_edge(Word* R, Frame* fr, std::uint64_t which)
{
    (void)fr;
    const std::lock_guard<std::mutex> held(cache_lock);
    const std::int64_t pc = mir_ask(mir_units[which >> 16], 2, static_cast<long>(which & 0xffff), R);
    if (pc < 0)
        std::abort();
    return static_cast<std::uint64_t>(pc);
}

const void* mir_enter(const Word* R, MirLoop* loop)
{
    loop->left = INT64_MAX;
    if (loop->asked)
        return nullptr;
    loop->asked = true;
    const std::lock_guard<std::mutex> held(cache_lock);
    const Func* const fn = loop->fn;
    auto* const code = const_cast<FnCode*>(fn->jit);
    if (code == nullptr || code->no_unit)
        return nullptr;
    if (!mir_out)
        mir_out.reset(new std::int64_t[out_room]);
    if (!code->unit) {
        struct timespec t0, t1;
        clock_gettime(CLOCK_MONOTONIC, &t0);
        const std::size_t start = room(mir_arena);
        if (mir_units.size() > 32000 || start + mir_arena > cache.size) {
            code->no_unit = true;
            return nullptr;
        }
        std::vector<std::int64_t> words(fn->code, fn->code + fn->ncode), t(fn->ncode), f(fn->ncode), points(fn->ncode);
        for (std::size_t pc = 0; pc < fn->ncode; pc++) {
            t[pc] = code->entries[pc].at == 0 ? -2 : code->entries[pc].t;
            f[pc] = code->entries[pc].f;
        }
        for (const auto& l : code->loops)
            points[l->pc] = 1;
        const std::int64_t more[] = {mir.limit, mir.fail, mir.lose ? 1 : 0, fn->handlers.size() != 0 ? 1 : 0};
        std::vector<std::int64_t> tags;
        for (const TypeDesc& ty : fn->image->types)
            tags.push_back(ty.tag);
        const std::int64_t* const in[] = {words.data(), reinterpret_cast<const std::int64_t*>(fn->image->consts.data()), t.data(), f.data(), points.data(), more, tags.data()};
        const std::size_t sizes[] = {words.size(), fn->image->consts.size(), t.size(), f.size(), points.size(), 4, tags.size()};
        long own = 0;
        const int number = static_cast<int>(mir_units.size());
        if (snkmir_blocks(0, number, fn->nregs, in, sizes, nullptr, 0, &own) != 0) {
            code->no_unit = true;
            mir.refused++;
            return nullptr;
        }
        auto u = std::make_unique<MirUnit>();
        u->fn = fn;
        u->number = number;
        u->close = &mir_close;
        u->at = static_cast<std::uint32_t>(start);
        u->bytes.assign(mir_arena, 0xcc);
        mir_units.push_back(u.get());
        if (!put(start, u->bytes.data(), mir_arena))
            std::abort();
        taken(start, mir_arena);
        code->unit = std::move(u);
        clock_gettime(CLOCK_MONOTONIC, &t1);
        const auto ns = static_cast<std::uint64_t>((t1.tv_sec - t0.tv_sec) * 1000000000ll + (t1.tv_nsec - t0.tv_nsec));
        mir.opened += ns;
        mir.units++;
    }
    const std::int64_t at = mir_ask(code->unit.get(), 1, static_cast<long>(loop->pc), R);
    if (at < 0) {
        mir.refused++;
        return nullptr;
    }
    mir.loops++;
    loop->fails = INT32_MAX;
    loop->code = cache.base + code->unit->at + at;
    loop->left = -1;
    return loop->code;
}

const void* optimise(Word* R, Frame* fr, MirLoop* loop)
{
    (void)fr;
    if (mir.blocks)
        return mir_enter(R, loop);
    if (loop->code != nullptr) {   // it left by guards too often
        loop->code = nullptr;
        mir.dropped++;
        mir.left += static_cast<std::uint64_t>(200);
        loop->left = INT64_MAX;
        return nullptr;
    }
    loop->left = INT64_MAX;
    if (loop->asked)
        return nullptr;
    loop->asked = true;
    const std::lock_guard<std::mutex> held(cache_lock);
    static std::unique_ptr<std::int64_t[]> out(new std::int64_t[out_room]);   // (not cleared: its pages cost nothing until they are used)
    const Func* const fn = loop->fn;
    struct timespec t0, t1;
    clock_gettime(CLOCK_MONOTONIC, &t0);
    long own = 0;
    const long n = snkmir_compile(fn->code, fn->ncode, reinterpret_cast<const std::int64_t*>(fn->image->consts.data()), fn->image->consts.size(), fn->nregs,
                                  static_cast<int>(loop->pc), mir.whole ? 0 : 1, mir.regs, mir.fail, mir.every, (mir.lose ? 1 : 0) | (mir.go ? 2 : 0) | (mir.nohome ? 4 : 0) | (mir.weight ? 8 : 0), out.get(), out_room, &own, mir.dump ? 1 : 0);
    if (n <= 0) {
        mir.refused++;
        return nullptr;
    }
    const std::size_t nrel = static_cast<std::size_t>(out[1]), from = 2 + 3 * nrel, size = static_cast<std::size_t>(n) - from;
    std::vector<unsigned char> b(size);
    for (std::size_t i = 0; i < size; i++)
        b[i] = static_cast<unsigned char>(out[from + i]);
    const std::size_t start = room(size);
    if (start + size > cache.size)
        return nullptr;
    const auto home = static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(cache.base)) + static_cast<std::int64_t>(start);
    for (std::size_t i = 0; i < nrel; i++) {
        const std::int64_t at = out[2 + 3 * i], what = out[3 + 3 * i], after = out[4 + 3 * i];
        const void* const to = what == 0 ? static_cast<const void*>(&snakehead::detail::interrupt_state)
#if !defined(SNAKEHEAD_GC_MINI)
#if defined(SNAKEHEAD_GC_STRESS)
            : what == 1 ? static_cast<const void*>(&always_due)
#else
            : what == 1 ? static_cast<const void*>(&snakehead::gc::current_heap().state.to_step)
#endif
#else
            : what == 1 ? static_cast<const void*>(&never_due)
#endif
            : what == 2 ? static_cast<const void*>(&loop->fails) : static_cast<const void*>(&mir_count);
        const std::int64_t d = static_cast<std::int64_t>(reinterpret_cast<std::uintptr_t>(to)) - (home + at + 4 + after);
        if (d < INT32_MIN || d > INT32_MAX) {
            mir.refused++;
            return nullptr;
        }
        const auto d32 = static_cast<std::int32_t>(d);
        std::memcpy(&b[static_cast<std::size_t>(at)], &d32, 4);
    }
    if (!put(start, b.data(), size))
        return nullptr;
    taken(start, size);
    clock_gettime(CLOCK_MONOTONIC, &t1);
    const auto ns = static_cast<std::uint64_t>((t1.tv_sec - t0.tv_sec) * 1000000000ll + (t1.tv_nsec - t0.tv_nsec));
    if (mir.loops == 0)
        mir.first = ns;
    mir.ns += ns;
    mir.own += static_cast<std::uint64_t>(own);
    loop->at = static_cast<std::uint32_t>(start);
    loop->size = static_cast<std::uint32_t>(size);
    mir.loops++;
    mir.bytes += size;
    mir.guards += static_cast<std::uint64_t>(out[0]);
    loop->fails = 200;
    loop->code = cache.base + start;
    loop->left = -1;
    return loop->code;
}

void print_mir_stats()
{
    if (mir.blocks) {
        for (MirUnit* u : mir_units)
            if (u != nullptr)
                {
                u->close = nullptr, mir_figures(u);
                if (mir.dump)   // (the code of each function as it is at the end: u0.bin, ...)
                    if (std::FILE* f = std::fopen(("u" + std::to_string(u->number) + ".bin").c_str(), "wb")) {
                        std::fwrite(u->bytes.data(), 1, u->bytes.size(), f);
                        std::fclose(f);
                    }
                }
        const auto us = [](std::uint64_t ns) { return std::to_string(ns / 1000); };
        snakehead::write_line(snakehead::Stream::err, "mir: " + std::to_string(mir.loops) + " loops compiled, " + std::to_string(mir.refused) + " refused, " + std::to_string(mir.dropped) + " dropped, "
                              + std::to_string(mir.left) + " guards failed; " + std::to_string(mir.units) + " functions, " + std::to_string(mir.requests) + " requests, " + std::to_string(mir.made)
                              + " blocks at " + std::to_string(mir.pcs) + " pcs, at most " + std::to_string(mir.most) + " of one, " + std::to_string(mir.reached) + " of " + std::to_string(mir.edges)
                              + " edges reached, " + std::to_string(mir.bytes) + " bytes hot, " + std::to_string(mir.cold) + " cold; opening " + us(mir.opened) + " us, the requests " + us(mir.ns)
                              + ", the compiler's own " + us(mir.own));
        return;
    }
    snakehead::write_line(snakehead::Stream::err, "mir: " + std::to_string(mir.loops) + " loops compiled, " + std::to_string(mir.refused) + " refused, " + std::to_string(mir.dropped)
                          + " dropped, " + std::to_string(mir.guards) + " guards, " + std::to_string(mir.bytes) + " bytes, " + std::to_string(mir.ns / 1000) + " us, the compiler's own "
                          + std::to_string(mir.own / 1000) + ", the first " + std::to_string(mir.first / 1000));
}

// SNAKEHEAD_VM_MIR: the rounds of a loop in the baseline's code before it is compiled, then any of ,stats ,dump ,whole (all that
// is reached from the loop's head, not the loop alone) ,go (registers as Go gives them: goralloc.py) ,nohome ,weight and for tests ,fail=K (that guard; -2: all) ,every=N ,regs=N ,lose
void mir_options(const char* v)
{
    if (v == nullptr || snkmir_compile == nullptr)
        return;
    const auto number = [&](const char* name, int otherwise) {
        const char* const f = std::strstr(v, name);
        return f != nullptr ? std::atoi(f + std::strlen(name)) : otherwise;
    };
    mir.after = static_cast<std::uint32_t>(std::max(0, std::atoi(v)));
    mir.dump = std::strstr(v, "dump") != nullptr;
    mir.stats = std::strstr(v, "stats") != nullptr;
    mir.lose = std::strstr(v, "lose") != nullptr;
    mir.go = std::strstr(v, ",go") != nullptr;
    mir.weight = std::strstr(v, "weight") != nullptr;
    mir.nohome = std::strstr(v, "nohome") != nullptr;
    mir.whole = std::strstr(v, "whole") != nullptr;
    mir.blocks = std::strstr(v, "blocks") != nullptr && snkmir_blocks != nullptr;
    mir.limit = number("versions=", 4);
    mir_least = static_cast<std::uint32_t>(number("least=", 3));
    mir.regs = number("regs=", 100);
    mir.fail = number("fail=", -1);
    mir.every = static_cast<int>(std::bit_ceil(static_cast<std::uint32_t>(std::max(1, number("every=", 1)))));
}
