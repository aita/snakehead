// SPDX-License-Identifier: MIT
// Part of jit.inc: step 0 of MIR, an EXPERIMENT to be thrown away (docs/design/mir-step0.md, backend/step0). Off unless
// the environment has SNAKEHEAD_VM_MIR and the compiler, which is Python compiled by Snakehead, is linked in.
//
// Here is only what the compiler is given and what is done with its answer: numbers in, bytes and places out.

extern "C" [[gnu::weak]] long snkmir_compile(const std::uint32_t* code, std::size_t ncode, const std::int64_t* consts, std::size_t nconsts,
                                             int nregs, int entry, int loop, int regs, int fail, int every, int flags, std::int64_t* out,
                                             std::size_t room, long* ns, int explain);

struct Mir {
    std::uint32_t after = 0;   // the rounds of a loop in the baseline's code; 0: off
    int regs = 100, fail = -1, every = 1, only = -1;
    bool dump = false, stats = false, lose = false, whole = false, go = false, nohome = false, weight = false;
    std::uint64_t loops = 0, refused = 0, dropped = 0, bytes = 0, ns = 0, own = 0, guards = 0, left = 0, first = 0;
} mir;
constexpr std::size_t out_room = std::size_t{1} << 20;
std::uint32_t mir_count = 0;   // the guards met, in a test that lets some fail

const void* optimise(Word* R, Frame* fr, MirLoop* loop)
{
    (void)R, (void)fr;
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
    mir.regs = number("regs=", 100);
    mir.fail = number("fail=", -1);
    mir.every = static_cast<int>(std::bit_ceil(static_cast<std::uint32_t>(std::max(1, number("every=", 1)))));
}
