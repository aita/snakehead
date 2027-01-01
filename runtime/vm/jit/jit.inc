// SPDX-License-Identifier: MIT
// Part of vm.cpp (SNAKEHEAD_VM_JIT): the baseline JIT by copy-and-patch, on x86-64 Linux and on arm64 Linux and macOS
// (docs/design/jit.md). A function run often enough is compiled whole: for each instruction a
// stencil's bytes (jit_stencils.h, made from jit/stencils.cpp when the VM is built) are copied
// into the code cache and their holes filled in. An instruction without a stencil, or a case its
// stencil does not handle, goes back to the dispatch loop at that instruction, with the same
// registers in the same frame; the loop runs it and enters the compiled code again after it.

#include "abi.hpp"
#include "jit_stencils.h"

// (iOS gives a program no memory for code of its own)
#if !(defined(__linux__) && (defined(__x86_64__) || defined(__aarch64__)) && !defined(__ANDROID__)) \
    && !(defined(__APPLE__) && defined(__aarch64__) && TARGET_OS_OSX)
#error "the JIT is for x86-64 Linux, and arm64 Linux and macOS"
#endif
#if !SNAKEHEAD_BIGINT || !SNAKEHEAD_VM_IMAGE_RAM
#error "the JIT's stencils are for big integers' words and an image in RAM"
#endif

namespace snakehead::vm::jit {

static_assert(sizeof(F) == sizeof(Frame) && offsetof(F, fn) == offsetof(Frame, fn) && offsetof(F, ip) == offsetof(Frame, ip)
              && offsetof(F, base) == offsetof(Frame, base) && offsetof(F, ret) == offsetof(Frame, ret)
              && offsetof(F, mode) == offsetof(Frame, mode) && offsetof(F, gen) == offsetof(Frame, gen)
              && offsetof(F, jret) == offsetof(Frame, jret) && offsetof(F, mode) == offsetof(F, ret) + 2);
static_assert(M_NEXT == 0 && sizeof(W) == sizeof(Word));
static_assert(offsetof(TupleHead, n) == offsetof(VObj, nfields));
static_assert(offsetof(Walk, src) == offsetof(DynIter, src) && offsetof(Walk, index) == offsetof(DynIter, index) && offsetof(Walk, kind) == offsetof(DynIter, kind)
              && offsetof(Walk, back) == offsetof(DynIter, back) && walks_sequence == DI_SEQ);
static_assert(sizeof(BytesObject) == bytes_head && offsetof(BytesObject, size) == 8);
static_assert(sizeof(StrObject) == 24);   // (its text follows: same_value, stencils.cpp)
static_assert(UNBOUND == 4);   // (BOUND, stencils.cpp)
static_assert(sizeof(Fn) == align8(sizeof(FnObj)) && offsetof(Fn, fn) == offsetof(FnObj, fn) && offsetof(Fn, self) == offsetof(FnObj, self_)
              && offsetof(Fn, captures) == offsetof(FnObj, ncap));

bool ready(const Func* f);
bool on = true;   // (until it is not wanted, or cannot run)
inline bool counted(const Func* f);

namespace {

// -- what a function's code knows of itself ----------------------------------------------------

// Which of the VM's registers' values are also in the machine's: t's and f's, up to two each (a
// MOV leaves one value in two). -1: none.
struct Cached {
    std::int16_t t[2] = {-1, -1}, f[2] = {-1, -1};
    bool in_t(std::uint32_t r) const { return t[0] == static_cast<int>(r) || t[1] == static_cast<int>(r); }
    bool in_f(std::uint32_t r) const { return f[0] == static_cast<int>(r) || f[1] == static_cast<int>(r); }
    void drop(std::uint32_t r)
    {
        for (std::int16_t* x : {&t[0], &t[1], &f[0], &f[1]})
            if (*x == static_cast<int>(r))
                *x = -1;
    }
    void set_t(std::uint32_t r) { drop(r); t[0] = static_cast<std::int16_t>(r); t[1] = -1; }
    void set_f(std::uint32_t r) { drop(r); f[0] = static_cast<std::int16_t>(r); f[1] = -1; }
    void add_t(std::uint32_t r) { drop(r); t[t[0] < 0 ? 0 : 1] = static_cast<std::int16_t>(r); }
    void add_f(std::uint32_t r) { drop(r); f[f[0] < 0 ? 0 : 1] = static_cast<std::int16_t>(r); }
    int any_t() const { return t[0] >= 0 ? t[0] : t[1]; }
    int any_f() const { return f[0] >= 0 ? f[0] : f[1]; }
};

}  // namespace

// A loop's head and what MIR's JIT made of it (mir.inc)
constexpr std::uint32_t whole_pc = ~0u;   // a MirLoop's pc: it is the function
constexpr std::uint32_t gen_pc = ~0u - 1;   // ... or a generator function, from any yield to the next
// What the compiler is asked, and its answer: memory that is neither heap's. The program's thread writes the first part before the other sees it, and reads the second once
// `done` says so. Both hold it: a loop that is let go of meanwhile leaves no more than an answer that nobody reads
struct MirAsk {
    std::vector<std::uint8_t> bytes;   // an image to be read first, if there are any
    long image = -1;                   // which, in the order in which they were given
    std::string name;
    long head = 0, fail = 0, every = 0, regs = 0, lose = 0, layout = 0;
    std::vector<std::int64_t> held, known;
    std::vector<std::int64_t> notes;   // what the baseline's code met: a function's place in the image, a pc, and a word or (1 << 44 with the pc) a type
    std::uint64_t epoch = 0;
    long polls = 0;
    std::int64_t again = 0;

    std::atomic<bool> done{false};
    std::int64_t guards = 0, unit = 0, form = 0, anys = 0;
    std::vector<std::pair<std::int64_t, std::int64_t>> places;   // where the address of what is wanted
    std::vector<std::int64_t> recorded;
    std::vector<unsigned char> code;   // (none: not taken; why, in `said`)
    char said[200] = "";
    std::uint64_t ns = 0, opened = 0;
};
struct MirLoop : Loop {
    const Func* fn = nullptr;
    std::shared_ptr<MirAsk> ask;   // the compiler's thread has it, or its answer waits
    std::uint32_t pc = 0;
    bool asked = false, general = false;
    int tries = 0, learns = 0, turned = 0, waits = 0, avoided = 0;
    bool elsewhere = false;           // a generator's: it was at a yield that its code does not have
    std::int64_t thrown = 0;          // how often the code may still be left by an exception, or have a generator run by the VM, until it is looked whether it pays (mir.inc, mir_pays)
    std::uint64_t since = 0;          // ... and since when they count
    std::int64_t last = 0;            // where the code was left last by a guard: a pc, or -1 - pc before an instruction it does not have
    std::uint32_t at = 0, size = 0;   // the code's place in the cache
    std::int64_t seen[28] = {};       // Anys' words that the code met, at the pcs `recorded`
    std::unordered_map<std::int64_t, std::unique_ptr<Cell>> cells;   // by pc, of the code at hand: the types an UNBOX met
    unsigned char* notes = nullptr;   // whether the code records, by the places of `seen` (mir.inc, mir_notes)
    std::int64_t unit = 0, anys = 0;  // where the function's unit begins in the code, and the one for Anys (0: none)
    std::vector<std::int64_t> recorded, known;   // (`known`: a pc and the word that was met there, of the codes before)
};
// What the baseline's code met at an instruction, for MIR's JIT (mir.inc, mir_gather)
struct MirNote {
    std::uint32_t pc = 0;
    const Cell* cell = nullptr;       // the word that it gave last (`any`), or the types that an UNBOX met beside `sure` (null: no other passes)
    std::uint64_t sure = 0;
    bool any = false, sent = false;
};
struct FnCode {
    struct Entry {
        std::uint32_t at = 0;        // the instruction's code, from the cache's start (0: none, the interpreter's)
        std::int16_t t = -1, f = -1; // the registers its code expects in t and f
    };
    std::vector<Entry> entries;   // by pc
    std::uint32_t at = 0, size = 0;   // its place in the cache
    std::vector<std::unique_ptr<Cell>> cells;
    std::vector<std::unique_ptr<CallCell>> call_cells;
    std::vector<std::unique_ptr<MirLoop>> loops;   // (mir.inc)
    mutable std::vector<MirNote> notes;
};

namespace {

// -- the code cache ------------------------------------------------------------------------------

// One region near the VM's own code, so that a stencil reaches the VM's variables and functions
// by 32-bit displacements (on arm64 variables within 4 GiB, and functions within 128 MiB or by a Far). Reserved whole; its pages are readable and executable once they hold code,
// and never writable: code is written in pages apart, which then take the place of the cache's in one step
// (put()). So a thread may run code of the cache, of the same page even, while another adds to it.
// macOS has a call for this: the cache's memory is asked for with MAP_JIT, and then each thread for itself either writes it or runs it
struct Cache {
    unsigned char* base = nullptr;
    std::size_t size = 0, top = 0;   // (nothing was ever put from top on)
    std::vector<std::pair<std::uint32_t, std::uint32_t>> holes;   // the freed ranges below it: place and size, in order
    // what it did, for SNAKEHEAD_VM_JIT=stats
    std::uint64_t functions = 0, instructions = 0, helpers = 0, exits_static = 0, hot = 0, nanoseconds = 0, freed = 0;
    std::uint64_t asked = 0;   // how often no class of an instruction's cell was the object's (h_attr, h_fill, h_getfc, h_setfs)
    std::uint64_t entered = 0, left_at[256] = {}, left_dyn[256] = {};   // (left_dyn: the dynamic operations, by DOp)
    bool stats = false;
} cache;
std::mutex cache_lock;   // whoever compiles or frees holds it

constexpr std::size_t cache_size = std::size_t{32} << 20;
std::uint32_t threshold = 1000;  // the calls and loop rounds before a function is compiled

std::size_t page() { return static_cast<std::size_t>(sysconf(_SC_PAGESIZE)); }

#if defined(__APPLE__)
// (an address that is asked for is where the system begins to look. A signed program with the hardened runtime needs the entitlement
// com.apple.security.cs.allow-jit: without it there is no such memory, and the VM interprets)
bool reserve()
{
    const auto here = reinterpret_cast<std::uintptr_t>(&cache) & ~(std::uintptr_t{1} << 21) & ~std::uintptr_t{0xffff};
    for (std::uintptr_t step = std::uintptr_t{64} << 20; step < std::uintptr_t{1800} << 20; step += std::uintptr_t{64} << 20)
        for (const std::uintptr_t want : {here + step, here > step ? here - step : 0}) {
            void* const p = mmap(reinterpret_cast<void*>(want), cache_size, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANON | MAP_JIT, -1, 0);
            if (p == MAP_FAILED)
                return false;
            const auto at = reinterpret_cast<std::uintptr_t>(p);
            if ((at > here ? at - here : here - at) < std::uintptr_t{1800} << 20) {
                cache.base = static_cast<unsigned char*>(p);
                cache.size = cache_size;
                return true;
            }
            munmap(p, cache_size);
        }
    return false;
}

bool put(std::size_t at, const unsigned char* bytes, std::size_t n)
{
    pthread_jit_write_protect_np(0);   // (this thread alone writes there, and runs nothing of it)
    std::memcpy(cache.base + at, bytes, n);
    pthread_jit_write_protect_np(1);
    sys_icache_invalidate(cache.base + at, n);
    cache.top = std::max(cache.top, at + n);
    return true;
}
#else
bool reserve()
{
    const auto here = reinterpret_cast<std::uintptr_t>(&cache) & ~(std::uintptr_t{1} << 21) & ~std::uintptr_t{0xffff};
    for (std::uintptr_t step = std::uintptr_t{64} << 20; step < std::uintptr_t{1800} << 20; step += std::uintptr_t{64} << 20)
        for (const std::uintptr_t want : {here > step ? here - step : 0, here + step}) {
            if (want < (std::uintptr_t{1} << 20))
                continue;
            void* p = mmap(reinterpret_cast<void*>(want), cache_size, PROT_NONE,
                           MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE | MAP_FIXED_NOREPLACE, -1, 0);
            if (p == MAP_FAILED)
                continue;
            if (p != reinterpret_cast<void*>(want)) {   // (a kernel without MAP_FIXED_NOREPLACE: a hint)
                munmap(p, cache_size);
                continue;
            }
            cache.base = static_cast<unsigned char*>(p);
            cache.size = cache_size;
            return true;
        }
    return false;
}

// `n` bytes at `at`, the pages around them with what they held: false where the system refuses (the cache
// is as it was then)
bool put(std::size_t at, const unsigned char* bytes, std::size_t n)
{
    const std::size_t ps = page();
    const std::size_t from = at & ~(ps - 1), to = (at + n + ps - 1) & ~(ps - 1);
    void* const p = mmap(nullptr, to - from, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (p == MAP_FAILED)
        return false;
    auto* const apart = static_cast<unsigned char*>(p);
    const std::size_t used = (cache.top + ps - 1) & ~(ps - 1);   // (pages from there on hold nothing, and cannot be read)
    if (from < used)
        std::memcpy(apart, cache.base + from, std::min(used, to) - from);
    std::memcpy(apart + (at - from), bytes, n);
#if defined(__aarch64__)
    // (the processor's instructions are read past the caches of its data: they are written out before anyone can run into them)
    __builtin___clear_cache(reinterpret_cast<char*>(apart), reinterpret_cast<char*>(apart + (to - from)));
#endif
    // (a thread that runs into a page just then waits for the system's lock on the address space, and
    // finds the new page)
    if (mprotect(apart, to - from, PROT_READ | PROT_EXEC) != 0
        || mremap(apart, to - from, to - from, MREMAP_MAYMOVE | MREMAP_FIXED, cache.base + from) == MAP_FAILED) {
        munmap(apart, to - from);
        return false;
    }
#if defined(__aarch64__)
    // (and what was read of this place before, from code that is freed now, is forgotten: in the caches, and by a processor that
    // another thread runs on. Where the system has no such call, the first alone)
    __builtin___clear_cache(reinterpret_cast<char*>(cache.base + at), reinterpret_cast<char*>(cache.base + at + n));
    static const bool registered = syscall(SYS_membarrier, MEMBARRIER_CMD_REGISTER_PRIVATE_EXPEDITED_SYNC_CORE, 0, 0) == 0;
    if (registered)
        syscall(SYS_membarrier, MEMBARRIER_CMD_PRIVATE_EXPEDITED_SYNC_CORE, 0, 0);
#endif
    cache.top = std::max(cache.top, at + n);
    return true;
}
#endif

// -- holes -----------------------------------------------------------------------------------------

// Writes v into the hole at `at`, which will be at the address `place`; false: it does not fit there
#if defined(__aarch64__)
bool fill(unsigned char* at, HoleKind kind, std::uint64_t v, std::uint64_t place)
{
    std::uint32_t w;
    std::memcpy(&w, at, 4);
    const auto apart = static_cast<std::int64_t>(v - place);
    // (16 bits of a number, by movz or movk)
    const auto part = [&](unsigned k) { w |= static_cast<std::uint32_t>(v >> (16 * k) & 0xffff) << 5; };
    // (the address's place in its 4 KiB, in units of the size that is read or written)
    const auto low = [&](unsigned shift) {
        w |= static_cast<std::uint32_t>((v & 0xfff) >> shift) << 10;
        return (v & ((1u << shift) - 1)) == 0;
    };
    // (a jump by `bits` bits of instructions)
    const auto jump = [&](unsigned bits, unsigned shift) {
        w |= (static_cast<std::uint32_t>(apart >> 2) & ((1u << bits) - 1)) << shift;
        return (apart & 3) == 0 && apart >= -(std::int64_t{2} << bits) && apart < std::int64_t{2} << bits;
    };
    bool fits = true;
    switch (kind) {
    case G0: fits = v >> 16 == 0; part(0); break;
    case G0_NC: part(0); break;
    case G1: fits = v >> 32 == 0; part(1); break;
    case G1_NC: part(1); break;
    case G2: fits = v >> 48 == 0; part(2); break;
    case G2_NC: part(2); break;
    case G3: part(3); break;
    case PAGE: {   // adrp: 21 bits, the two lowest of them apart
        const std::int64_t pages = static_cast<std::int64_t>(v >> 12) - static_cast<std::int64_t>(place >> 12);
        fits = pages >= -(std::int64_t{1} << 20) && pages < std::int64_t{1} << 20;
        w |= (static_cast<std::uint32_t>(pages) & 3) << 29 | (static_cast<std::uint32_t>(pages >> 2) & 0x7ffff) << 5;
        break;
    }
    case LOW: case LOW_1: fits = low(0); break;
    case LOW_2: fits = low(1); break;
    case LOW_4: fits = low(2); break;
    case LOW_8: fits = low(3); break;
    case LOW_16: fits = low(4); break;
    case BRANCH19: fits = jump(19, 5); break;
    case BRANCH26: case CALL26: fits = jump(26, 0); break;
    }
    std::memcpy(at, &w, 4);
    return fits;
}
// a jump of the JIT's own, from a second stencil on to the next instruction
constexpr std::uint32_t jump_size = 4;
void put_jump(unsigned char* at, std::uint64_t to, std::uint64_t place)
{
    static constexpr std::uint32_t b = 0x14000000;
    std::memcpy(at, &b, 4);
    fill(at, BRANCH26, to, place);   // (within the function's code, which is in the cache's 32 MiB)
}
constexpr unsigned char filling = 0;   // (udf)
#else
bool fill(unsigned char* at, HoleKind kind, std::uint64_t v, std::uint64_t place)
{
    if (kind == ABS64) {
        std::memcpy(at, &v, 8);
        return true;
    }
    const auto x = static_cast<std::int64_t>(kind == PC32 ? v - place : v);
    const auto x32 = static_cast<std::uint32_t>(x);
    std::memcpy(at, &x32, 4);
    return kind == ABS32U ? x >= 0 && x <= std::int64_t{UINT32_MAX} : x >= INT32_MIN && x <= INT32_MAX;
}
constexpr std::uint32_t jump_size = 5;
void put_jump(unsigned char* at, std::uint64_t to, std::uint64_t place)
{
    at[0] = 0xe9;
    fill(at + 1, PC32, to - 4, place + 1);
}
constexpr unsigned char filling = 0xcc;   // (int3)
#endif

// The functions that code calls and that a call does not reach from everywhere in the cache (arm64: 128 MiB): each has a jump of its
// own at the end of the code that calls it
struct Far {
#if defined(__aarch64__)
    static constexpr std::uint32_t size = 16;
    std::vector<std::pair<std::uint64_t, std::uint32_t>> jumps;   // where to, and its place in the code
    static bool called(const Hole& h) { return h.kind == CALL26; }
    // (for each of a stencil's calls, before the code has its place: `at` grows by what it needs)
    void ask(std::uint64_t to, std::uint32_t& at)
    {
#if defined(SNAKEHEAD_VM_JIT_NO_REACH)   // (a test of these jumps: every call by one)
        constexpr std::uint64_t reach = 0;
#else
        constexpr std::uint64_t reach = std::uint64_t{127} << 20;
#endif
        const auto from = reinterpret_cast<std::uint64_t>(cache.base), end = from + cache.size;
        if ((to > from ? to - from : from - to) < reach && (to > end ? to - end : end - to) < reach)
            return;
        for (const auto& j : jumps)
            if (j.first == to)
                return;
        jumps.emplace_back(to, at);
        at += size;
    }
    std::uint64_t way(std::uint64_t to, std::uint64_t home) const
    {
        for (const auto& j : jumps)
            if (j.first == to)
                return home + j.second;
        return to;
    }
    void write(unsigned char* bytes) const
    {
        static constexpr std::uint32_t code[] = {0x58000050, 0xd61f0200};   // ldr x16, .+8; br x16
        for (const auto& [to, at] : jumps) {
            std::memcpy(bytes + at, code, 8);
            std::memcpy(bytes + at + 8, &to, 8);
        }
    }
#else
    static bool called(const Hole&) { return false; }
    void ask(std::uint64_t, std::uint32_t&) {}
    std::uint64_t way(std::uint64_t to, std::uint64_t) const { return to; }
    void write(unsigned char*) const {}
#endif
};

// Room for n bytes: a freed range, or the end; the cache's size where there is none
std::size_t room(std::size_t n)
{
    for (auto& [at, size] : cache.holes)
        if (size >= n)
            return at;
    const std::size_t at = (cache.top + 15) & ~std::size_t{15};
    return at + n <= cache.size ? at : cache.size;
}
// ... taken, once the code is there
void taken(std::size_t at, std::size_t n)
{
    for (std::size_t i = 0; i < cache.holes.size(); i++)
        if (auto& [from, size] = cache.holes[i]; from == at) {
            const auto whole = static_cast<std::uint32_t>((n + 15) & ~std::size_t{15});
            if (size <= whole) {
                cache.holes.erase(cache.holes.begin() + static_cast<std::ptrdiff_t>(i));
            } else {
                from += whole;
                size -= whole;
            }
            return;
        }
}
void give_back(std::uint32_t at, std::uint32_t n)
{
    n = (n + 15) & ~15u;
    auto next = std::lower_bound(cache.holes.begin(), cache.holes.end(), std::pair{at, 0u});
    if (next != cache.holes.end() && at + n == next->first) {
        next->first = at;
        next->second += n;
    } else {
        next = cache.holes.insert(next, {at, n});
    }
    if (next != cache.holes.begin())
        if (const auto before = next - 1; before->first + before->second == next->first) {
            before->second += next->second;
            cache.holes.erase(next);
        }
}

// Where the fields of an object of register r's class start, or 0 where it is not known: a script
// class's type, and no class that keeps them elsewhere than its bases do (a host's).
std::uint32_t fields_at(const Func* fn, std::uint32_t r)
{
    const std::uint64_t plain = align8(sizeof(VObj));
    for (const Func::RegType& rt : fn->rtypes) {
        if (rt.reg != r)
            continue;
        const TypeDesc* d = &fn->image->types[rt.type()];
        if (d->tag == T_OPT)
            d = &fn->image->types[d->a];
        if (d->tag != T_CLASS)
            return 0;
        const VClass* c = fn->image->classrefs[d->a].vc;
        if (c == nullptr || c->exception || c->field_offset != plain)
            return 0;
        for (const auto& [name, k] : linker.classes)
            if (!k->exception && k->field_offset != plain)
                return 0;
        return static_cast<std::uint32_t>(plain);
    }
    return 0;
}

// -- instructions done by a function ----------------------------------------------------------------

// Each does what the dispatch loop's case does, by the same functions: 0, 1 with an exception
// pending, or 2 having done nothing (the interpreter does it).
using Helper = std::uint64_t (*)(Word* R, std::uint32_t ins, const Image* im, const std::uint32_t* ip, Cell* cell);

#define JH(name) std::uint64_t name([[maybe_unused]] Word* R, [[maybe_unused]] std::uint32_t ins, [[maybe_unused]] const Image* im, \
                                    [[maybe_unused]] const std::uint32_t* ip, [[maybe_unused]] Cell* cell)
JH(h_dyn);
JH(h_calln)
{
    Word out;
    out.u = 0;
    const Image* const outer = native_image;
    native_image = im;
    im->natives[ip[1]](R + opA(ins), opB(ins), &out);
    native_image = outer;
    if (raised())
        return 1;
    R[opA(ins)] = out;
    return 0;
}
// What fails with an E goes unseen to a clause that cannot tell (vm.cpp): no exception is made. The answer is then that of
// one all the same (1), and the dispatch loop, which finds none pending, goes on where the frame's ip says.
template <class E>
bool goes_unseen()
{
    Frame& f = frames[nframes - 1];
    const std::uint32_t* const to = unseen(f, &E::descriptor);
    if (to != nullptr)
        f.ip = to;
    return to != nullptr;
}
JH(h_dget)
{
    Object* d = R[opB(ins)].p;
    Word v;
    if (!is_a_dict(d)) {
        if (is_dict_s(d) ? dict<str, Word>::of_object(static_cast<VDictS*>(d)).found(as_str(R[opC(ins)]), v)
                         : dict<Int, Word>::of_object(static_cast<VDictI*>(d)).found(iv(R[opC(ins)]), v)) [[likely]] {
            R[opA(ins)] = v;
            return 0;
        }
        if (goes_unseen<KeyError>())
            return 1;
    }
    if (!(is_dict_s(d) ? dict<str, Word>::of_object(static_cast<VDictS*>(d)).item(as_str(R[opC(ins)]), v)
          : is_a_dict(d) ? dict<AnyKey, Word>::of_object(static_cast<VDictA*>(d)).item(AnyKey{R[opC(ins)]}, v)
                         : dict<Int, Word>::of_object(static_cast<VDictI*>(d)).item(iv(R[opC(ins)]), v)))
        return 1;
    R[opA(ins)] = v;
    return 0;
}
JH(h_dset)
{
    Object* d = R[opA(ins)].p;
    if (has_strs(d))
        with_strs(d, [&](auto o) { o.set(as_str(R[opB(ins)]), R[opC(ins)]); });
    else
        dict<Int, Word>::of_object(static_cast<VDictI*>(d)).set(iv(R[opB(ins)]), R[opC(ins)]);
    return 0;
}
JH(h_din)
{
    Object* d = R[opC(ins)].p;
    R[opA(ins)] = wi(has_strs(d) ? with_strs(d, [&](auto o) { return o.contains(as_str(R[opB(ins)])); })
                                  : dict<Int, Word>::of_object(static_cast<VDictI*>(d)).contains(iv(R[opB(ins)])));
    return 0;
}
JH(h_eqs) { R[opA(ins)] = wi(as_str(R[opB(ins)]) == as_str(R[opC(ins)])); return 0; }
JH(h_nes) { R[opA(ins)] = wi(!(as_str(R[opB(ins)]) == as_str(R[opC(ins)]))); return 0; }
JH(h_strlen) { R[opA(ins)] = wi(as_str(R[opB(ins)]).size().value()); return 0; }
JH(h_sget)
{
    str c = snakehead::unfilled<str>();
    if (!snakehead::detail::in_reach(iv(R[opC(ins)]), as_str(R[opB(ins)]).size().value()) && goes_unseen<IndexError>()) [[unlikely]]
        return 1;
    if (!as_str(R[opB(ins)]).item(iv(R[opC(ins)]), c))
        return 1;
    R[opA(ins)] = of_str(c);
    return 0;
}
JH(h_concat) { R[opA(ins)] = of_str(as_str(R[opB(ins)]) + as_str(R[opC(ins)])); return 0; }
JH(h_grow) { const Word v = str_append(R[opA(ins)], R[opB(ins)], R[opC(ins)]); R[opA(ins)] = v; return 0; }
JH(h_share) { str_share(R[opA(ins)], R[opB(ins)]); return 0; }
JH(h_lgetv)
{
    if (!snakehead::detail::in_reach(iv(R[opC(ins)]), own_list_size(R[opB(ins)].p)) && goes_unseen<IndexError>()) [[unlikely]]
        return 1;
    const Word v = list_get_checked(R[opB(ins)].p, iv(R[opC(ins)]));
    if (raised())
        return 1;
    R[opA(ins)] = v;
    return 0;
}
// (LGETV and LSETV of an Any)
JH(h_lget_any) { return item_of_any(R[opB(ins)], iv(R[opC(ins)]), im, ip[1] & ~any_list, &R[opA(ins)]) ? 0 : 1; }
JH(h_lset_any) { return set_item_of_any(R[opA(ins)], iv(R[opB(ins)]), R[opC(ins)], im, ip[1] & ~any_list) ? 0 : 1; }
JH(h_lsetv) { list_set_checked(R[opA(ins)].p, iv(R[opB(ins)]), R[opC(ins)]); return raised() ? 1 : 0; }
JH(h_is) { R[opA(ins)] = wi(R[opB(ins)].u == R[opC(ins)].u || same_typebox(R[opB(ins)], R[opC(ins)])); return 0; }
JH(h_newtup)
{
    const std::uint32_t b = opB(ins), n = opC(ins);
    Object* t = new_tuple(n, tref_of(im, ip[1]));
    for (std::uint32_t i = 0; i < n; i++)
        fields_of(t)[i] = R[b + i];
    R[opA(ins)] = wp(t);
    return 0;
}
JH(h_isinst)
{
    Object* o = R[opB(ins)].p;
    R[opA(ins)] = wi(o != nullptr && is_instance(o, im->classrefs[ip[1]].desc));
    return 0;
}
JH(h_box)
{
    const Word v = opC(ins) == 2 ? box_field(R[opB(ins)], im, ip[1]) : box_as(R[opB(ins)], im, ip[1], opC(ins) != 0);
    if (raised())
        return 1;
    R[opA(ins)] = v;
    return 0;
}
void learn(Cell* cell, std::uint64_t place);
// While the VM records (record.inc): what comes to the instruction at ip, called where a cell learns of it. So every class that a cell
// ever held is in the record, whatever becomes of the cell and of the code
#if SNAKEHEAD_VM_RECORD
inline bool recording() { return record::on; }
inline void noted(const std::uint32_t* ip, const Word* R)
{
    if (record::on) [[unlikely]]
        record::operands(ip, R);
}
inline void noted_first(const std::uint32_t* ip, Word w)
{
    if (record::on) [[unlikely]]
        record::first_operand(ip, w);
}
void h_sampled(std::int32_t* left) { record::sampled(left); }
#else
inline constexpr bool recording() { return false; }
inline void noted(const std::uint32_t*, const Word*) {}
inline void noted_first(const std::uint32_t*, Word) {}
#endif
JH(h_dynto)
{
    if (Word v; im->types[ip[1]].tag == T_TUPLE && plain_tuple_to(R[opB(ins)], im, im->types[ip[1]], ip[1], &v)) {
        R[opA(ins)] = v;
        return 0;
    }
    // (an object of the class, or a str: itself, which the cell knows by its type from then on)
    if (Word v; cell != nullptr && plain_word(im, ip[1], R[opB(ins)], &v)) {
        cache.asked++;
        if (anyw::is_ref(v)) {
            noted(ip, R);
            learn(cell, reinterpret_cast<std::uint64_t>(v.p->type));
        }
        R[opA(ins)] = v;
        return 0;
    }
    const Word v = dyn_convert(R[opB(ins)], im, ip[1], nullptr, static_cast<Given>(opC(ins)));
    if (raised())
        return 1;
    R[opA(ins)] = v;
    return 0;
}

// The instructions of texts, new containers and tests whose time is the runtime's: each as the
// interpreter's case. In a helper so that a loop of them does not leave compiled code at each.
JH(h_more)
{
    const std::uint32_t a = opA(ins), b = opB(ins), c = opC(ins);
    Word v;
    v.u = 0;
    switch (static_cast<Op>(ins & 0xff)) {
    case LTS: v = wi(as_str(R[b]) < as_str(R[c])); break;
    case LES: v = wi(as_str(R[b]) <= as_str(R[c])); break;
    case GTS: v = wi(as_str(R[c]) < as_str(R[b])); break;
    case GES: v = wi(as_str(R[c]) <= as_str(R[b])); break;
    case STRMUL: v = of_str(as_str(R[b]) * iv(R[c])); break;
    case SLICE: v = of_str(as_str(R[b]).slice(iv(R[c]), iv(R[c + 1]))); break;
    case SIN: v = wi(as_str(R[c]).contains(as_str(R[b]))); break;
    case JOIN: {
        std::string s;
        for (std::uint32_t i = 0; i < c; i++)
            s += as_str(R[b + i]).view();
        v = of_str(str(std::string_view(s)));
        break;
    }
    case TOSTR: case REPR: {
        const bool shown = (ins & 0xff) == TOSTR;
        if (shown && im->types[ip[1]].tag == T_STR) {
            v = R[b];
            break;
        }
        const std::string text = text_of(R[b], im, ip[1], shown);
        if (raised()) {
            if (shown && b == a)
                print_before(R, a, ip + 2);
            return 1;
        }
        v = of_str(str(std::string_view(text)));
        break;
    }
    case POWI: v = wI(ipow(iv(R[b]), iv(R[c]))); break;
    case FDIVF: v = wf(floordiv(R[b].f, R[c].f)); break;
    case MODF: v = wf(mod(R[b].f, R[c].f)); break;
    case PARSEI: v = wI(parse_int(as_str(R[b]))); break;
    case PARSEF: v = wf(parse_float(as_str(R[b]))); break;
    case FIXED: v = of_str(str(std::string_view(fixed(R[b].f, static_cast<int>(c))))); break;
    case NEWLIST: {
        Object* l = new_list(ip[1], c);
        if (l->type == &ListObject<Word>::gc_type && c != 0) {
            auto& items = static_cast<ListObject<Word>*>(l)->items;
            items.insert(items.end(), R + b, R + b + c);
        } else {
            for (std::uint32_t i = 0; i < c; i++)
                list_append(l, R[b + i]);
        }
        v = wp(l);
        break;
    }
    case LSLICE:
        v = wp(visit_own_list(R[b].p, [&](auto l) -> Object* { return l.slice(iv(R[c]), iv(R[c + 1])).object(); }));
        break;
    case NEWDICT:
        v = wp((b & 1) != 0 ? new_dict_of<str>(static_cast<int>(c) - 1, b >> 1) : new_dict_of<Int>(static_cast<int>(c) - 1, b >> 1));
        break;
    case DLEN: {
        Object* d = R[b].p;
        v = wi(is_dict_s(d) ? dict<str, Word>::of_object(static_cast<VDictS*>(d)).size().value()
               : is_a_dict(d) ? static_cast<VDictA*>(d)->table.used
                              : dict<Int, Word>::of_object(static_cast<VDictI*>(d)).size().value());
        break;
    }
    case TRUTH: v = wi(truth(R[b], im, ip[1])); break;
    case ANYIS: v = wi(any_isinstance(R[b], im, (c & 1) != 0, ip[1]) ? 1 : 0); break;
    case FUNC: {
        const Func* f = im->funcrefs[ip[1]];
        if (c == 0 && b == 1) {
            v = wp(function_value(f));
            break;
        }
        FnObj* o = new_fn(f, nullptr, c);
        for (std::uint32_t i = 0; i < c; i++)
            shade_word(o->caps()[i] = R[b + i]);
        v = wp(o);
        break;
    }
    default: vm_fatal("the JIT met an instruction its helper does not have");
    }
    if (raised())
        return 1;
    R[a] = v;
    return 0;
}

std::uint32_t dyn_word(const Image* im, const std::uint32_t* ip)
{
    return (ip[0] & 0xff) == QDYN ? im->qslots[ip[1]]->w : ip[1];
}
// A class and its place into a cell: where the class is already, or nothing is; else instead of another but
// for the first
void learn(Cell* cell, std::uint64_t place)
{
    int at = 0;
    while (at < ways && cell->place[at] != 0 && ((cell->place[at] ^ place) & ~other_way) << 16 != 0)
        at++;
    __atomic_store_n(&cell->place[at < ways ? at : 1 + static_cast<int>((place & 0xffffffffffff) / 64 % (ways - 1))], place, __ATOMIC_RELEASE);
}
void learn(CallCell* cell, const Target* to)
{
    int at = 0;
    const auto same = [&](const Target* old) { return old->cls == to->cls && (old->callee == to->callee || (reinterpret_cast<std::uintptr_t>(old->cls) & ~converts) != reinterpret_cast<std::uintptr_t>(&fn_class_gctype())); };
    while (at < ways && cell->target[at]->cls != nullptr && !same(cell->target[at]))
        at++;
    __atomic_store_n(&cell->target[at < ways ? at : 1 + static_cast<int>((reinterpret_cast<std::uintptr_t>(to->cls) ^ reinterpret_cast<std::uintptr_t>(to->callee)) / 64 % (ways - 1))], to, __ATOMIC_RELEASE);
}
// DYN and DYN2 of an attribute, by the interpreter's own function and with its cache of the instruction. What
// that says may be read or written with no more than the class compared (FieldEntry::at) goes into the
// stencil's cell; there is no other condition here, so that the two cannot differ.
JH(h_attr)
{
    cache.asked++;
    const std::uint32_t w = dyn_word(im, ip);
    const auto op = static_cast<DOp>(w & 0xff);
    const bool two = (ip[0] & 0xff) == DYN2;
    Word pair[2] = {R[opB(ins)], R[two ? opC(ins) : opB(ins) + 1]};
    const std::string_view name = const_name(im, w >> 8);
    if (const VClass* const c = script_class(pair[0]); c != nullptr) {
        FieldEntry own;
        FieldEntry* e = (ip[0] & 0xff) == QDYN ? &im->qslots[ip[1]]->field : entry_at<FieldEntry>(ip + 2, c);
        if (e == nullptr)
            e = &own;
        if (bool ran = false; dyn_attr_fast(op, pair, name, e, &R[opA(ins)], &ran)) {
            if (raised())
                return 1;
            if (ran)
                return 0;
            const auto cls = reinterpret_cast<std::uint64_t>(&c->gctype);
            const auto learn = [&](Cell* to, std::uint64_t place) {   // (the result may lie over the object)
                noted_first(ip, pair[0]);
                jit::learn(to, place);
            };
            if (e->c == c && e->at >= 0 && e->at % 8 == 0 && e->at / 8 <= 0xffff && (cls >> 48) == 0)
                learn(cell, cls | static_cast<std::uint64_t>(e->at / 8) << 48);
            else if (e->c == c && e->i >= 0 && e->i < (c->set_slot < 0 ? 256 : 60) && e->how != 0 && (cls >> 48) == 0
                     && (op == DOp::GetAttr || e->how != 4 || c->image->types[c->field_types[static_cast<std::size_t>(e->i)]].tag == T_ANY))   // (an object stored is looked at)
                learn(cell, cls | other_way | static_cast<std::uint64_t>(static_cast<std::uint32_t>(e->i) | (e->how - 1u) << how_shift | (c->set_slot < 0 ? 0 : recorded)) << 48);
            return 0;
        }
    }
    const Word v = dyn_exec(op, name, pair, two ? 2 : opC(ins));
    if (raised())
        return 1;
    R[opA(ins)] = v;
    return 0;
}

constexpr Target no_target{};
// The target for a class's objects and a function, or for a function value of it (c null): made once, kept as long as the VM
std::mutex targets_lock;
std::map<std::tuple<const VClass*, const Func*, std::uint32_t>, Target> targets;
// How f's result becomes an Any (box_dynamic's cases that need no call)
std::uint8_t boxes_of(const Func* f)
{
    if (f->boxes == 0) {
        const auto how = [&](std::uint32_t t) -> std::uint8_t {
            const TypeDesc* d = &f->image->types[t];
            switch (d->tag) {
            case T_INT: return box_int_;
            case T_BOOL: return box_bool_;
            case T_FLOAT: return box_float_;
            case T_OPT: d = &f->image->types[d->a]; return d->tag == T_STR || d->tag == T_CLASS ? box_same : box_asked;
            case T_NONE: case T_STR: case T_CLASS: return box_same;
            default: return box_asked;
            }
        };
        f->boxes = f->rtype != 0 ? how(f->rtype - 1) : std::uint8_t{box_same};
    }
    return f->boxes;
}
const Target* target_of(const VClass* c, const Func* f, bool box, bool convert)
{
    if (box)   // (None, a str and an object are an Any's words as they are)
        box = boxes_of(f) != box_same;
    const std::lock_guard<std::mutex> held(targets_lock);
    if (c != nullptr && snakehead::load(c->hides))   // (set by another thread since h_fill asked: hides() voids what is here, and no more after)
        return &no_target;
    const auto bytes = [](std::uint32_t n) { return n * static_cast<std::uint32_t>(sizeof(Word)); };
    return &targets.try_emplace({c, f, f->nregs}, Target{reinterpret_cast<const void*>(reinterpret_cast<std::uintptr_t>(c != nullptr ? &c->gctype : &fn_class_gctype()) | (convert ? converts : 0)), f, bytes(f->nregs), bytes(f->nparams), box ? std::uint32_t{M_BOXRET} << 16 : 0}).first->second;
}

// PUSHED's: the frame of a call of f from the instruction at ip (its `words` with it), its
// arguments at base, what the stencil goes on to as its answer
[[gnu::always_inline]] inline std::uint64_t pushed(const Func* f, Word* base, std::uint32_t a, const std::uint32_t* next, ResumeMode mode,
                                                   FnObj* o, Cell* cont)
{
    frames[nframes - 1].ip = next;
    if (!push_frame(f, base, static_cast<std::uint16_t>(a), mode))
        return 2;
    if (o != nullptr)
        for (std::uint32_t i = 0; i < o->ncap; i++)
            base[f->nparams + i] = o->caps()[i];
    if (mode == M_NEXT)   // (RET's stencil does not box: such a frame returns by the interpreter)
        frames[nframes - 1].jret = cont;
    return counted(f) && f->jit_code != nullptr ? reinterpret_cast<std::uint64_t>(f->jit_code) : 1;
}
JH(h_callf)
{
    const std::uint32_t a = opA(ins);
    auto* o = static_cast<FnObj*>(R[a].p);
    Word* base = R + a + 1;
    if (o->self_ != nullptr) {
        base = R + a;
        R[a] = wp(o->self_);
    }
    return pushed(o->fn, base, a, ip + 1, M_NEXT, o, cell);
}
JH(h_callm)
{
    const std::uint32_t a = opA(ins);
    const Func* f = method_by_name(R[a].p, ip + 2, im->consts[ip[1]]);
    if (f == nullptr) {   // (AttributeError pending)
        frames[nframes - 1].ip = ip + 2;
        return 2;
    }
    return pushed(f, R + a, a, ip + 2, M_NEXT, nullptr, cell);
}
// What a class has for an operation or a call: looked up by name once, and remembered here by the class, the operation (DOp::Call: __call__) and
// the number of the arguments (an operator's: 1, or 2 of a reflected one). Null: h_oper and h_fill ask the runtime
struct Found {
    const VClass* c = nullptr;
    const Func* f = nullptr;
    std::uint32_t n = 0;
    DOp op = DOp::Add;
    ResumeMode mode = M_NEXT;
    std::uint8_t flags = 0;
};
Found found[256];
Found& found_at(const VClass* c, DOp op, std::uint32_t n)
{
    return found[(reinterpret_cast<std::uintptr_t>(c) / 64 + static_cast<std::uint32_t>(op) * 5 + n) % std::size(found)];
}
// The __call__ of an object that is called, as a method of it is, or null (dyn_exec's then)
const Func* call_method(Word self, std::uint32_t n, std::uint8_t* flags)
{
    SNAKEHEAD_VM_DEFER(foreign(self), nullptr)
    const VClass* const c = script_class(self);
    if (c == nullptr)
        return nullptr;
    Found& e = found_at(c, DOp::Call, n);
    if (e.c != c || e.op != DOp::Call || e.n != n) {
        const Func* const f = find_method(c, "__call__");
        const std::uint8_t how = f != nullptr ? direct_flags(f, n, 1) : std::uint8_t{0};
        e = Found{c, (how & D_DIRECT) != 0 ? f : nullptr, n, DOp::Call, M_NEXT, how};
    }
    *flags = e.flags;
    return e.f;
}
// FILL's: a call of dynamic code (stencils.cpp has its answers), as the interpreter's case makes it: the frame of a
// function of the program pushed, its arguments converted in their window, and anything else done here
std::uint64_t h_fill(Word* R, std::uint32_t ins, const std::uint32_t* ip, CallCell* cell, void* cont, void* boxed)
{
    const Image* const im = frames[nframes - 1].fn->image;
    std::uint32_t w = dyn_word(im, ip);
    const std::uint32_t a = opA(ins), n = opC(ins);
    Word* const x = R + opB(ins);
#if SNAKEHEAD_VM_LOADING
    // (a module's function that is given what it takes, by the module's name)
    Callee* const callee = static_cast<DOp>(w & 0xff) == DOp::CallMethod && is_module(x[0]) ? module_callee(x[0], const_name(im, w >> 8)) : nullptr;
    if (callee != nullptr && callee->direct != nullptr && callee->n == n) [[likely]] {
        const Func* const f = callee->direct;
        const bool box = callee->boxes;
        frames[nframes - 1].ip = ip + 2;
        if (!push_frame(f, x + 1, static_cast<std::uint16_t>(a), box ? M_BOXRET : M_NEXT))
            return 2;
        frames[nframes - 1].jret = box ? boxed : cont;
        return counted(f) && f->jit_code != nullptr ? reinterpret_cast<std::uint64_t>(f->jit_code) : 3;
    }
#endif
    const auto op = by_module(static_cast<DOp>(w & 0xff), x, im, &w);
    const bool replaced = op != static_cast<DOp>(dyn_word(im, ip) & 0xff);   // (DCALL looks for a method of x[0])
#if SNAKEHEAD_VM_BORDER
    if (Word v; op == DOp::Call && (w >> 8) == 0 && call_compiled(x, n, &v)) {
        if (raised())
            return 2;
        R[a] = v;
        return 4;
    }
#endif
    const VClass* const c = op == DOp::CallMethod ? script_class(x[0]) : nullptr;
    MethodEntry* const e = c == nullptr ? nullptr : (ip[0] & 0xff) == QDYN ? &im->qslots[ip[1]]->method : entry_at<MethodEntry>(ip + 2, c);
    std::uint32_t skip;
    bool fn_value;
    std::uint8_t flags;
    const Func* f = dyn_direct(op, x, n, im, w, e, &skip, &fn_value, &flags);
    cache.asked += cell != nullptr && f != nullptr;
#if SNAKEHEAD_VM_LOADING
    if (callee != nullptr && replaced && f != nullptr && (flags & ~D_BOX) == D_DIRECT && static_cast<FnObj*>(x[0].p)->self_ == nullptr && static_cast<FnObj*>(x[0].p)->ncap == 0) {
        if ((flags & D_BOX) != 0)
            (void)boxes_of(f);
        callee->n = n;
        callee->boxes = (flags & D_BOX) != 0;
        callee->direct = f;
    }
#endif
    if (cell != nullptr && f != nullptr && !replaced && (flags & ~(D_BOX | D_CONVERT)) == D_DIRECT && f->jit_code != nullptr
        && (c != nullptr ? !snakehead::load(c->hides) : fn_value && static_cast<FnObj*>(x[0].p)->self_ == nullptr)) {
        // (what DCALL does without a call from now on)
        const Target* const to = target_of(c, f, (flags & D_BOX) != 0, (flags & D_CONVERT) != 0);
        noted(ip, R);
        learn(cell, to);
        if (to != &no_target)
            return 1;
    }
    if (f == nullptr && op == DOp::Call && (w >> 8) == 0 && (f = call_method(x[0], n, &flags)) != nullptr) {
        skip = 1;
        fn_value = false;
    }
    FnObj* o = f != nullptr && fn_value ? static_cast<FnObj*>(x[0].p) : nullptr;
    // (a bound method's object first, where the value was)
    Word* base = o != nullptr && o->self_ == nullptr ? x + 1 : x;
    bool box = (flags & D_BOX) != 0;
    // (the defaults after the arguments given: room for them, and a root)
    if (f != nullptr && (flags & D_FILL) != 0 && base + f->nparams > regs + SNAKEHEAD_VM_REGISTERS)
        f = nullptr;
    if (f != nullptr) {
        if (o != nullptr && o->self_ != nullptr)
            x[0] = wp(o->self_);
        if ((flags & D_FILL) != 0) {
            const std::uint32_t given = fn_value ? n - 1 + skip : n;
            if (base + f->nparams > regs_used)
                regs_used = base + f->nparams;
            for (std::uint32_t i = given; i < f->nparams; i++)
                base[i].u = 0;
            for (std::uint32_t i = given; i < f->nparams; i++)
                base[i] = default_word(f->params[i], f->image);
            if (raised())
                return 2;
        }
        if ((flags & D_CONVERT) != 0)
            for (std::uint32_t i = skip; i < f->nparams; i++) {
                if (f->image->types[f->ptypes[i] - 1].any_value())
                    continue;
                const Word v = dyn_convert(base[i], f->image, f->ptypes[i] - 1, nullptr, lent_to(f, i));
                if (raised())
                    return 2;
                base[i] = v;
            }
    } else {
        f = dyn_bind_kw(op, x, n, im, w, &base, &o, &box);   // (with keywords)
        if (raised())
            return 2;
        if (f == nullptr) {
            const Word v = dyn_exec(op, const_name(im, w >> 8), x, n);
            if (raised())
                return 2;
            R[a] = v;
            return 4;
        }
    }
    frames[nframes - 1].ip = ip + 2;
    if (!push_frame(f, base, static_cast<std::uint16_t>(a), box ? M_BOXRET : M_NEXT))
        return 2;
    if (o != nullptr)
        for (std::uint32_t i = 0; i < o->ncap; i++)
            base[f->nparams + i] = o->caps()[i];
    if (box)
        (void)boxes_of(f);
    frames[nframes - 1].jret = box ? boxed : cont;
    return counted(f) && f->jit_code != nullptr ? reinterpret_cast<std::uint64_t>(f->jit_code) : 3;
}
// Where OPERS and OPERATED, which are in the cache once for all (shared_code), go on, and what t holds there
struct Going {
    std::uint64_t code, t;
};
std::uint64_t shared_code(StencilId id);
// ... out of compiled code, with the answer `r` for the dispatch loop
Going leaves(std::uint64_t r) { return {shared_code(ST_LEAVES), r}; }
Going raises(const Frame& fr, const std::uint32_t* ip) { return leaves(raised_bit | static_cast<std::uint64_t>(ip - fr.fn->code)); }
// ... with the instruction at ip of the frame fr, the top one
Going goes_to(const Frame& fr, const std::uint32_t* ip)
{
    const auto pc = static_cast<std::uint32_t>(ip - fr.fn->code);
    const FnCode* const code = fr.fn->jit;   // (none any more where the function was defined anew meanwhile)
    if (code != nullptr)
        if (const FnCode::Entry e = code->entries[pc]; e.at != 0 && e.f < 0) [[likely]]
            return {reinterpret_cast<std::uint64_t>(cache.base + e.at), e.t >= 0 ? fr.base[e.t].u : 0};
    return leaves(pc);
}
double as_float(Word w) { return anyw::is_float(w) ? any_float(w) : static_cast<double>(static_cast<std::int64_t>(w.u << 16) >> 16); }
// OPERS': the operation of dynamic code at ip on two values that its stencil does not take. Where one is an object whose class has a method
// for it, the method's frame, above this one's registers, so that the operands stay for operated()
Going h_oper(Word* R, const std::uint32_t* ip)
{
    Frame& fr = frames[nframes - 1];
    fr.ip = ip;
    const Image* const im = fr.fn->image;
    const std::uint32_t ins = *ip;
    const auto op = static_cast<DOp>(dyn_word(im, ip) & 0xff);
    const Word a = R[opB(ins)], b = R[(ins & 0xff) == DYN2 ? opC(ins) : opB(ins) + 1];
    if (anyw::is_ref(a) || anyw::is_ref(b)) {
        const VClass *c = script_class(a), *const cb = script_class(b);
        const bool reflected = c == nullptr;
        if (reflected ? (c = cb) != nullptr && (anyw::is_int48(a) || anyw::is_float(a)) : cb == nullptr || cb == c) {
            const std::uint32_t n = reflected ? 2 : 1;
            Found e = found_at(c, op, n);
            if (e.c != c || e.op != op || e.n != n || snakehead::load(c->hides) || hidden_methods(c)) {
                bool own_inplace = false;
                std::uint8_t flags = 0;
                const Func* const f = operator_method(op, a, b, &flags, &own_inplace);
                e = Found{c, f, n, op, own_inplace ? M_OPERIN : M_OPER, flags};
                found_at(c, op, n) = e;
            }
            Word* const base = R + fr.fn->nregs;
            if (const Func* const f = e.f; f != nullptr && base + f->nregs <= regs + SNAKEHEAD_VM_REGISTERS) {
                Word other = reflected ? a : b;
                if ((e.flags & D_CONVERT) != 0) {
                    other = dyn_convert(other, f->image, f->ptypes[1] - 1, nullptr, lent_to(f, 1));
                    if (raised())
                        return raises(fr, ip);
                }
                base[0] = reflected ? b : a;
                base[1] = other;
                fr.ip = ip + 2;
                if (!push_frame(f, base, fr.fn->nregs, e.mode)) {
                    fr.ip = ip;
                    return raises(fr, ip);
                }
                frames[nframes - 1].jret = reinterpret_cast<void*>(shared_code(ST_OPERATED));
                return counted(f) && f->jit_code != nullptr ? Going{reinterpret_cast<std::uint64_t>(f->jit_code), 0} : leaves(0);
            }
        }
    } else if ((op == DOp::Pow || op == DOp::IPow) && (anyw::is_float(a) || anyw::is_float(b)) && (anyw::is_float(a) || anyw::is_int48(a))
               && (anyw::is_float(b) || anyw::is_int48(b)) && (as_float(a) >= 0.0 || std::floor(as_float(b)) == as_float(b))) {   // (else a complex)
        const double r = fpow(as_float(a), as_float(b));
        if (raised())
            return raises(fr, ip);
        R[opA(ins)] = box_float(r);
        return goes_to(fr, ip + 2);
    }
    return h_dyn(R, ins, im, ip, nullptr) != 0 ? raises(fr, ip) : goes_to(fr, ip + 2);
}
// The value of the DYN or the DYN2 at ip whose method f returned v (RET, and OPERATED of compiled code); an exception may be pending
void operated(Word* R, const std::uint32_t* ip, const Func* f, ResumeMode mode, Word v)
{
    const std::uint32_t ins = *ip;
    if (f->rtype != 0 || is_typebox(v))
        v = operator_result(f, mode, v, static_cast<DOp>(dyn_word(frames[nframes - 1].fn->image, ip) & 0xff), R[opB(ins)],
                            R[(ins & 0xff) == DYN2 ? opC(ins) : opB(ins) + 1]);
    if (!raised())
        R[opA(ins)] = v;
}
// OPERATED's: the frame above the top one has just returned v
Going h_operated(Word v)
{
    Frame& fr = frames[nframes - 1];
    const Frame& was = frames[nframes];
    const std::uint32_t* const ip = fr.ip - 2;
    fr.ip = ip;
    operated(fr.base, ip, was.fn, was.mode, v);
    return raised() ? raises(fr, ip) : goes_to(fr, ip + 2);
}
// The arguments at base of a call that `to` says are converted, as h_fill does it; 1 with an exception pending
std::uint64_t h_convert(Word* base, const Target* to)
{
    const Func* const f = static_cast<const Func*>(to->callee);
    const bool method = (reinterpret_cast<std::uintptr_t>(to->cls) & ~converts) != reinterpret_cast<std::uintptr_t>(&fn_class_gctype());
    for (std::uint32_t i = method ? 1 : 0; i < f->nparams; i++) {
        const std::uint32_t t = f->ptypes[i] - 1;
        if (f->image->types[t].any_value())
            continue;
        Word v;
        if (!plain_word(f->image, t, base[i], &v)) {
            v = dyn_convert(base[i], f->image, t, nullptr, lent_to(f, i));
            if (raised())
                return 1;
        }
        base[i] = v;
    }
    return 0;
}
// BOXED's, for a type of box_asked: the word at `at`, which callee returned; 1 with an exception pending (a typed dict that
// no Any holds)
std::uint64_t h_boxed(const Func* callee, Word* at)
{
    const Word v = box_dynamic(*at, callee->image, callee->rtype - 1);
    if (raised())
        return 1;
    *at = v;
    return 0;
}
// Whether == of a class's objects and one another, or None, is `is`: neither it nor a base has a method for it
bool by_identity(const VClass* c)
{
    if (c->by_identity == 0) {
        bool plain = find_method(c, "__eq__") == nullptr && find_method(c, "__ne__") == nullptr;
        for (const VClass* k = c; k != nullptr; k = base_of(k))
            plain = plain && !k->dataclass_eq && !k->namedtuple && !k->exception;
        c->by_identity = plain ? 1 : 2;
    }
    return c->by_identity == 1;
}
bool equal_fast(DOp op, Word a, Word b, Word* out, Cell* cell, const std::uint32_t* ip, const Word* R)
{
    if (op != DOp::Eq && op != DOp::Ne)
        return false;
    const auto plain = [](Word x) {
        const VClass* const c = script_class(x);
        return c != nullptr && by_identity(c);
    };
    if ((a.u != 0 && !plain(a)) || (b.u != 0 && !plain(b)))
        return false;
    // (the classes for the stencils' own test: same_value, EQ_MORE)
    noted(ip, R);
    for (const Word x : {a, b})
        if (cell != nullptr && x.u != 0)
            learn(cell, reinterpret_cast<std::uint64_t>(x.p->type));
    *out = wi((a.u == b.u) == (op == DOp::Eq));
    return true;
}
// b[i] of a bytes or a bytearray, and b[i] = an int from 0 to 255 of a bytearray, i an int within it: null for the rest
unsigned char* byte_at(Word b, Word i)
{
    if (any_kind(b) != A_OBJ || !anyw::is_int48(i))
        return nullptr;
    unsigned char* data;
    std::int64_t n;
    if (b.p->type == &BytesObject::gc_type) {
        data = static_cast<BytesObject*>(b.p)->data();
        n = static_cast<std::int64_t>(static_cast<BytesObject*>(b.p)->size);
#if !defined(SNAKEHEAD_THREADS)   // (else under its lock)
    } else if (b.p->type == &ByteArrayObject::gc_type) {
        data = static_cast<ByteArrayObject*>(b.p)->items.begin();
        n = static_cast<std::int64_t>(static_cast<ByteArrayObject*>(b.p)->items.size());
#endif
    } else {
        return nullptr;
    }
    std::int64_t at = static_cast<std::int64_t>(i.u << 16) >> 16;
    at = at < 0 ? at + n : at;
    return at < 0 || at >= n ? nullptr : data + at;
}
bool item_fast(const Word* x, Word* out)
{
    if (const unsigned char* const b = byte_at(x[0], x[1])) {
        out->u = anyw::int_tag | *b;
        return true;
    }
    return dyn_item_fast(x, out);
}
bool setitem_fast(const Word* x)
{
    if (anyw::is_int48(x[2]) && (x[2].u & anyw::payload) <= 255 && any_kind(x[0]) == A_OBJ && x[0].p->type == &ByteArrayObject::gc_type)
        if (unsigned char* const b = byte_at(x[0], x[1])) {
            *b = static_cast<unsigned char>(x[2].u);
            return true;
        }
    return dyn_setitem_fast(x);
}
// A dynamic operation that is no call, as the interpreter's cases do it
JH(h_dyn)
{
    const std::uint32_t w = dyn_word(im, ip), a = opA(ins), b = opB(ins);
    const auto op = static_cast<DOp>(w & 0xff);
    Word v;
    if ((ins & 0xff) == DYN2) {
        Word x[2] = {R[b], R[opC(ins)]};
        if (op == DOp::GetItem ? item_fast(x, &R[a])
                               : equal_fast(op, x[0], x[1], &R[a], cell, ip, R) || dyn_ints(op, x[0], x[1], &R[a]) || dyn_fast(op, x, &R[a]) || dyn_strs(op, x[0], x[1], &R[a]))
            return 0;
        v = dyn_exec(op, const_name(im, w >> 8), x, 2);
    } else {
        if (op == DOp::GetItem ? item_fast(R + b, &R[a]) : op != DOp::SetItem && dyn_fast(op, R + b, &R[a]))
            return 0;
        if (op == DOp::SetItem && setitem_fast(R + b)) {
            R[a].u = 0;
            return 0;
        }
        v = dyn_exec(op, const_name(im, w >> 8), R + b, opC(ins));
    }
    if (raised())
        return 1;
    R[a] = v;
    return 0;
}
// a ** b of two Anys: of floats at once
JH(h_dpow)
{
    const Word x[2] = {R[opB(ins)], R[opC(ins)]};
    if (anyw::is_float(x[0]) && anyw::is_float(x[1])) [[likely]] {
        const double base = any_float(x[0]);
        if (base > 0.0) [[likely]]
            if (const double r = snakehead::library_pow(base, any_float(x[1])); std::isfinite(r)) [[likely]] {
                R[opA(ins)] = box_float(r);
                return 0;
            }
    }
    return h_dyn(R, ins, im, ip, cell);
}
// The builtins a loop asks most, each by a function of its own: found by the name when the code is made (what a
// module defines itself under such a name, or assigns later, is no Builtin operation)
template <bool Less>
JH(h_least)
{
    const Word x = R[opB(ins)], y = R[opB(ins) + 1];
    if (anyw::is_int48(x) && anyw::is_int48(y)) {
        const auto i = static_cast<std::int64_t>(x.u << 16), j = static_cast<std::int64_t>(y.u << 16);
        R[opA(ins)] = (Less ? j < i : j > i) ? y : x;
        return 0;
    }
    if (anyw::is_float(x) && anyw::is_float(y)) {
        const double i = any_float(x), j = any_float(y);
        R[opA(ins)] = (Less ? j < i : j > i) ? y : x;
        return 0;
    }
    return h_dyn(R, ins, im, ip, cell);
}
// `is` and `is not`: of two types, and of two objects of the program's classes, their addresses (a named tuple may be empty: same_value)
JH(h_is_any)
{
    const auto op = static_cast<DOp>(dyn_word(im, ip) & 0xff);
    const std::uint32_t at = (ip[0] & 0xff) == DYN2 ? opC(ins) : opB(ins) + 1;
    const Word x = R[opB(ins)], y = R[at];
    if (is_typebox(x) && is_typebox(y)) {
        R[opA(ins)] = wi(same_typebox(x, y) == (op == DOp::Is));
        return 0;
    }
    if (is_typebox(x) != is_typebox(y)) {
        R[opA(ins)] = wi(op != DOp::Is);
        return 0;
    }
    const VClass *const c = script_class(x), *const d = script_class(y);
    if (c == nullptr || d == nullptr || c->namedtuple || d->namedtuple)
        return h_dyn(R, ins, im, ip, cell);
    noted(ip, R);
    learn(cell, reinterpret_cast<std::uint64_t>(x.p->type));
    learn(cell, reinterpret_cast<std::uint64_t>(y.p->type));
    R[opA(ins)] = wi((x.u == y.u) == (op == DOp::Is));
    return 0;
}
// The object whose method is called, looked at for the method before the arguments run: its class has it
JH(h_method_there)
{
    const Word x = R[opB(ins)];
    const VClass* const c = script_class(x);
    if (c == nullptr || seen_method(c, as_str(R[opB(ins) + 1]).view()) == nullptr)
        return h_dyn(R, ins, im, ip, cell);
    cache.asked++;
    noted(ip, R);
    learn(cell, reinterpret_cast<std::uint64_t>(x.p->type));
    R[opA(ins)] = x;
    return 0;
}
JH(h_range)
{
    const std::uint32_t n = opC(ins);
    for (std::uint32_t i = 0; i < n; i++)
        if (!anyw::is_int48(R[opB(ins) + i]))
            return h_dyn(R, ins, im, ip, cell);
    const Word v = dyn_range(R + opB(ins), n);
    if (raised())
        return 1;
    R[opA(ins)] = v;
    return 0;
}
JH(h_iter)
{
    const Word v = dyn_iter(R[opB(ins)], true);
    if (raised())
        return 1;
    R[opA(ins)] = v;
    return 0;
}
JH(h_isinstance)
{
    SNAKEHEAD_VM_DEFER(any_foreign(R + opB(ins), 2), h_dyn(R, ins, im, ip, cell))
    const Word v = dyn_isinstance(R + opB(ins));
    if (raised())
        return 1;
    R[opA(ins)] = v;
    return 0;
}
Helper builtin_helper(std::string_view name, std::uint32_t n)
{
    if (n == 2 && name == "min")
        return &h_least<true>;
    if (n == 2 && name == "max")
        return &h_least<false>;
    if (n >= 1 && n <= 3 && name == "range")
        return &h_range;
    if (n == 2 && name == "isinstance")
        return &h_isinstance;
    return &h_dyn;
}
JH(h_eqt)
{
    const std::uint32_t t = ip[1] & 0x3fffffffu;
    const Word x = R[opB(ins)], y = R[opC(ins)];
    bool r;
    if (cell != nullptr && equal_fast((ip[1] >> 31) != 0 ? DOp::Ne : DOp::Eq, x, y, &R[opA(ins)], cell, ip, R))   // (of objects or None)
        return 0;
    if ((ip[1] >> 31) != 0) {
        const TypeDesc& d = im->types[t].tag == T_OPT ? im->types[im->types[t].a] : im->types[t];
        const int ne = d.tag == T_CLASS && x.p != nullptr && y.p != nullptr ? user_compare(x.p, y.p, "__ne__") : -1;
        r = ne >= 0 ? ne != 0 : !equal(x, y, im, t, true);
    } else {
        r = equal(x, y, im, t, (ip[1] >> 30 & 1) == 0);
    }
    if (raised())
        return 1;
    R[opA(ins)] = wi(r ? 1 : 0);
    return 0;
}
template <bool (*Op_)(Word*, std::uint32_t, const std::uint32_t*, const Image*)>
JH(h_whole)
{
    return Op_(R, ins, ip + 1, im) ? 0 : 1;
}
JH(h_slice)
{
    if (Word out; dyn_slice_fast(static_cast<DOp>(dyn_word(im, ip) & 0xff), R + opB(ins), &out)) {
        if (raised())
            return 1;
        R[opA(ins)] = out;
        return 0;
    }
    return h_dyn(R, ins, im, ip, cell);
}
JH(h_set_add)
{
    set_add(R[opB(ins)].p, R[opB(ins) + 1]);
    if (raised())
        return 1;
    R[opA(ins)].u = 0;
    return 0;
}
// d.get(k) and d.get(k, x) of a dict of Anys (DSETADD, with its type)
JH(h_dict_get)
{
    const Word* const x = R + opB(ins);
    const auto& table = static_cast<VDictA*>(x[0].p)->table;
    const Place p = place_of(table, x[1]);
    if (p.at == AnyTable::ask)
        return h_dyn(R, ins, im, ip, cell);
    if (p.at >= 0)
        R[opA(ins)] = table.entries[static_cast<std::size_t>(p.at)].value;
    else
        R[opA(ins)] = opC(ins) == 3 ? x[2] : wp(nullptr);
    return 0;
}
JH(h_cmpif)
{
    R[opA(ins)] = wi(compare_mixed(R[opB(ins)], R[opC(ins)], ip[1]) ? 1 : 0);
    return 0;
}
JH(h_powf)
{
    const double r = fpow(R[opB(ins)].f, R[opC(ins)].f);
    if (raised())
        return 1;
    R[opA(ins)] = wf(r);
    return 0;
}
// Whether what any_unbox gave for the object w, itself, is so by its type alone: of a class; a typed list that no other has a
// copy of and that is not lent (each use of such a one is checked); a typed dict; a function
bool by_type(Word w, const Image* im, bool cls, std::uint32_t what)
{
    if (cls)
        return true;
    switch (im->types[what].tag) {
    case T_LIST: return is_list_object(w.p) && !is_typed_ref(w.p) && !snakehead::dyn::is_lent(w.p) && !snakehead::dyn::is_copy(w.p);
    case T_DICT: return is_typed_dict(w.p, im, what);
    case T_FUNC: return true;
    default: return false;
    }
}
JH(h_unbox)
{
    const Word w = R[opB(ins)];
    const bool cls = (opC(ins) & 1) != 0;
    Word v;
    if (!any_unbox(w, im, cls, ip[1], (opC(ins) & 2) != 0, ip[2], &v, (opC(ins) & 4) != 0))
        return 1;
    if (cell != nullptr) {
        cache.asked++;
        if (v.u == w.u && anyw::is_ref(w) && by_type(w, im, cls, ip[1])) {
            noted(ip, R);
            learn(cell, reinterpret_cast<std::uint64_t>(w.p->type));
        }
    }
    R[opA(ins)] = v;
    return 0;
}
// isinstance() of an Any whose answer is by its type alone: a class, a list, a dict
JH(h_anyis)
{
    const Word w = R[opB(ins)];
    const bool is = any_isinstance(w, im, (opC(ins) & 1) != 0, ip[1]);
    if (raised())
        return 1;
    if (cell != nullptr && anyw::is_ref(w)) {
        cache.asked++;
        noted(ip, R);
        learn(cell, reinterpret_cast<std::uint64_t>(w.p->type) | static_cast<std::uint64_t>(is ? 2 : 0) << 48);
    }
    R[opA(ins)] = wi(is);
    return 0;
}
// LAPPEND's and its like, where the list grows, is of another kind than its type says, or the collector marks
JH(h_append)
{
    list_append(R[opA(ins)].p, R[opB(ins)]);
    return raised() ? 1 : 0;
}
// The place of the word with field i's bit, for the stencil's cell (is_set, stencils.cpp)
void know_set_word(Cell* cell, const Object* o, std::uint32_t i)
{
    const VClass* const c = class_of(o);
    const std::size_t at = c->set_slot < 0 ? 0 : c->field_offset / 8 + static_cast<std::size_t>(c->set_slot) + i / 60;
    if (at != 0 && at <= 0xffff)
        learn(cell, reinterpret_cast<std::uint64_t>(o->type) | static_cast<std::uint64_t>(at) << 48);
}
JH(h_getfc)
{
    cache.asked++;
    Object* const o = R[opB(ins)].p;
    Word v;
    if (!read_field(o, opC(ins), &v))
        snakehead::detail::raise_no_attribute(o, class_of(o)->fields[opC(ins)].data());
    if (raised())
        return 1;
    know_set_word(cell, o, opC(ins));
    R[opA(ins)] = v;
    return 0;
}
JH(h_setfs)
{
    cache.asked++;
    Object* const o = R[opA(ins)].p;
    shade_word(fields_of(o)[opB(ins)] = R[opC(ins)]);
    record_set(o, opB(ins));
    know_set_word(cell, o, opB(ins));
    return 0;
}
// ARITH's: what the interpreter's cases do
std::uint64_t h_arith(Word* R, Frame* fr)
{
    const std::uint32_t ins = *fr->ip;
    const Int b = iv(R[opB(ins)]), c = iv(R[opC(ins)]);
    Word v;
    if (((ins & 0xff) == FDIVI || (ins & 0xff) == MODI) && c == Int(0) && goes_unseen<ZeroDivisionError>()) [[unlikely]]
        return 1;
    switch (static_cast<Op>(ins & 0xff)) {
    case ADDI: v = wI(b + c); break;
    case SUBI: v = wI(b - c); break;
    case MULI: v = wI(b * c); break;
    case FDIVI: v = wI(floordiv(b, c)); break;
    case MODI: v = wI(b % c); break;
    case BAND: v = wI(b & c); break;
    case BOR: v = wI(b | c); break;
    case BXOR: v = wI(b ^ c); break;
    case SHL: v = wI(lshift(b, c)); break;
    case SHR: v = wI(rshift(b, c)); break;
    case EQI: v = wi(b == c); break;
    case NEI: v = wi(b != c); break;
    case LTI: v = wi(b < c); break;
    case LEI: v = wi(b <= c); break;
    case GTI: v = wi(b > c); break;
    case GEI: v = wi(b >= c); break;
    default: vm_fatal("the JIT met an operation that is not an int's");
    }
    if (raised())
        return 1;
    R[opA(ins)] = v;
    return 0;
}
// COMPARE_JUMP's: whether the comparison holds
std::uint64_t h_holds(Word* R, std::uint32_t ins)
{
    const Int a = iv(R[opA(ins)]), b = iv(R[opB(ins)]);
    switch (static_cast<Op>(ins & 0xff)) {
    case JFEQI: return a == b;
    case JFNEI: return a != b;
    case JFLTI: return a < b;
    case JFLEI: return a <= b;
    case JFGTI: return a > b;
    default: return a >= b;   // (JFGEI)
    }
}

// RESUME's (stencils.cpp): a for loop of dynamic code over a list, a range, enumerate's or zip's
// iterator; a suspended or a new generator whose function has compiled code; and one that ended, which a
// loop asks again or lets go of. All the rest (one that runs already, is closed or thrown into) is the
// interpreter's.
[[gnu::noinline]] std::uint64_t h_resume_any(Word* R, std::uint32_t ins, const std::uint32_t* ip, void* on)
{
    Object* o = R[opB(ins)].p;
    auto mode = static_cast<ResumeMode>(ip[1] & 0x7f);
    const std::uint32_t a = opA(ins);
    if (mode == M_DROP) {
        if (is_dyniter_type(o->type) && static_cast<DynIter*>(o)->kind == DI_GEN)
            o = static_cast<DynIter*>(o)->src.p;
        if (!is_dyniter_type(o->type) && static_cast<GenObj*>(o)->state != G_FINISHED)
            return 0;
        R[a].u = 0;
        return reinterpret_cast<std::uint64_t>(on);
    }
    if (mode != M_FOR && mode != M_FORANY && mode != M_NEXT && mode != M_SEND)
        return 0;
    if (is_dyniter_type(o->type)) {
        if (static_cast<DynIter*>(o)->kind != DI_GEN) {
            Word x;
            if ((ip[1] & 0x200) != 0 ? step_apart(static_cast<DynIter*>(o), &x) : dyn_step(static_cast<DynIter*>(o), &x)) {
                R[a] = x;
                R[a + 1] = wi(0);
            } else {
                if (raised())
                    return 2;
                R[a].u = 0;
                R[a + 1] = wi(1);
            }
            return reinterpret_cast<std::uint64_t>(on);
        }
        o = static_cast<DynIter*>(o)->src.p;
        mode = M_FORANY;
    }
    auto* const g = static_cast<GenObj*>(o);
    const Func* const f = g->fn;
    const Word sent = R[opC(ins)];
    if ((ip[1] & 0x100) != 0 && sent.u != 0 && converts_sent(g))
        return 0;
    if (g->state == G_FINISHED && (mode == M_FOR || mode == M_FORANY)) {
        R[a].u = 0;
        R[a + 1] = wi(1);
        return reinterpret_cast<std::uint64_t>(on);
    }
    if ((g->state != G_SUSPENDED && (g->state != G_CREATED || (mode == M_SEND && sent.u != 0))) || !counted(f))
        return 0;
    const FnCode::Entry e = f->jit->entries[g->pc];
    Frame* const fr = &frames[nframes - 1];
    Word* const base = R + fr->fn->nregs;
    if (e.at == 0 || e.t >= 0 || e.f >= 0 || too_deep(f) || base + g->nregs > regs + SNAKEHEAD_VM_REGISTERS)
        return 0;
    copy_words(base, g->regs(), g->nregs);
    if (g->state == G_SUSPENDED && g->send_reg != 0xffff)
        base[g->send_reg] = sent;
    g->resumed_none = (ip[1] & 0x80) != 0 ? fr->gen == nullptr || fr->gen->resumed_none : mode != M_SEND;
    if (base + g->nregs > regs_used)
        regs_used = base + g->nregs;
    g->state = G_RUNNING;
    gen_resumed(g);
    fr->ip = ip + 2;
    frames[nframes++] = Frame{f, f->code + g->pc, base, static_cast<std::uint16_t>(a), mode, g, on};
    return reinterpret_cast<std::uint64_t>(cache.base + e.at);
}
// ... and of these what nearly all are, a for loop of typed code over a suspended generator that handles no exception:
// a function that calls none, so that it saves no registers
std::uint64_t h_resume(Word* R, std::uint32_t ins, const std::uint32_t* ip, void* on)
{
    Object* const o = R[opB(ins)].p;
    auto* const g = static_cast<GenObj*>(o);
    if ((ip[1] & 0x1ff) != M_FOR || is_dyniter_type(o->type) || g->state != G_SUSPENDED || g->exc != nullptr) [[unlikely]]
        return h_resume_any(R, ins, ip, on);
    const Func* const f = g->fn;
    if (f->countdown != 1 || f->jit == nullptr || nframes >= frame_limit) [[unlikely]]
        return h_resume_any(R, ins, ip, on);
    const FnCode::Entry e = f->jit->entries[g->pc];
    Frame* const fr = &frames[nframes - 1];
    Word* const base = R + fr->fn->nregs;
    const std::uint32_t n = g->nregs;
    Word* const end = base + n;
    if (e.at == 0 || (e.t & e.f) >= 0 || end > regs + SNAKEHEAD_VM_REGISTERS) [[unlikely]]
        return h_resume_any(R, ins, ip, on);
    copy_words(base, g->regs(), n);
    if (g->send_reg != 0xffff)
        base[g->send_reg] = R[opC(ins)];
    g->resumed_none = true;
    if (end > regs_used)
        regs_used = end;
    g->state = G_RUNNING;
    g->caller_exc = ctx().handling;
    fr->ip = ip + 2;
    nframes++;
    fr[1] = Frame{f, f->code + g->pc, base, static_cast<std::uint16_t>(opA(ins)), M_FOR, g, on};
    return reinterpret_cast<std::uint64_t>(cache.base + e.at);
}
std::uint64_t left = 0;   // (h_suspend's)
// SUSPEND's: YIELD, GEN and a generator's end in a loop as the interpreter's, back to compiled code
[[gnu::noinline]] std::uint64_t h_suspend_any(Word* R, Frame* fr)
{
    const ResumeMode mode = fr->mode;
    if (fr->jret == nullptr || (mode != M_FOR && mode != M_FORANY && mode != M_NEXT && mode != M_SEND))
        return 0;
    const std::uint32_t ins = *fr->ip;
    const auto pc = static_cast<std::uint32_t>(fr->ip + 1 - fr->fn->code);
    if ((ins & 0xff) == GEN) {
        GenObj* const g = new_gen(fr->fn);
        copy_words(g->regs(), R, fr->fn->nregs);
        g->pc = pc;
        nframes--;
        frames[nframes - 1].base[fr->ret] = wp(g);
        return reinterpret_cast<std::uint64_t>(fr->jret);
    }
    GenObj* const g = fr->gen;
    if (g == nullptr)
        return 0;
    if ((ins & 0xff) != YIELD) {   // (every 64th return is the interpreter's: a collection's step)
        if ((mode != M_FOR && mode != M_FORANY) || ((return_count + 1) & 63) == 0)
            return 0;
        return_count++;
        const Word result = (ins & 0xff) == RET ? R[opA(ins)] : wraw(0);
        gen_left(g);
        finish_gen(g);
        nframes--;
        Word* const r = frames[nframes - 1].base + fr->ret;
        r[0] = result;
        r[1] = wi(1);
        return reinterpret_cast<std::uint64_t>(fr->jret);
    }
    Word v = R[opA(ins)];
    copy_words(g->regs(), R, g->nregs);
    g->pc = pc;
    g->state = G_SUSPENDED;
    g->send_reg = opC(ins) != 0 ? static_cast<std::uint16_t>(opB(ins)) : 0xffff;
    gen_left(g);
    nframes--;
    Frame& to = frames[nframes - 1];
    if (mode == M_FORANY && g->fn->ytype != 0) {
        v = box_dynamic(v, g->fn->image, g->fn->ytype - 1);
        if (raised()) [[unlikely]] {
            to.ip -= 2;   // the RESUME
            left = raised_bit | static_cast<std::uint64_t>(to.ip - to.fn->code);
            return 1;
        }
    }
    Word* const r = to.base + fr->ret;
    r[0] = v;
    if (mode == M_FOR || mode == M_FORANY)
        r[1] = wi(0);
    return reinterpret_cast<std::uint64_t>(fr->jret);
}
// ... a YIELD in such a loop, as above
std::uint64_t h_suspend(Word* R, Frame* fr)
{
    const std::uint32_t ins = *fr->ip;
    GenObj* const g = fr->gen;
    if ((ins & 0xff) != YIELD || fr->mode != M_FOR || fr->jret == nullptr || g == nullptr) [[unlikely]]
        return h_suspend_any(R, fr);
    const Word v = R[opA(ins)];
    copy_words(g->regs(), R, g->nregs);
    g->pc = static_cast<std::uint32_t>(fr->ip + 1 - fr->fn->code);
    g->state = G_SUSPENDED;
    g->send_reg = opC(ins) != 0 ? static_cast<std::uint16_t>(opB(ins)) : 0xffff;
    if (g->caller_exc != ctx().handling || g->caller_exc != vm_handling) [[unlikely]]
        set_handling(g->caller_exc);
    g->caller_exc = nullptr;
    nframes--;
    Word* const r = fr[-1].base + fr->ret;
    r[0] = v;
    r[1] = wi(0);
    return reinterpret_cast<std::uint64_t>(fr->jret);
}
std::uint64_t h_new(VClass* c) { return wp(new_object(c)).u; }

#if defined(SNAKEHEAD_GC_MINI)
#define SNAKEHEAD_VM_STORES(piece, how) static_cast<void>(piece)
#else
#define SNAKEHEAD_VM_STORES(piece, how) (piece).slow = how
static_assert(gc_page_header == snakehead::gc::detail::page_header && gc_page_alloc == offsetof(snakehead::gc::detail::PageHeader, alloc)
              && snakehead::gc::page_size == 0x10000);
static_assert(offsetof(snakehead::gc::detail::State, sweeping) == offsetof(snakehead::gc::detail::State, marking) + 1);
static_assert(offsetof(snakehead::gc::detail::SizeClass, limit) == 8 && offsetof(snakehead::gc::detail::SizeClass, free) == 16);
static_assert(sizeof(VObj) == 16 && offsetof(VObj, nfields) == 8 && sizeof(VTuple) == 16 && offsetof(VTuple, tref) == 12);
// The stores while the collector marks (the stencils' BARRIER): the VM's own, which tell it. 1: the interpreter does
// the instruction (an index out of range, a list with no room)
template <class T>
std::uint64_t store_at(Word* R, std::uint32_t ins)
{
    const Int at = iv(R[opB(ins)]);
    auto l = list_at<T>(R[opA(ins)].p);
    if (!at.is_small() || at.value() >= l.size().value() || at.value() < -l.size().value())
        return 1;
    l.set(at, from_w<T>(R[opC(ins)]));
    return 0;
}
template <class T>
std::uint64_t store_append(Word* R, std::uint32_t ins)
{
    list_at<T>(R[opA(ins)].p).append(from_w<T>(R[opB(ins)]));
    return 0;
}
std::uint64_t h_store(Word* R, std::uint32_t ins)
{
    switch (static_cast<Op>(ins & 0xff)) {
    case SETF: shade_word(fields_of(R[opA(ins)].p)[opB(ins)] = R[opC(ins)]); return 0;
    case LSETI: return store_at<Int>(R, ins);
    case LSETR: return store_at<Object*>(R, ins);
    case LSET: return store_at<Word>(R, ins);   // (one of Words: the stencil looked)
    case LAPPENDI: return store_append<Int>(R, ins);
    case LAPPENDR: return store_append<Object*>(R, ins);
    case LAPPEND: return store_append<Word>(R, ins);
    default: return 1;
    }
}
#if defined(SNAKEHEAD_GC_STRESS)
std::int64_t always_due = 0;   // (each back edge is the interpreter's, with its safe point)
#endif
#endif

// -- one function's compile ---------------------------------------------------------------------------

const void* optimise(Word* R, Frame* fr, MirLoop* loop);   // (mir.inc)
std::uint32_t mir_after = 0;
bool mir_notes_wanted = false;
extern std::uint64_t mir_epoch;
#if defined(SNAKEHEAD_GC_MINI)
std::int64_t never_due = -1;
#endif
// Whether the stencils take the cells of small objects themselves
#if !defined(SNAKEHEAD_GC_MINI) && !defined(SNAKEHEAD_GC_STRESS) && !defined(SNAKEHEAD_GC_DEBUG)
#define SNAKEHEAD_VM_JIT_CELLS 1
#else
#define SNAKEHEAD_VM_JIT_CELLS 0
#endif
// The type of a list of fixed-width items, by the kind that its instruction names; null: a kind that is none of these
const GcType* narrow_type([[maybe_unused]] std::uint32_t kind)
{
#if SNAKEHEAD_VM_NARROW_LISTS
    switch (kind) {
    case K_I8: return &ListObject<std::int8_t>::gc_type;
    case K_U8: return &ListObject<std::uint8_t>::gc_type;
    case K_I16: return &ListObject<std::int16_t>::gc_type;
    case K_U16: return &ListObject<std::uint16_t>::gc_type;
    case K_I32: return &ListObject<std::int32_t>::gc_type;
    case K_U32: return &ListObject<std::uint32_t>::gc_type;
    case K_F32: return &ListObject<float>::gc_type;
    default: break;
    }
#endif
    return nullptr;
}

// A stencil to copy, with what fills its holes
struct Piece {
    StencilId id;
    std::uint32_t pc;
    std::uint64_t v[hole_syms] = {};
    std::uint32_t target = 0;                // a jump's, as a pc
    StencilId slow = stencil_count;          // a second stencil, in the cold code (J_SLOW)
    StencilId more = stencil_count;          // ... and one before it: the classes of the cell but for the first
    bool boxed = false;                      // ... and a third, BOXED (J_BOXED)
    std::uint32_t at = 0, cold = 0, more_at = 0, slow_at = 0, boxed_at = 0;
};

static_assert(sizeof(StrObject) == 24);   // (stencils.cpp's S: its type, its size and its hash, then the text)

// What fixed.op is asked for (vmgen's fixed_call: the operation * 16 + the width), where the stencils do it: + - * & | ^ and a value cut, of 8, 16 or 32 bits
inline bool fixed_known(std::uint32_t what)
{
    const std::uint32_t op = what >> 4, width = what & 15;
    return width < 7 && width != 3 && (op <= 2 || (op >= 5 && op <= 7) || op == 11);
}
// (an experiment of the compiler's, off by default: docs/design/typed-ops.md)
JH(h_fix)
{
    R[opA(ins)] = wi(fixed_op(static_cast<std::int64_t>(iv(R[opB(ins)]).low_bits()), static_cast<std::int64_t>(iv(R[opC(ins)]).low_bits()), ip[1]));
    return 0;
}

struct Compiler {
    const Func* fn;
    const Image* im;
    std::vector<Piece> pieces;
    std::vector<std::uint8_t> leader;      // by pc: control comes there from elsewhere
    std::vector<int> first;                // by pc: its first piece
    std::vector<FnCode::Entry> entries;
    Cached now;
    bool generator = false;                // it has a GEN
    std::array<bool, 256> known{};         // the registers that hold a constant in this block,
    std::array<std::uint64_t, 256> value{};   // and its word

    explicit Compiler(const Func* f) : fn(f), im(f->image) {}

    static std::uint64_t reg(std::uint32_t r) { return r * sizeof(Word); }
    static bool imm32(std::uint64_t w) { const auto i = static_cast<std::int64_t>(w); return i >= INT32_MIN && i <= INT32_MAX; }
    // an int operand's constant word a stencil takes as an immediate (each use sign-extends it or
    // loads it zero-extended: not negative)
    bool const_int(std::uint32_t r) const { return known[r] && (value[r] & 1) == 0 && value[r] <= INT32_MAX; }

    Piece& emit(StencilId id, std::uint32_t pc)
    {
        const std::uint32_t ins = fn->code[pc];
        Piece p;
        p.id = id;
        p.pc = pc;
        p.v[H_PC] = pc;
        p.v[H_A] = reg(opA(ins));
        p.v[H_B] = reg(opB(ins));
        p.v[H_C] = reg(opC(ins));
        p.v[H_FIELD_OFFSET] = offsetof(VClass, field_offset);
        p.v[H_SET_SLOT] = offsetof(VClass, set_slot);
        p.v[H_VTABLE] = offsetof(VClass, vtable);
        p.v[H_FN_NREGS] = offsetof(Func, nregs);
        p.v[H_FN_NPARAMS] = offsetof(Func, nparams);
        p.v[H_FN_JIT] = offsetof(Func, jit_code);
        p.v[H_FN_BOXES] = offsetof(Func, boxes);
        p.v[H_INS] = ins;
        p.v[H_IM] = reinterpret_cast<std::uint64_t>(im);
        p.v[H_IP] = reinterpret_cast<std::uint64_t>(fn->code + pc);
        p.v[H_RAISED] = raised_bit | pc;
        pieces.push_back(p);
        return pieces.back();
    }
    // a stencil that takes a cell of `bytes` itself (TAKE_CELL), for an object of the class c
    Piece& in_cell(StencilId id, std::uint32_t pc, [[maybe_unused]] std::size_t bytes, const VClass* c)
    {
        Piece& p = emit(id, pc);
#if !defined(SNAKEHEAD_GC_MINI)
        // (the stencils clear it two words at a time: a cell of whole pairs, though there are smaller ones, in steps of cell_step)
        const std::size_t cell = (bytes + snakehead::gc::alignment - 1) / snakehead::gc::alignment * snakehead::gc::alignment;
        p.v[H_P] = reinterpret_cast<std::uint64_t>(&snakehead::gc::current_heap().state.classes[snakehead::gc::small_class(cell)]);
        p.v[H_CLS] = reinterpret_cast<std::uint64_t>(c);
        p.v[H_N] = cell;
        p.v[H_M] = bytes;
        p.v[H_SH] = ((std::uint64_t{1} << 32) + cell - 1) / cell;   // (init_page's)
#endif
        return p;
    }
    void make_object(VClass* c, std::uint32_t pc)
    {
#if SNAKEHEAD_VM_JIT_CELLS
        static constexpr StencilId sizes[] = {ST_NEW_0, ST_NEW_1, ST_NEW_2, ST_NEW_3, ST_NEW_4};
        const std::size_t bytes = c->field_offset + c->fields.size() * sizeof(Word), pairs = (bytes - 1) / snakehead::gc::alignment;
        if (!c->exception && !c->gctype.rescan && c->gctype.finalize == nullptr && pairs < std::size(sizes)) {
            Piece& p = in_cell(sizes[pairs], pc, bytes, c);
            p.slow = ST_NEW;
            p.v[H_OFS] = c->fields.size();
            return;
        }
#endif
        emit(ST_NEW, pc).v[H_CLS] = reinterpret_cast<std::uint64_t>(c);
    }
    void make_tuple(std::uint32_t pc, std::uint32_t tref)
    {
        const std::uint32_t ins = fn->code[pc], a = opA(ins);
#if SNAKEHEAD_VM_JIT_CELLS
        static constexpr StencilId sizes[] = {ST_TUPLE_1, ST_TUPLE_2, ST_TUPLE_3, ST_TUPLE_4};
        if (const std::uint32_t n = opC(ins); n >= 1 && n <= std::size(sizes)) {
            init_tuple_class();
            Piece& p = in_cell(sizes[n - 1], pc, sizeof(VTuple) + n * sizeof(Word), &tuple_class);
            kept(p, &h_newtup);
            p.v[H_IM2] = n | std::uint64_t{tref} << 32;
            now = Cached{};
            forget_from(a);
            now.set_t(a);
            return;
        }
#endif
        helper(pc, &h_newtup, a);
    }
    // an Any that the instruction gave is kept for MIR's JIT, and where an UNBOX keeps what it met
    void note(std::uint32_t pc)
    {
        const std::uint32_t ins = fn->code[pc];
        switch (static_cast<Op>(ins & 0xff)) {
        case GETF: case GETFC: case GETG: case LGET: case TGET: case CALL: case CALLV: case CALLN: break;
        case DYN: case QDYN: case DYN2: {
            const auto what = static_cast<DOp>(dyn_word(im, fn->code + pc) & 0xff);
            if (what != DOp::GetAttr && what != DOp::GetItem && what != DOp::CallMethod && what != DOp::Call)
                return;
            break;
        }
        case UNBOX:
            if (pieces.back().pc == pc) {
                const bool cls = (opC(ins) & 1) != 0;
                const auto* const cell = reinterpret_cast<const Cell*>(pieces.back().v[H_CELL]);
                const auto sure = reinterpret_cast<std::uint64_t>(sure_type(cls, fn->code[pc + 1]));
                if (cell != nullptr || sure != 0)
                    notes.push_back({pc, cell, sure, false, false});
            }
            return;
        default: return;
        }
        // (a register whose type is told and is no Any: of the others some are none all the same, which the compiler knows)
        for (const Func::RegType& rt : fn->rtypes)
            if (rt.reg == opA(ins) && im->types[rt.type()].tag != T_ANY)
                return;
        const std::uint64_t at = new_cell();
        const_cast<Cell*>(reinterpret_cast<const Cell*>(at))->place[0] = 0;   // (None: nothing was met)
        emit(ST_NOTE, pc).v[H_CELL] = at;
        notes.push_back({pc, reinterpret_cast<const Cell*>(at), 0, true, false});
    }
    // while the VM records: the count of the function's entry, or of the loop whose end is at pc
    void count([[maybe_unused]] std::uint32_t pc, [[maybe_unused]] bool entry)
    {
#if SNAKEHEAD_VM_RECORD
        if (!recording())
            return;
        const std::int32_t* const left = record::count_at(fn, pc, entry);
        if (left == nullptr)
            return;
        Piece& p = emit(ST_COUNT, pc);
        p.v[H_COUNT] = reinterpret_cast<std::uint64_t>(left);
        p.slow = ST_COUNTED;
#endif
    }
    // the interpreter's: whatever it writes, nothing is known after it
    void leave(std::uint32_t pc)
    {
        emit(ST_EXIT_HERE, pc);
        now = Cached{};
        known.fill(false);
        cache.exits_static++;
    }
    void helper(std::uint32_t pc, Helper h, std::uint32_t from)   // (it may write registers from `from` on)
    {
        emit(ST_HELPER, pc).v[H_helper] = reinterpret_cast<std::uint64_t>(h);
        now = Cached{};
        now.set_t(opA(fn->code[pc]));   // (the stencil reads R[A] again)
        forget_from(from);
        cache.helpers++;
    }
    void pushes(std::uint32_t pc, Helper h, std::uint32_t from)
    {
        emit(ST_PUSHED, pc).v[H_helper] = reinterpret_cast<std::uint64_t>(h);
        now = Cached{};
        forget_from(from);
        now.set_t(opA(fn->code[pc]));   // (RET's value)
        cache.helpers++;
    }
    void forget_from(std::uint32_t r)
    {
        for (; r < known.size(); r++)
            known[r] = false;
    }
    void wrote_t(std::uint32_t a) { now.set_t(a); known[a] = false; }
    void wrote_f(std::uint32_t a) { now.set_f(a); known[a] = false; }
    std::vector<std::unique_ptr<Cell>> cells;
    std::vector<MirNote> notes;
    std::vector<std::unique_ptr<CallCell>> call_cells;
    std::vector<std::unique_ptr<MirLoop>> loops;
    std::vector<std::uint8_t> head;        // by pc: a loop's (where mir.inc is on)
    std::uint64_t new_cell()
    {
        cells.push_back(std::make_unique<Cell>());
        return reinterpret_cast<std::uint64_t>(cells.back().get());
    }
    std::uint64_t new_call_cell()
    {
        call_cells.push_back(std::make_unique<CallCell>());
        for (const Target*& to : call_cells.back()->target)
            to = &no_target;
        return reinterpret_cast<std::uint64_t>(call_cells.back().get());
    }

    // whether the next use of register r in this block is as a float
    bool float_next(std::uint32_t pc, std::uint32_t r) const
    {
        for (int n = 0; n < 8 && pc < fn->ncode && leader[pc] == 0; n++) {
            const std::uint32_t ins = fn->code[pc];
            const auto op = static_cast<Op>(ins & 0xff);
            const std::uint32_t a = opA(ins), b = opB(ins), c = opC(ins);
            switch (op) {
            case ADDF: case SUBF: case MULF: case DIVF: case EQF: case NEF: case LTF: case LEF: case GTF: case GEF:
                if (b == r || c == r) return true;
                break;
            case NEGF: case ABSF: case F2I:
                if (b == r) return true;
                break;
            case CMPIF:
                if (((fn->code[pc + 1] & 8) != 0 ? b : c) == r) return true;
                break;
            case JFEQF: case JFNEF: case JFLTF: case JFLEF: case JFGTF: case JFGEF:
                return a == r || b == r;
            case LOADK: case GETF: case GETG: case LGETF: case LGET: case LGETI: case LGETR: case MOV:
                break;
            default: return false;
            }
            if (a == r)
                return false;
            pc += 1 + words_after(op);
        }
        return false;
    }
    bool is_float_reg(std::uint32_t r) const
    {
        for (const Func::RegType& rt : fn->rtypes)
            if (rt.reg == r)
                return im->types[rt.type()].tag == T_FLOAT;
        return false;
    }

    // -- an operation of two registers b and c by where they are --
    // table: MM MT MK TM TT TK
    Piece& binary(std::uint32_t pc, const StencilId (&table)[6], std::uint32_t b, std::uint32_t c)
    {
        const int row = now.in_t(b) ? 3 : 0;
        const int col = const_int(c) ? 2 : now.in_t(c) ? 1 : 0;
        Piece& p = emit(table[row + col], pc);
        p.v[H_B] = reg(b);
        p.v[H_C] = reg(c);
        p.v[H_KI] = value[c];
        return p;
    }
    // R[A] = R[B] op R[C] cut to a width, the operation and the width known (fixed_known); the instruction is `h`'s where one is a big int
    void fixed(std::uint32_t pc, std::uint32_t a, std::uint32_t b, std::uint32_t c, std::uint32_t what, Helper h)
    {
        static constexpr StencilId ops[][2] = {{ST_FIX_ADD_M, ST_FIX_ADD_T}, {ST_FIX_SUB_M, ST_FIX_SUB_T}, {ST_FIX_MUL_M, ST_FIX_MUL_T}, {}, {}, {ST_FIX_AND_M, ST_FIX_AND_T},
                                               {ST_FIX_OR_M, ST_FIX_OR_T}, {ST_FIX_XOR_M, ST_FIX_XOR_T}, {}, {}, {}, {ST_FIX_IS_M, ST_FIX_IS_T}};
        static constexpr StencilId cuts[] = {ST_CUT_I8, ST_CUT_I16, ST_CUT_I32, ST_CUT_I32, ST_CUT_U8, ST_CUT_U16, ST_CUT_U32};   // (by the width; 3, 64 bits, is not asked)
        const std::uint32_t op = what >> 4;
        if (op != 1 && op != 11 && now.in_t(c) && !now.in_t(b))
            std::swap(b, c);
        Piece& p = kept(emit(ops[op][now.in_t(b) ? 1 : 0], pc), h);
        p.v[H_B] = reg(b);
        p.v[H_C] = reg(c);
        emit(cuts[what & 15], pc);
        wrote_t(a);
    }
    // R[B] by the constant k, 2 to 2**31 - 1 (over_const, stencils.cpp)
    Piece& by_const(StencilId id, std::uint32_t pc, std::uint64_t k)
    {
        Piece& p = emit(id, pc);
        p.v[H_KI] = k;
        p.v[H_P] = UINT64_MAX / k + 1;   // (2**64 / k rounded up: exact for a power of two, else one more than what is cut off)
        return p;
    }
    // table: MM MF FM FF
    Piece& fbinary(std::uint32_t pc, const StencilId (&table)[4], std::uint32_t b, std::uint32_t c)
    {
        Piece& p = emit(table[(now.in_f(b) ? 2 : 0) + (now.in_f(c) ? 1 : 0)], pc);
        p.v[H_B] = reg(b);
        p.v[H_C] = reg(c);
        return p;
    }
    // table: MM MT TM TT MK TK MF TF (an Any's constant: an int of 48 bits, or a float)
    Piece& dbinary(std::uint32_t pc, const StencilId (&table)[8], std::uint32_t b, std::uint32_t c)
    {
        const bool tb = now.in_t(b);
        Word k;
        k.u = known[c] ? value[c] : 0;
        const bool ki = known[c] && anyw::is_int48(k), kf = known[c] && anyw::is_float(k);
        Piece& p = emit(table[ki ? (tb ? 5 : 4) : kf ? (tb ? 7 : 6) : (tb ? 2 : 0) + (now.in_t(c) ? 1 : 0)], pc);
        p.v[H_B] = reg(b);
        p.v[H_C] = reg(c);
        p.v[H_P] = ki ? k.u << 16 : kf ? std::bit_cast<std::uint64_t>(any_float(k)) : 0;
        by_dyn(p);
        return p;
    }
    // an operation that an object's class may have a method for: what its stencil does not take is OPER's (h_oper), which may run other code
    void by_oper(Piece& p)
    {
        if (p.id != ST_OPER)
            p.slow = ST_OPER;
        now = Cached{};
    }
    // (what the stencil does not take, by h_dyn)
    static void by_dyn(Piece& p)
    {
        p.slow = ST_KEEP;
        p.v[H_helper] = reinterpret_cast<std::uint64_t>(&h_dyn);
    }
    // (the same by another helper)
    static Piece& kept(Piece& p, Helper h, StencilId how = ST_KEEP)
    {
        p.slow = how;
        p.v[H_helper] = reinterpret_cast<std::uint64_t>(h);
        return p;
    }
    // the type an object has where it is an `UNBOX`'s or `ANYIS`'s what for certain; null: the VM's function asks
    const void* sure_type(bool cls, std::uint32_t what) const
    {
        if (cls)
            return im->classrefs[what].vc != nullptr ? &im->classrefs[what].vc->gctype : nullptr;
        const TypeDesc& d = im->types[what];
        if (d.tag == T_ANY && d.a != 0)   // (fits_any)
            return d.a == 1 ? static_cast<const void*>(&BytesObject::gc_type) : &ByteArrayObject::gc_type;
        if (d.tag == T_STR)
            return &StrObject::gc_type;
        return d.tag == T_LIST && im->types[d.a].any_value() ? &ListObject<Word>::gc_type : nullptr;
    }
    // a call of dynamic code: DCALL, DCALLF, DAPPEND or DSETADD with FILL behind it, or FILL alone
    void dyn_call(std::uint32_t pc, StencilId id)
    {
        const std::uint32_t a = opA(fn->code[pc]), b = opB(fn->code[pc]);
        Piece& p = emit(id, pc);
        p.v[H_CELL] = id != ST_FILL ? new_call_cell() : 0;
        p.more = id == ST_DCALLF ? ST_DCALLF_MORE : id != ST_FILL ? ST_DCALL_MORE : stencil_count;
        p.v[H_N] = a;
        p.v[H_IPN] = reinterpret_cast<std::uint64_t>(fn->code + pc + 2);
        if (id != ST_FILL)
            p.slow = ST_FILL;
        p.boxed = true;
        now = Cached{};
        forget_from(std::min(a, b));
        now.set_t(a);
        cache.helpers += id == ST_FILL ? 1 : 0;
    }
    void known_value(std::uint32_t a, std::uint64_t w) { known[a] = true; value[a] = w; }

    void instruction(std::uint32_t pc);
    bool dynamic(std::uint32_t pc, std::uint32_t w);
    void call(std::uint32_t pc, std::uint32_t next);
    bool run(FnCode* out);
};

#define T6(N) {ST_##N##_MM, ST_##N##_MT, ST_##N##_MK, ST_##N##_TM, ST_##N##_TT, ST_##N##_TK}
#define T4I(N) {ST_##N##_MM, ST_##N##_MF, ST_##N##_TM, ST_##N##_TF}
#define T4(N) {ST_##N##_MM, ST_##N##_MF, ST_##N##_FM, ST_##N##_FF}
#define T8(N) {ST_##N##_MM, ST_##N##_MT, ST_##N##_TM, ST_##N##_TT, ST_##N##_MK, ST_##N##_TK, ST_##N##_MF, ST_##N##_TF}

void Compiler::call(std::uint32_t pc, std::uint32_t next)
{
    const std::uint32_t ins = fn->code[pc], a = opA(ins);
    const Func* f = im->funcrefs[fn->code[pc + 1]];
    const std::uint32_t clears = f->nregs > f->nparams ? f->nregs - f->nparams : 0;
    static constexpr StencilId by_count[] = {ST_CALL_0, ST_CALL_1, ST_CALL_2, ST_CALL_3, ST_CALL_4,
                                             ST_CALL_5, ST_CALL_6, ST_CALL_7, ST_CALL_8};
    Piece& p = emit(clears < std::size(by_count) ? by_count[clears] : ST_CALL_N, pc);
    p.v[H_B] = reg(a);
    p.v[H_P] = reinterpret_cast<std::uint64_t>(f);
    p.v[H_N] = reg(f->nregs);
    p.v[H_N2] = reg(f->nparams);
    p.v[H_SLOT] = a;
    p.v[H_IPN] = reinterpret_cast<std::uint64_t>(fn->code + next);
}

// a dynamic operation (DYN, QDYN, DYN2) of the word w; false: no stencil
bool Compiler::dynamic(std::uint32_t pc, std::uint32_t w)
{
    const std::uint32_t ins = fn->code[pc], a = opA(ins), b = opB(ins);
    const bool two = (ins & 0xff) == DYN2;
    const std::uint32_t c = two ? opC(ins) : b + 1;
    if (c > 255)
        return false;
#define DO(OPS, N) OPS { static constexpr StencilId t[] = T8(N); by_oper(dbinary(pc, t, b, c)); wrote_t(a); return true; }
#define DB(OPS, N) OPS { static constexpr StencilId t[] = T8(N); dbinary(pc, t, b, c); wrote_t(a); return true; }
    switch (static_cast<DOp>(w & 0xff)) {
    DO(case DOp::Add: case DOp::IAdd:, DADD)
    DO(case DOp::Sub: case DOp::ISub:, DSUB)
    DO(case DOp::Mul: case DOp::IMul:, DMUL)
    DO(case DOp::TrueDiv: case DOp::ITrueDiv:, DTRUEDIV)
    case DOp::Mod: case DOp::IMod: case DOp::FloorDiv: case DOp::IFloorDiv: {
        const auto o = static_cast<DOp>(w & 0xff);
        const bool mod = o == DOp::Mod || o == DOp::IMod;
        Word k;
        k.u = known[c] ? value[c] : 0;
        const std::uint64_t by = known[c] && anyw::is_int48(k) ? k.u & 0xffffffffffff : 0;
        if (by >= 2 && by <= INT32_MAX) {
            const bool tb = now.in_t(b);
            by_oper(by_const(mod ? tb ? ST_DMOD_C_T : ST_DMOD_C_M : tb ? ST_DFLOORDIV_C_T : ST_DFLOORDIV_C_M, pc, by));
        } else {
            static constexpr StencilId m[] = T8(DMOD), d[] = T8(DFLOORDIV);
            by_oper(dbinary(pc, mod ? m : d, b, c));
        }
        wrote_t(a);
        return true;
    }
    DO(case DOp::And: case DOp::IAnd:, DAND)
    DO(case DOp::Or: case DOp::IOr:, DOR)
    DO(case DOp::Xor: case DOp::IXor:, DXOR)
    DO(case DOp::LShift: case DOp::ILShift:, DSHL)
    DO(case DOp::RShift: case DOp::IRShift:, DSHR)
    case DOp::Eq:
    case DOp::Ne: {
        static constexpr StencilId eq[] = T8(DEQ), ne[] = T8(DNE);
        const bool is = static_cast<DOp>(w & 0xff) == DOp::Eq;
        Piece& p = dbinary(pc, is ? eq : ne, b, c);
        p.v[H_CELL] = new_cell();
        p.more = is ? ST_EQ_MORE : ST_NE_MORE;
        wrote_t(a);
        return true;
    }
    case DOp::Pow:
        if (two)
            helper(pc, &h_dpow, a);
        else {
            by_oper(emit(ST_OPER, pc));
            wrote_t(a);
        }
        return true;
    DB(case DOp::Lt:, DLT)
    DB(case DOp::Le:, DLE)
    DB(case DOp::Gt:, DGT)
    DB(case DOp::Ge:, DGE)
    case DOp::Neg: by_dyn(emit(ST_DNEG, pc)); wrote_t(a); return true;
    case DOp::Int: by_dyn(emit(ST_DINT, pc)); wrote_t(a); return true;
    case DOp::Len:
        by_dyn(emit(now.in_t(b) ? ST_DLEN_T : ST_DLEN_M, pc));
        wrote_t(a);
        return true;
    case DOp::Truth:
        by_dyn(emit(ST_DTRUTH, pc));
        wrote_t(a);
        return true;
    case DOp::Is: case DOp::IsNot: {
        Piece& p = emit(static_cast<DOp>(w & 0xff) == DOp::Is ? ST_DIS : ST_DISNOT, pc);
        p.v[H_C] = reg(c);
        kept(p, &h_is_any);
        p.v[H_CELL] = new_cell();
        p.more = static_cast<DOp>(w & 0xff) == DOp::Is ? ST_EQ_MORE : ST_NE_MORE;
        wrote_t(a);
        return true;
    }
    case DOp::GetItem:
        emit(now.in_t(b) ? ST_DGETITEM_TM : now.in_t(c) ? ST_DGETITEM_MT : ST_DGETITEM_MM, pc).v[H_C] = reg(c);
        pieces.back().v[H_OFS] = align8(sizeof(VTuple));   // (tuple_class's field_offset, which the first tuple sets)
        by_dyn(pieces.back());
        pieces.back().more = ST_LOOSE_GET;
        wrote_t(a);
        return true;
    case DOp::SetItem:
        if (two) {
            helper(pc, &h_dyn, a);
            return true;
        }
        by_dyn(emit(ST_DSETITEM, pc));   // (a store while the collector marks too)
        pieces.back().more = ST_LOOSE_SET;
        wrote_t(a);
        return true;
    case DOp::GetAttr:
    case DOp::SetAttr: {
        const bool get = static_cast<DOp>(w & 0xff) == DOp::GetAttr;
        Piece& p = emit(!get ? ST_DSETATTR : now.in_t(b) ? ST_DGETATTR_T : ST_DGETATTR_M, pc);
        p.v[H_C] = reg(c);
        p.v[H_CELL] = new_cell();
        p.v[H_helper] = reinterpret_cast<std::uint64_t>(&h_attr);
        p.more = get ? ST_ATTR_MORE : ST_SETATTR_MORE;
        p.slow = ST_HELPER;
        now = Cached{};
        wrote_t(a);
        return true;
    }
    case DOp::GetSlice:
    case DOp::SetSlice:
        helper(pc, two ? &h_dyn : &h_slice, a);
        return true;
    case DOp::CallMethod: {
        const std::string_view name = const_name(im, w >> 8);
        // (append: of a list of Anys with room; the rest is FILL's, a class's own append too)
        const bool add = name == "add" && opC(ins) == 2, got = name == "get" && (opC(ins) == 2 || opC(ins) == 3);
        dyn_call(pc, name == "append" && opC(ins) == 2 ? ST_DAPPEND : name == "pop" && opC(ins) == 1 ? ST_DPOP : add || got ? ST_DSETADD : name.find('/') == std::string_view::npos ? ST_DCALL : ST_FILL);
        if (add) {
            pieces.back().v[H_P] = reinterpret_cast<std::uint64_t>(&set_class.gctype);
            pieces.back().v[H_helper] = reinterpret_cast<std::uint64_t>(&h_set_add);
        } else if (got) {
            pieces.back().v[H_P] = reinterpret_cast<std::uint64_t>(&VDictA::gc_type);
            pieces.back().v[H_helper] = reinterpret_cast<std::uint64_t>(&h_dict_get);
        }
        return true;
    }
    case DOp::Call:
        dyn_call(pc, (w >> 8) == 0 ? ST_DCALLF : ST_FILL);   // (keywords: bound by name)
        return true;
    case DOp::Builtin: {
        const std::string_view name = const_name(im, w >> 8);
        if (name == "unbound") {   // (what each local of dynamic code starts with)
            emit(ST_LOADI, pc).v[H_KI] = UNBOUND;
            now.drop(a);
            known[a] = false;
            return true;
        }
        if (name == "omitted" && omitted_box.p != nullptr) {
            emit(ST_LOADK, pc).v[H_P] = reinterpret_cast<std::uint64_t>(&omitted_box);
            wrote_t(a);
            return true;
        }
        // (the name is the constant loaded right before)
        if (name == "method_there" && !two && pc > 0 && leader[pc] == 0 && (fn->code[pc - 1] & 0xff) == LOADK && opA(fn->code[pc - 1]) == b + 1 && first[pc - 1] >= 0) {
            Piece& p = kept(emit(ST_UNBOX_CELL_M, pc), &h_method_there);
            p.v[H_CELL] = new_cell();
            p.more = ST_UNBOX_MORE;
            wrote_t(a);
            return true;
        }
        if (name == "bound") {
            by_dyn(emit(ST_BOUND, pc));
            wrote_t(a);
            return true;
        }
        if (name == "index_of" && !two && opC(ins) == 1) {
            by_dyn(emit(ST_DINDEX, pc));
            wrote_t(a);
            return true;
        }
        helper(pc, two ? &h_dyn : builtin_helper(name, opC(ins)), a);
        return true;
    }
    case DOp::Iter:
        helper(pc, two ? &h_dyn : &h_iter, a);
        return true;
    case DOp::IPow: case DOp::MatMul: case DOp::IMatMul:
        by_oper(emit(ST_OPER, pc));
        wrote_t(a);
        return true;
    default:
        helper(pc, &h_dyn, a);
        return true;
    }
#undef DB
#undef DO
}

void Compiler::instruction(std::uint32_t pc)
{
    const std::uint32_t ins = fn->code[pc];
    const auto op = static_cast<Op>(ins & 0xff);
    const std::uint32_t a = opA(ins), b = opB(ins), c = opC(ins);
    const std::uint32_t next = pc + 1 + words_after(op);
    const std::uint32_t w = next > pc + 1 ? fn->code[pc + 1] : 0;
    const auto off = static_cast<std::uint32_t>(static_cast<std::int32_t>(pc + 1) + opsBx(ins));
    const auto word_off = static_cast<std::uint32_t>(static_cast<std::int32_t>(next) + static_cast<std::int32_t>(w));
#define IB(OP_, B, C) case OP_: { static constexpr StencilId t[] = T6(OP_); binary(pc, t, B, C).slow = ST_ARITH; wrote_t(a); break; }
// (a constant first: the operands of a commutative operation swapped)
#define IC(OP_) case OP_: { static constexpr StencilId t[] = T6(OP_); const bool s = const_int(b) && !const_int(c); \
                            binary(pc, t, s ? c : b, s ? b : c).slow = ST_ARITH; wrote_t(a); break; }
#define FB(OP_) case OP_: { static constexpr StencilId t[] = T4(OP_); fbinary(pc, t, b, c); wrote_f(a); break; }
#define FC(OP_) case OP_: { static constexpr StencilId t[] = T4(OP_); fbinary(pc, t, b, c); wrote_t(a); break; }
#define IJ(OP_) case OP_: { static constexpr StencilId t[] = T6(OP_); Piece& p = binary(pc, t, a, b); p.target = word_off; p.slow = ST_COMPARE_JUMP; break; }
#define FJ(OP_) case OP_: { static constexpr StencilId t[] = T4(OP_); fbinary(pc, t, a, b).target = word_off; break; }
#define UI(OP_) case OP_: emit(now.in_t(b) ? ST_##OP_##_T : ST_##OP_##_M, pc); wrote_t(a); break;
#define UF(OP_) case OP_: emit(now.in_f(b) ? ST_##OP_##_F : ST_##OP_##_M, pc);
    switch (op) {
    case NOP: emit(ST_NOP, pc); break;
    case MOV: {
        const bool k = known[b];
        const std::uint64_t kw = value[b];
        if (a == b) {
            emit(ST_NOP, pc);
        } else if (now.in_f(b)) {
            emit(ST_MOV_F, pc);
            now.add_f(a);
        } else if (now.in_t(b)) {
            emit(ST_MOV_T, pc);
            now.add_t(a);
        } else if (float_next(next, a) || is_float_reg(a)) {
            emit(ST_MOV_MF, pc);
            now.set_f(a);
            now.add_f(b);
        } else {
            emit(ST_MOV_M, pc);
            now.set_t(a);
            now.add_t(b);
        }
        known[a] = k;
        value[a] = kw;
        break;
    }
    case LOADK: {
        const bool fl = float_next(next, a) || is_float_reg(a);
        const Word* const slot = &im->consts[opBx(ins)];
        emit(fl ? ST_LOADKF : ST_LOADK, pc).v[H_P] = reinterpret_cast<std::uint64_t>(slot);
        if (fl)
            now.set_f(a);
        else
            now.set_t(a);
        // (its word, for a use that reads it as an int or an Any's number: never as a reference,
        // which the collector may move)
        known_value(a, slot->u);
        break;
    }
    case LOADI: case LOADB: case LOADNIL: {
        const std::uint64_t k = op == LOADI ? wi(opsBx(ins)).u : op == LOADB ? wi(b).u : 0;
        emit(ST_LOADI, pc).v[H_KI] = k;
        now.drop(a);
        known_value(a, k);
        break;
    }
    case GETG: {
        const bool fl = float_next(next, a) || is_float_reg(a);
        emit(fl ? ST_LOADKF : ST_LOADK, pc).v[H_P] = reinterpret_cast<std::uint64_t>(im->globals[opBx(ins)]);
        fl ? wrote_f(a) : wrote_t(a);
        break;
    }
    case SETG: emit(now.in_t(a) ? ST_SETG_T : ST_SETG_M, pc).v[H_P] = reinterpret_cast<std::uint64_t>(im->globals[opBx(ins)]); break;
    IC(ADDI) IB(SUBI, b, c) IC(MULI) IC(BAND) IC(BOR) IC(BXOR) IB(SHL, b, c) IB(SHR, b, c)
    case MODI: {
        const std::uint64_t k = known[c] ? value[c] : 1;
        if ((k & 1) == 0 && static_cast<std::int64_t>(k) > 0 && std::has_single_bit(k)) {
            // (the word's low bits: twice the divisor, less one)
            const std::uint64_t mask = k - 1;
            const bool t = now.in_t(b);
            Piece& p = emit(imm32(mask) ? (t ? ST_MODI_P32_T : ST_MODI_P32_M) : t ? ST_MODI_P64_T : ST_MODI_P64_M, pc);
            p.v[H_M] = mask;
            p.v[H_P] = mask;
        } else if (const_int(c) && value[c] > 0) {
            by_const(now.in_t(b) ? ST_MODI_C_T : ST_MODI_C_M, pc, value[c]).slow = ST_ARITH;
        } else {
            static constexpr StencilId t[] = T6(MODI);
            binary(pc, t, b, c).slow = ST_ARITH;
        }
        wrote_t(a);
        break;
    }
    case FDIVI:
        if (const_int(c) && value[c] > 0) {
            by_const(now.in_t(b) ? ST_FDIVI_C_T : ST_FDIVI_C_M, pc, value[c]).slow = ST_ARITH;
        } else {
            static constexpr StencilId t[] = T6(FDIVI);
            binary(pc, t, b, c).slow = ST_ARITH;
        }
        wrote_t(a);
        break;
    UI(NEGI) UI(INVI) UI(ABSI) UI(NOT)
    IB(EQI, b, c) IB(NEI, b, c) IB(LTI, b, c) IB(LEI, b, c) IB(GTI, b, c) IB(GEI, b, c)
    FB(ADDF) FB(SUBF) FB(MULF) FB(DIVF)
    FC(EQF) FC(NEF) FC(LTF) FC(LEF) FC(GTF) FC(GEF)
    UF(NEGF) wrote_f(a); break;
    UF(ABSF) wrote_f(a); break;
    UF(F2I) wrote_t(a); break;
    case I2F: emit(now.in_t(b) ? ST_I2F_T : ST_I2F_M, pc); wrote_f(a); break;
    case DIVI: emit(ST_DIVI, pc); wrote_f(a); break;
    case IS:
        if (known[c] && value[c] == 0) {
            emit(now.in_t(b) ? ST_ISNONE_T : ST_ISNONE_M, pc);
            wrote_t(a);
        } else {
            helper(pc, &h_is, a);
        }
        break;
    case JMP: emit(ST_JMP, pc).target = off; break;
    case LOOP: count(pc, false); emit(ST_LOOP, pc).target = off; break;
    case JT: emit(now.in_t(a) ? ST_JT_T : ST_JT_M, pc).target = off; break;
    case JF: emit(now.in_t(a) ? ST_JF_T : ST_JF_M, pc).target = off; break;
    IJ(JFEQI) IJ(JFNEI) IJ(JFLTI) IJ(JFLEI) IJ(JFGTI) IJ(JFGEI)
    FJ(JFEQF) FJ(JFNEF) FJ(JFLTF) FJ(JFLEF) FJ(JFGTF) FJ(JFGEF)
    case FORLT: case FORGT:
        count(pc, false);
        emit(op == FORLT ? ST_FORLT : ST_FORGT, pc).target = word_off; wrote_t(a); break;
    case CALL:
        call(pc, next);
        now = Cached{};
        forget_from(a);
        now.set_t(a);   // (RET's value)
        break;
    case CALLV: {
        Piece& p = emit(ST_CALLV, pc);
        p.v[H_B] = reg(a);
        p.v[H_SLOT] = w;
        p.v[H_N] = a;
        p.v[H_IPN] = reinterpret_cast<std::uint64_t>(fn->code + next);
        now = Cached{};
        forget_from(a);
        now.set_t(a);
        break;
    }
    case CALLF: {
        Piece& p = emit(ST_CALLF, pc);
        p.v[H_B] = reg(a);
        p.v[H_N] = a;
        p.v[H_IPN] = reinterpret_cast<std::uint64_t>(fn->code + next);
        p.v[H_helper] = reinterpret_cast<std::uint64_t>(&h_callf);
        p.slow = ST_PUSHED;
        now = Cached{};
        forget_from(a);
        now.set_t(a);
        break;
    }
    case CALLM: pushes(pc, &h_callm, a); break;
    case RET: case RET0:
        if (generator) {
            emit(ST_SUSPEND, pc);
            now = Cached{};
            known.fill(false);
            break;
        }
        if (op == RET0) {
            emit(ST_RET_0, pc);
            break;
        }
        emit(now.in_t(a) ? ST_RET_T : ST_RET_M, pc); break;
    case GEN: case YIELD:
        emit(ST_SUSPEND, pc);
        now = Cached{};
        known.fill(false);
        break;
    case CALLN: {
        static const Image::Native sqrt_native = native_named("math.sqrt"), get_native = native_named("b.get"), set_native = native_named("b.set");
        static const Image::Native fixed_native = native_named("fixed.op"), f32_native = native_named("fixed.f32");
        if (im->natives[w] == fixed_native && b == 3 && known[a + 2] && fixed_known(static_cast<std::uint32_t>(value[a + 2] >> 1))) {
            fixed(pc, a, a, a + 1, static_cast<std::uint32_t>(value[a + 2] >> 1), &h_calln);
            forget_from(a + 1);
        } else if (im->natives[w] == f32_native) {
            kept(emit(now.in_f(a) ? ST_F32_F : ST_F32_M, pc), &h_calln, ST_KEEPF).v[H_B] = reg(a);
            wrote_f(a);
        } else if (im->natives[w] == sqrt_native) {
            emit(now.in_f(a) ? ST_SQRT_F : ST_SQRT_M, pc);
            wrote_f(a);
        } else if (im->natives[w] == get_native || im->natives[w] == set_native) {
            kept(emit(im->natives[w] == get_native ? ST_BGET : ST_BSET, pc), &h_calln);
            forget_from(a);
            wrote_t(a);
        } else if (const auto apart = reinterpret_cast<std::int64_t>(im->natives[w]) - reinterpret_cast<std::int64_t>(cache.base); apart > -INT64_C(0x70000000) && apart < INT64_C(0x70000000)) {
            Piece& p = emit(ST_NATIVE, pc);
            p.v[H_native] = reinterpret_cast<std::uint64_t>(im->natives[w]);
            p.v[H_N] = b;
            now = Cached{};
            forget_from(a);
            now.set_t(a);
            cache.helpers++;
        } else {
            helper(pc, &h_calln, a);
        }
        break;
    }
    case RESUME:
        if (const auto mode = static_cast<ResumeMode>(fn->code[pc + 1] & 0x7f); mode == M_FOR || mode == M_FORANY) {
            Piece& p = emit(ST_RESUME_FOR, pc);
            p.slow = ST_RESUME;
        } else {
            emit(ST_RESUME, pc);
        }
        now = Cached{};
        forget_from(a);
        now.set_t(a);
        cache.helpers++;
        break;
    case NEW:
        if (im->classrefs[opBx(ins)].vc == nullptr) {
            leave(pc);
            break;
        }
        make_object(im->classrefs[opBx(ins)].vc, pc);
        now = Cached{};
        wrote_t(a);
        break;
    case GETF: case TGET: {
        const bool fl = float_next(next, a) || is_float_reg(a), t = now.in_t(b);
        if (const std::uint32_t at = op == TGET ? static_cast<std::uint32_t>(tuple_class.field_offset) : fields_at(fn, b); at != 0)
            emit(fl ? (t ? ST_GETFFK_T : ST_GETFFK_M) : t ? ST_GETFK_T : ST_GETFK_M, pc).v[H_OFS] = at + reg(c);
        else
            emit(fl ? (t ? ST_GETFF_T : ST_GETFF_M) : t ? ST_GETF_T : ST_GETF_M, pc).v[H_OFS] = reg(c);
        fl ? wrote_f(a) : wrote_t(a);
        break;
    }
    case SETF:
        if (const std::uint32_t at = fields_at(fn, a); at != 0)
            emit(now.in_f(c) ? ST_SETFK_F : now.in_t(c) ? ST_SETFK_T : ST_SETFK_M, pc).v[H_OFS] = at + reg(b);
        else
            emit(now.in_f(c) ? ST_SETF_F : now.in_t(c) ? ST_SETF_T : ST_SETF_M, pc).v[H_OFS] = reg(b);
        SNAKEHEAD_VM_STORES(pieces.back(), ST_STORE);
        break;
#if SNAKEHEAD_VM_BORDER
    case LGET: { static constexpr StencilId t[] = T6(LGETW); binary(pc, t, b, c); wrote_t(a); break; }
#else
    case LGET:
#endif
    case LGETI: case LGETR: { static constexpr StencilId t[] = T6(LGET); binary(pc, t, b, c); wrote_t(a); break; }
    case LGETF: { static constexpr StencilId t[] = T6(LGETF); binary(pc, t, b, c); wrote_f(a); break; }
    case LGETB: { static constexpr StencilId t[] = T6(LGETB); binary(pc, t, b, c); wrote_t(a); break; }
    case LSET: {
        const bool i = now.in_t(b);
        emit(now.in_f(c) ? (i ? ST_LSETW_TF : ST_LSETW_MF) : i ? ST_LSETW_TM : now.in_t(c) ? ST_LSETW_MT : ST_LSETW_MM, pc);
        SNAKEHEAD_VM_STORES(pieces.back(), ST_STORE);
        break;
    }
    case LSETI: case LSETR: case LSETF: {
        const bool i = now.in_t(b);
        emit(now.in_f(c) ? (i ? ST_LSET_TF : ST_LSET_MF) : i ? ST_LSET_TM : now.in_t(c) ? ST_LSET_MT : ST_LSET_MM, pc);
        SNAKEHEAD_VM_STORES(pieces.back(), ST_STORE);
        break;
    }
    case LSETB: emit(now.in_t(b) ? ST_LSETB_TM : now.in_t(c) ? ST_LSETB_MT : ST_LSETB_MM, pc); break;
    case LAPPEND: kept(emit(now.in_f(b) ? ST_LAPPENDW_F : now.in_t(b) ? ST_LAPPENDW_T : ST_LAPPENDW_M, pc), &h_append, ST_KEEPS); break;
    case LAPPENDI: case LAPPENDR: case LAPPENDF: kept(emit(now.in_f(b) ? ST_LAPPEND_F : now.in_t(b) ? ST_LAPPEND_T : ST_LAPPEND_M, pc), &h_append, ST_KEEPS); break;
    case LAPPENDB: kept(emit(ST_LAPPENDB_M, pc), &h_append, ST_KEEPS); break;
    case LAPPENDV: {
        static constexpr StencilId s[] = {ST_LAPPEND_8, ST_LAPPEND_8, ST_LAPPEND_16, ST_LAPPEND_16, ST_LAPPEND_32, ST_LAPPEND_32, ST_LAPPEND_F32};
        const GcType* const type = narrow_type(w);
        if (type == nullptr) {
            helper(pc, &h_append, 256);
            break;
        }
        kept(emit(s[w - K_I8], pc), &h_append, ST_KEEPS).v[H_P] = reinterpret_cast<std::uint64_t>(type);
        break;
    }
    case GETFC: case SETFS: {
        const std::uint32_t field = op == GETFC ? c : b;
        Piece& p = kept(emit(op == SETFS ? ST_SETFS : now.in_t(b) ? ST_GETFC_T : ST_GETFC_M, pc), op == GETFC ? &h_getfc : &h_setfs);
        p.v[H_CELL] = new_cell();
        p.more = op == GETFC ? ST_GETFC_MORE : ST_SETFS_MORE;
        p.v[H_OFS] = reg(field);
        p.v[H_P] = std::uint64_t{2} << (field % 60);   // (its bit in the word of an int)
        op == GETFC ? wrote_t(a) : now.set_t(a);
        break;
    }
    case POWF: helper(pc, &h_powf, a); break;
    case LIN: helper(pc, &h_whole<op_lin>, a); break;
    case ORD: helper(pc, &h_whole<op_ord>, a); break;
    case LFIND: helper(pc, &h_whole<op_lfind>, a); break;
    case DKEYS: case DVALUES: case DITEMS: helper(pc, &h_whole<op_dlist>, a); break;
    case DDEL: helper(pc, &h_whole<op_ddel>, 256); break;
    case NOTNONE: case CHECK: emit(ST_NOTZERO, pc); break;
    case POWI: case FDIVF: case MODF: case PARSEI: case PARSEF: helper(pc, &h_more, a); break;
    case CMPIF: {
        // (bit 3: the float is on the left: the int against it the other way round)
        static constexpr StencilId is[6][4] = {T4I(IEQF), T4I(INEF), T4I(ILTF), T4I(ILEF), T4I(IGTF), T4I(IGEF)};
        static constexpr std::uint8_t turned[6] = {0, 1, 4, 5, 2, 3};
        const bool swapped = (w & 8) != 0;
        const std::uint32_t i = swapped ? c : b, d = swapped ? b : c;
        Piece& p = kept(emit(is[swapped ? turned[w & 7] : w & 7][(now.in_t(i) ? 2 : 0) + (now.in_f(d) ? 1 : 0)], pc), &h_cmpif);
        p.v[H_B] = reg(i);
        p.v[H_C] = reg(d);
        wrote_t(a);
        break;
    }
    case UNBOX: {
        const bool cls = (c & 1) != 0, t = now.in_t(b);
        const TypeTag tag = cls ? T_CLASS : im->types[w].tag;
        if (tag == T_FLOAT) {
            kept(emit(t ? ST_UNBOX_FLOAT_T : ST_UNBOX_FLOAT_M, pc), &h_unbox, ST_KEEPF);
            wrote_f(a);
            break;
        }
        if (const void* const type = sure_type(cls, w); type != nullptr) {
            Piece& p = kept(emit(t ? ST_UNBOX_TYPE_T : ST_UNBOX_TYPE_M, pc), &h_unbox);
            p.v[H_P] = reinterpret_cast<std::uint64_t>(type);
            if (cls) {   // (of a subclass)
                p.v[H_CELL] = new_cell();
                p.more = ST_UNBOX_MORE;
            }
        } else if (cls || tag == T_LIST || tag == T_DICT || tag == T_FUNC) {
            Piece& p = kept(emit(t ? ST_UNBOX_CELL_T : ST_UNBOX_CELL_M, pc), &h_unbox);
            p.v[H_CELL] = new_cell();
            p.more = ST_UNBOX_MORE;
        } else if (tag == T_INT)
            kept(emit(t ? ST_TO_INT_T : ST_TO_INT_M, pc), &h_unbox);
        else if (tag == T_BOOL)
            kept(emit(t ? ST_UNBOX_BOOL_T : ST_UNBOX_BOOL_M, pc), &h_unbox);
        else {
            helper(pc, &h_unbox, a);
            break;
        }
        wrote_t(a);
        break;
    }
    case ANYIS: {
        const bool cls = (c & 1) != 0, t = now.in_t(b);
        const TypeTag tag = cls ? T_CLASS : im->types[w].tag;
        if (cls || tag == T_LIST || tag == T_DICT) {
            const void* const type = sure_type(cls, w);
            Piece& p = kept(emit(type == nullptr ? (t ? ST_ANYIS_CELL_T : ST_ANYIS_CELL_M) : t ? ST_ANYIS_TYPE_T : ST_ANYIS_TYPE_M, pc), &h_anyis);
            p.v[H_P] = reinterpret_cast<std::uint64_t>(type);
            p.v[H_CELL] = new_cell();
            p.more = ST_ANYIS_MORE;
        } else if (const void* const type = sure_type(cls, w); type != nullptr)
            kept(emit(t ? ST_ANYIS_TYPE_T : ST_ANYIS_TYPE_M, pc), &h_more).v[H_P] = reinterpret_cast<std::uint64_t>(type);
        else if (tag == T_INT)
            kept(emit(t ? ST_ANYIS_INT_T : ST_ANYIS_INT_M, pc), &h_more);
        else if (tag == T_FLOAT)
            emit(t ? ST_ANYIS_FLOAT_T : ST_ANYIS_FLOAT_M, pc);
        else if (tag == T_BOOL)
            emit(t ? ST_ANYIS_BOOL_T : ST_ANYIS_BOOL_M, pc);
        else {
            helper(pc, &h_more, a);
            break;
        }
        wrote_t(a);
        break;
    }
    case LLEN: emit(now.in_t(b) ? ST_LLEN_T : ST_LLEN_M, pc); wrote_t(a); break;
    case LGETV: {
        static constexpr StencilId s[] = {ST_LGET_I8, ST_LGET_U8, ST_LGET_I16, ST_LGET_U16, ST_LGET_I32, ST_LGET_U32, ST_LGET_F32};
        if ((w & any_list) != 0) {
            const bool t = now.in_t(b);
            if (im->types[w & ~any_list].tag == T_INT) {
                kept(emit(t ? ST_ITEM_INT_T : ST_ITEM_INT_M, pc), &h_lget_any);
                wrote_t(a);
            } else if (im->types[w & ~any_list].tag == T_UNION) {
                kept(emit(t ? ST_ITEM_NUM_T : ST_ITEM_NUM_M, pc), &h_lget_any);
                wrote_t(a);
            } else {
                kept(emit(t ? ST_ITEM_FLOAT_T : ST_ITEM_FLOAT_M, pc), &h_lget_any, ST_KEEPF);
                wrote_f(a);
            }
            break;
        }
        const GcType* const type = narrow_type(w);
        if (type == nullptr) {
            helper(pc, &h_lgetv, a);
            break;
        }
        kept(emit(s[w - K_I8], pc), &h_lgetv, w == K_F32 ? ST_KEEPF : ST_KEEP).v[H_P] = reinterpret_cast<std::uint64_t>(type);
        if (w == K_F32)
            wrote_f(a);
        else
            wrote_t(a);
        break;
    }
    case LSETV: {
        static constexpr StencilId s[] = {ST_LSET_8, ST_LSET_8, ST_LSET_16, ST_LSET_16, ST_LSET_32, ST_LSET_32, ST_LSET_F32};
        if ((w & any_list) != 0) {
            const bool t = now.in_t(a);
            kept(emit(im->types[w & ~any_list].tag == T_INT ? (t ? ST_ITEM_SET_INT_T : ST_ITEM_SET_INT_M) : t ? ST_ITEM_SET_FLOAT_T : ST_ITEM_SET_FLOAT_M, pc), &h_lset_any, ST_KEEPS);
            break;
        }
        const GcType* const type = narrow_type(w);
        if (type == nullptr) {
            helper(pc, &h_lsetv, 256);
            break;
        }
        kept(emit(s[w - K_I8], pc), &h_lsetv, ST_KEEPS).v[H_P] = reinterpret_cast<std::uint64_t>(type);
        break;
    }
    case DGET: helper(pc, &h_dget, a); break;
    case DSET: helper(pc, &h_dset, 256); break;
    case DIN: helper(pc, &h_din, a); break;
    case EQS: kept(emit(ST_EQS_MM, pc), &h_eqs); wrote_t(a); break;
    case NES: kept(emit(ST_NES_MM, pc), &h_nes); wrote_t(a); break;
    case FIX:
        if (fixed_known(w))
            fixed(pc, a, b, c, w, &h_fix);
        else
            helper(pc, &h_fix, a);
        break;
    case STRLEN: helper(pc, &h_strlen, a); break;
    case SGET: helper(pc, &h_sget, a); break;
    case CONCAT: helper(pc, &h_concat, a); break;
    case APPEND: helper(pc, &h_grow, a); break;   // (its room is above it)
    case SHARE: helper(pc, &h_share, a); break;
    case NEWTUP: make_tuple(pc, tref_of(im, w)); break;
    case LTS: case LES: case GTS: case GES: case STRMUL: case SLICE: case SIN: case JOIN: case TOSTR: case REPR:
    case FIXED: case NEWLIST: case LSLICE: case NEWDICT: case DLEN: case TRUTH: case FUNC:
        helper(pc, &h_more, a);
        break;
    case ISINST: helper(pc, &h_isinst, a); break;
    case EQT: {
        const TypeDesc& d = im->types[w & 0x3fffffffu];
        const TypeTag of = d.tag == T_OPT ? im->types[d.a].tag : d.tag;
        const bool ne = (w >> 31) != 0;
        if (of == T_STR || (d.tag == T_ANY && (w >> 30 & 1) == 0)) {   // (words as an Any's; not an item of a tuple, which is itself first: a nan)
            kept(emit(ne ? ST_DNE_MM : ST_DEQ_MM, pc), &h_eqt).v[H_CELL] = new_cell();
            wrote_t(a);
            break;
        }
        if (of != T_CLASS) {
            helper(pc, &h_eqt, a);
            break;
        }
        Piece& p = kept(emit(ne ? ST_NET_SAME : ST_EQT_SAME, pc), &h_eqt);
        p.v[H_CELL] = new_cell();
        p.more = ne ? ST_NE_MORE : ST_EQ_MORE;
        wrote_t(a);
        break;
    }
    case BOX:
        switch (im->types[w].tag) {
        case T_INT: emit(now.in_t(b) ? ST_BOX_INT_T : ST_BOX_INT_M, pc); wrote_t(a); break;
        case T_BOOL: emit(now.in_t(b) ? ST_BOX_BOOL_T : ST_BOX_BOOL_M, pc); wrote_t(a); break;
        case T_FLOAT: emit(now.in_f(b) ? ST_BOX_FLOAT_F : ST_BOX_FLOAT_M, pc); wrote_t(a); break;
        default: helper(pc, &h_box, a); break;
        }
        break;
    case DYNTO:
        switch (im->types[w].tag) {
        case T_INT: kept(emit(now.in_t(b) ? ST_TO_INT_T : ST_TO_INT_M, pc), &h_dynto); wrote_t(a); break;
        case T_FLOAT: kept(emit(now.in_t(b) ? ST_TO_FLOAT_T : ST_TO_FLOAT_M, pc), &h_dynto, ST_KEEPF); wrote_f(a); break;
        case T_BOOL: kept(emit(now.in_t(b) ? ST_UNBOX_BOOL_T : ST_UNBOX_BOOL_M, pc), &h_dynto); wrote_t(a); break;
        case T_STR:
            kept(emit(now.in_t(b) ? ST_UNBOX_TYPE_T : ST_UNBOX_TYPE_M, pc), &h_dynto).v[H_P] = reinterpret_cast<std::uint64_t>(&StrObject::gc_type);
            wrote_t(a);
            break;
        case T_OPT:
            if (const TypeTag of = im->types[im->types[w].a].tag; of != T_CLASS && of != T_STR) {
                helper(pc, &h_dynto, a);
                break;
            }
            [[fallthrough]];
        case T_CLASS: {
            const bool t = now.in_t(b), none = im->types[w].tag == T_OPT;
            Piece& p = kept(emit(none ? (t ? ST_UNBOX_OPT_T : ST_UNBOX_OPT_M) : t ? ST_UNBOX_CELL_T : ST_UNBOX_CELL_M, pc), &h_dynto);
            p.v[H_CELL] = new_cell();
            p.more = ST_UNBOX_MORE;
            wrote_t(a);
            break;
        }
        case T_UNION:
            {
                const bool t = now.in_t(b);
                bool one = true;
                StencilId id{};
                switch (im->types[w].items.size() == 2 ? im->types[w].as_is : 0) {   // (`T | None`)
                case 1 << A_NONE | 1 << A_INT | 1 << A_BOOL: id = t ? ST_TO_NUM_T : ST_TO_NUM_M; break;
                case 1 << A_NONE | 1 << A_FLOAT: id = t ? ST_TO_FLOAT_OR_T : ST_TO_FLOAT_OR_M; break;
                case 1 << A_NONE | 1 << A_BOOL: id = t ? ST_TO_BOOL_OR_T : ST_TO_BOOL_OR_M; break;
                case 1 << A_NONE | 1 << A_OBJ: id = t ? ST_TO_STR_OR_T : ST_TO_STR_OR_M; break;
                default: helper(pc, &h_dynto, a); one = false;
                }
                if (one) {
                    kept(emit(id, pc), &h_dynto);
                    wrote_t(a);
                }
            }
            break;
        default: helper(pc, &h_dynto, a); break;
        }
        break;
    case DYN: case QDYN: case DYN2:
        if (!dynamic(pc, op == QDYN ? im->qslots[w]->w : w))
            leave(pc);
        break;
    default: leave(pc);
    }
#undef IB
#undef IC
#undef FB
#undef FC
#undef IJ
#undef FJ
#undef UI
#undef UF
}

bool Compiler::run(FnCode* out)
{
    leader.assign(fn->ncode + 1, 0);
    first.assign(fn->ncode + 1, -1);
    entries.assign(fn->ncode, {});
    head.assign(fn->ncode, 0);
    count(0, true);   // (before the first instruction's code: calls of compiled code come by it, the interpreter counts its own)
    std::uint32_t last = 0;
    for (std::uint32_t pc = 0; pc < fn->ncode;) {
        const std::uint32_t ins = fn->code[pc];
        const auto op = static_cast<Op>(ins & 0xff);
        const std::uint32_t next = pc + 1 + words_after(op);
        std::int64_t to = INT64_MAX;   // (none)
        if (op == JMP || op == JT || op == JF || op == LOOP)
            to = std::int64_t{pc} + 1 + opsBx(ins);
        else if ((op >= JFEQI && op <= FORGT))
            to = std::int64_t{next} + static_cast<std::int32_t>(fn->code[pc + 1]);
        if (to != INT64_MAX) {
            if (to < 0 || to >= fn->ncode)
                return false;
            leader[static_cast<std::size_t>(to)] = 1;
            if (mir_after != 0 && to <= pc)
                head[static_cast<std::size_t>(to)] = 1;
        }
        generator |= op == GEN;
        last = pc;
        pc = next;
    }
    for (const Handler& h : fn->handlers)
        if (h.target < fn->ncode)
            leader[h.target] = 1;
    for (std::uint32_t pc = 0; pc < fn->ncode; pc += 1 + words_after(static_cast<Op>(fn->code[pc] & 0xff))) {
        if (leader[pc] != 0) {
            now = Cached{};
            known.fill(false);
        }
        const auto counted_by_mir = [&](std::uint32_t at, StencilId count, StencilId hot) {
            loops.push_back(std::make_unique<MirLoop>());
            MirLoop& l = *loops.back();
            l.left = mir_after;
            l.fn = fn;
            l.pc = at;
            Piece& p = emit(count, pc);
            p.v[H_CELL] = reinterpret_cast<std::uint64_t>(static_cast<Loop*>(&l));
            p.slow = hot;
        };
        if (pc == 0 && mir_after != 0 && !generator)   // (where the loop begins at 0 too: what goes round it comes behind this)
            counted_by_mir(whole_pc, ST_WHOLE, ST_WHOLE_HOT);
        first[pc] = static_cast<int>(pieces.size());
        entries[pc].t = static_cast<std::int16_t>(now.any_t());
        entries[pc].f = static_cast<std::int16_t>(now.any_f());
        if (head[pc] != 0)
            counted_by_mir(pc, ST_HEAD, ST_HEAD_HOT);
        instruction(pc);
        if (mir_notes_wanted)
            note(pc);
    }
    {   // (a function's code never falls off its end; if it did, the interpreter would say so)
        Piece p;
        p.id = ST_EXIT_HERE;
        p.pc = last;
        p.v[H_PC] = last;
        pieces.push_back(p);
    }

    // places: the hot code of every piece in order, then the cold code
    std::uint32_t at = 0;
    for (Piece& p : pieces) {
        p.at = at;
        at += stencils[p.id].hot;
    }
    const std::uint32_t hot = at;
    for (Piece& p : pieces) {
        p.cold = at;
        at += stencils[p.id].cold;
        if (p.more != stencil_count) {
            p.more_at = at;
            at += stencils[p.more].hot + jump_size + stencils[p.more].cold;
        }
        if (p.slow != stencil_count) {
            p.slow_at = at;
            at += stencils[p.slow].hot + jump_size + stencils[p.slow].cold;   // (its jump on)
        }
        if (p.boxed) {
            p.boxed_at = at;
            at += stencils[ST_BOXED].hot + jump_size + stencils[ST_BOXED].cold;
        }
    }
    // what a stencil's hole is filled with; its hot and cold code are at hot_at and cold_at, and `cont` is what comes after it
    std::uint64_t home = 0;
    const auto value = [&](const Piece& p, StencilId id, const Hole& h, std::uint32_t hot_at, std::uint32_t cold_at, std::uint64_t cont) {
        std::uint64_t v;
        switch (h.sym) {
        case H_CONT: v = cont; break;
        case H_TARGET: v = home + pieces[static_cast<std::size_t>(first[p.target])].at; break;
        case H_SLOW: v = home + (p.more != stencil_count && id != p.more ? p.more_at : p.slow_at); break;
        case H_RETRY: v = home + p.at; break;
        case H_BOXED: v = home + p.boxed_at; break;
        case H_HOT: v = home + hot_at; break;
        case H_COLD: v = home + cold_at; break;
        case H_RODATA: v = reinterpret_cast<std::uint64_t>(cache.base); break;
        case H_nframes: v = reinterpret_cast<std::uint64_t>(&nframes); break;
        case H_interrupt: v = reinterpret_cast<std::uint64_t>(&snakehead::detail::interrupt_state); break;
        case H_return_count: v = reinterpret_cast<std::uint64_t>(&return_count); break;
        case H_native_image: v = reinterpret_cast<std::uint64_t>(&native_image); break;
        case H_raised_here: v = reinterpret_cast<std::uint64_t>(&raised_here); break;
        case H_regs_used: v = reinterpret_cast<std::uint64_t>(&regs_used); break;
        case H_regs_end: v = reinterpret_cast<std::uint64_t>(regs + SNAKEHEAD_VM_REGISTERS); break;
        case H_frames_last: v = reinterpret_cast<std::uint64_t>(&frame_last); break;
        case H_list_word_type: v = reinterpret_cast<std::uint64_t>(&ListObject<Word>::gc_type); break;
        case H_str_type: v = reinterpret_cast<std::uint64_t>(&StrObject::gc_type); break;
        case H_dyniter_type: v = reinterpret_cast<std::uint64_t>(&dyniter_classes[0].gctype); break;
        case H_tuple_type: v = reinterpret_cast<std::uint64_t>(&tuple_class.gctype); break;
        case H_bytes_type: v = reinterpret_cast<std::uint64_t>(&BytesObject::gc_type); break;
#if defined(SNAKEHEAD_THREADS)   // (one's bytes are read under its lock)
        case H_bytearray_type: v = reinterpret_cast<std::uint64_t>(&cache); break;   // (no type: never found)
#else
        case H_bytearray_type: v = reinterpret_cast<std::uint64_t>(&ByteArrayObject::gc_type); break;
#endif
        case H_new: v = reinterpret_cast<std::uint64_t>(&h_new); break;
        case H_arith: v = reinterpret_cast<std::uint64_t>(&h_arith); break;
        case H_loose_ints: v = reinterpret_cast<std::uint64_t>(&LooseList<Int>::gc_type); break;
        case H_loose_floats: v = reinterpret_cast<std::uint64_t>(&LooseList<double>::gc_type); break;
        case H_loose_refs: v = reinterpret_cast<std::uint64_t>(&LooseList<Object*>::gc_type); break;
        case H_holds: v = reinterpret_cast<std::uint64_t>(&h_holds); break;
        case H_resume: v = reinterpret_cast<std::uint64_t>(&h_resume); break;
        case H_suspend: v = reinterpret_cast<std::uint64_t>(&h_suspend); break;
        case H_optimise: v = reinterpret_cast<std::uint64_t>(&optimise); break;
        case H_left: v = reinterpret_cast<std::uint64_t>(&left); break;
#if !defined(SNAKEHEAD_GC_MINI)   // (the VM's thread has the first heap, which is near)
        case H_marking: v = reinterpret_cast<std::uint64_t>(&snakehead::gc::current_heap().state.marking); break;
        case H_phases: v = reinterpret_cast<std::uint64_t>(&snakehead::gc::current_heap().state.marking); break;
#if defined(SNAKEHEAD_GC_STRESS)
        case H_to_step: v = reinterpret_cast<std::uint64_t>(&always_due); break;
#else
        case H_to_step: v = reinterpret_cast<std::uint64_t>(&snakehead::gc::current_heap().state.to_step); break;
#endif
        case H_store: v = reinterpret_cast<std::uint64_t>(&h_store); break;
#endif
#if SNAKEHEAD_VM_RECORD
        case H_sampled: v = reinterpret_cast<std::uint64_t>(&h_sampled); break;
#endif
        case H_fill: v = reinterpret_cast<std::uint64_t>(&h_fill); break;
        case H_OPERS_AT: v = shared_code(ST_OPERS); break;
        case H_boxed: v = reinterpret_cast<std::uint64_t>(&h_boxed); break;
        case H_convert: v = reinterpret_cast<std::uint64_t>(&h_convert); break;
        default: v = p.v[h.sym];
        }
        return v + static_cast<std::uint64_t>(static_cast<std::int64_t>(h.add));
    };
    Far far;
    const auto calls = [&](const Piece& p, StencilId id) {
        for (std::uint32_t k = stencils[id].hole; k < stencils[id].hole + std::uint32_t{stencils[id].holes}; k++)
            if (Far::called(holes[k]))
                far.ask(value(p, id, holes[k], 0, 0, 0), at);
    };
#if defined(__aarch64__)
    at = (at + 7) & ~7u;
    for (const Piece& p : pieces) {
        calls(p, p.id);
        if (p.more != stencil_count)
            calls(p, p.more);
        if (p.slow != stencil_count)
            calls(p, p.slow);
        if (p.boxed)
            calls(p, ST_BOXED);
    }
#endif
    const std::size_t start = room(at);
    if (start + at > cache.size)
        return false;
    std::vector<unsigned char> code(at, filling);
    unsigned char* const bytes = code.data();
    home = reinterpret_cast<std::uint64_t>(cache.base) + start;
    bool ok = true;

    auto copy = [&](const Piece& p, StencilId id, std::uint32_t hot_at, std::uint32_t cold_at, std::uint64_t cont) {
        const Stencil& st = stencils[id];
        std::memcpy(bytes + hot_at, stencil_code + st.at, st.hot);
        std::memcpy(bytes + cold_at, stencil_code + st.at + st.hot, st.cold);
        for (std::uint32_t k = st.hole; k < st.hole + std::uint32_t{st.holes}; k++) {
            const Hole& h = holes[k];
            const std::uint32_t where = h.at < st.hot ? hot_at + h.at : cold_at + (h.at - st.hot);
            std::uint64_t v = value(p, id, h, hot_at, cold_at, cont);
            if (Far::called(h))
                v = far.way(v, home);
            ok &= fill(bytes + where, static_cast<HoleKind>(h.kind), v, home + where);
        }
    };
    for (std::size_t i = 0; i < pieces.size(); i++) {
        const Piece& p = pieces[i];
        const std::uint64_t next = i + 1 < pieces.size() ? home + pieces[i + 1].at : home + p.at;
        copy(p, p.id, p.at, p.cold, next);
        const auto apart = [&](StencilId id, std::uint32_t where) {   // (in the cold code, and a jump on)
            const std::uint32_t jump = where + stencils[id].hot;
            copy(p, id, where, jump + jump_size, next);
            put_jump(bytes + jump, next, home + jump);
        };
        if (p.more != stencil_count)
            apart(p.more, p.more_at);
        if (p.slow != stencil_count)
            apart(p.slow, p.slow_at);
        if (p.boxed)
            apart(ST_BOXED, p.boxed_at);
    }
    far.write(bytes);
    if (!ok || !put(start, bytes, at))
        return false;
    taken(start, at);
    out->at = static_cast<std::uint32_t>(start);
    out->size = at;
    out->cells = std::move(cells);
    out->notes = std::move(notes);
    out->call_cells = std::move(call_cells);
    out->loops = std::move(loops);
    for (std::uint32_t pc = 0; pc < fn->ncode; pc++)
        if (first[pc] >= 0 && pieces[static_cast<std::size_t>(first[pc])].id != ST_EXIT_HERE)
            entries[pc].at = static_cast<std::uint32_t>(start) + pieces[static_cast<std::size_t>(first[pc])].at;
    if (pieces[0].id == ST_WHOLE)   // (the interpreter's calls count as well)
        entries[0].at = static_cast<std::uint32_t>(start);
    out->entries = std::move(entries);
    cache.hot += hot;
    cache.instructions += pieces.size() - 1;
    return true;
}

void print_stats()
{
    const auto n = [](std::uint64_t v) { return std::to_string(v); };
    const std::uint64_t us = cache.nanoseconds / 1000;
    const std::string part = n(us % 1000);
    snakehead::write_line(snakehead::Stream::err, "jit: " + n(cache.functions) + " functions, " + n(cache.instructions) + " instructions, " + n(cache.top) + " bytes of code (" + n(cache.hot)
                          + " hot), " + n(us / 1000) + "." + std::string(3 - part.size(), '0') + part + " ms; " + n(cache.helpers) + " by a helper, " + n(cache.exits_static) + " left to the interpreter; the cells asked for " + n(cache.asked)
                          + (cache.freed != 0 ? "; " + n(cache.freed) + " freed" : ""));
    std::string left = "jit: entered " + n(cache.entered) + " times; left at:";
    static const char* const names[] = {
#define OP(name) #name,
#include "../opcodes.def"
#undef OP
    };
    for (int k = 0; k < op_count; k++)
        if (cache.left_at[k] != 0)
            left += " " + std::string(names[k]) + " " + n(cache.left_at[k]);
    for (int k = 0; k < 256; k++)
        if (cache.left_dyn[k] != 0)
            left += (left.find("; dynamic") == std::string::npos ? "; dynamic operations (DOp):" : "") + std::string(" ") + std::to_string(k) + ": " + n(cache.left_dyn[k]);
    snakehead::write_line(snakehead::Stream::err, left);
}

// Whether a list's block, count and capacity are where the stencils read them
bool layout_ok()
{
    list<Int> l;
    for (int i = 0; i < 5; i++)
        l.append(Int(i));
    const auto* o = static_cast<const ListObject<Int>*>(l.object());
    const auto* p = reinterpret_cast<const L*>(o);
    return p->type == o->type && p->data == static_cast<const void*>(o->items.begin()) && p->size == o->items.size()
           && p->capacity == o->items.capacity() && o->items.capacity() != o->items.size();
}

bool asked = false;   // SNAKEHEAD_VM_JIT is set: that the JIT cannot run is worth a line then

// The stencils that are in the cache once, after the constants: what the cold code of many instructions goes on to
constexpr StencilId shared[] = {ST_OPERS, ST_OPERATED, ST_LEAVES};
std::uint32_t shared_at[std::size(shared)];
std::uint64_t shared_code(StencilId id)
{
    std::size_t i = 0;
    while (shared[i] != id)
        i++;
    return reinterpret_cast<std::uint64_t>(cache.base) + shared_at[i];
}
bool put_shared()
{
    for (std::size_t i = 0; i < std::size(shared); i++) {
        const Stencil& st = stencils[shared[i]];
        const std::size_t at = (cache.top + 15) & ~std::size_t{15};
        std::uint32_t n = std::uint32_t{st.hot} + st.cold;
        const std::uint64_t home = reinterpret_cast<std::uint64_t>(cache.base) + at;
        bool known = true;
        const auto value = [&](const Hole& h) {
            std::uint64_t v;
            switch (h.sym) {
            case H_HOT: v = home; break;
            case H_COLD: v = home + st.hot; break;
            case H_oper: v = reinterpret_cast<std::uint64_t>(&h_oper); break;
            case H_operated: v = reinterpret_cast<std::uint64_t>(&h_operated); break;
            case H_nframes: v = reinterpret_cast<std::uint64_t>(&nframes); break;
            case H_frames: v = reinterpret_cast<std::uint64_t>(&frames); break;
            default: v = 0; known = false;
            }
            return v + static_cast<std::uint64_t>(static_cast<std::int64_t>(h.add));
        };
        Far far;
        const Hole* const from = holes + st.hole;
        std::uint32_t whole = (n + 7) & ~7u;
        for (const Hole* h = from; h < from + st.holes; h++)
            if (Far::called(*h))
                far.ask(value(*h), whole);
        if (whole > ((n + 7) & ~7u))
            n = whole;
        std::vector<unsigned char> code(n, filling);
        std::memcpy(code.data(), stencil_code + st.at, std::size_t{st.hot} + st.cold);
        for (const Hole* h = from; h < from + st.holes; h++)
            if (!fill(code.data() + h->at, static_cast<HoleKind>(h->kind), Far::called(*h) ? far.way(value(*h), home) : value(*h), home + h->at))
                return false;
        if (!known)
            return false;
        far.write(code.data());
        if (!put(at, code.data(), n))
            return false;
        shared_at[i] = static_cast<std::uint32_t>(at);
    }
    return true;
}
// (MIR's JIT makes code for x86-64 alone, and the functions that its code calls are written for it: elsewhere, as where the compiler is not
// linked in, the baseline's code is all there is)
#if !defined(SNAKEHEAD_VM_UNITS)
#if defined(__x86_64__)
#define SNAKEHEAD_VM_UNITS 1
#else
#define SNAKEHEAD_VM_UNITS 0
#endif
#endif
#if SNAKEHEAD_VM_UNITS
#include "mir.inc"
#else
#include "mir_none.inc"
#endif

// The code cache, before the first function is compiled; false: this system gives no memory for code
bool make_cache()
{
    if (!layout_ok() || !reserve() || !put(0, stencil_rodata, sizeof stencil_rodata) || !put_shared()) {
        if (asked)
            snakehead::write_line(snakehead::Stream::err, "shvm: the JIT cannot run here; interpreting");
        return false;
    }
    if (cache.stats)
        std::atexit(print_stats);
    if (mir.stats)
        std::atexit(print_mir_stats);
    return true;
}

}  // namespace

// Compiles f; false: it stays interpreted (and is not tried again)
SNAKEHEAD_COLD bool compile(const Func* f)
{
    const std::lock_guard<std::mutex> held(cache_lock);
    if (f->jit != nullptr)   // (another thread did)
        return true;
    if (cache.base == nullptr && !make_cache()) {
        on = false;
        return false;
    }
    struct timespec t0, t1;
    clock_gettime(CLOCK_MONOTONIC, &t0);
    auto code = std::make_unique<FnCode>();
    const bool ok = Compiler(f).run(code.get());
    clock_gettime(CLOCK_MONOTONIC, &t1);
    cache.nanoseconds += static_cast<std::uint64_t>((t1.tv_sec - t0.tv_sec) * 1000000000ll + (t1.tv_nsec - t0.tv_nsec));
    if (!ok)
        return false;
    cache.functions++;
    // (its code and its entries before what leads to them)
    // (one whose first instruction is the interpreter's too: a call enters it, and leaves with the frame there)
    const unsigned char* const first = cache.base + code->at;
    __atomic_store_n(&f->jit, code.release(), __ATOMIC_RELEASE);
    __atomic_store_n(&f->jit_code, first, __ATOMIC_RELEASE);
    return true;
}

// -- code let go of ---------------------------------------------------------------------------------

// Code no function has any more, while a frame may still return into it
std::vector<std::pair<const Func*, FnCode*>> retired;

// Gives back what no frame runs. A frame's return address in compiled code is its caller's, and code that
// is on the C stack has called a helper: either way the function it is of has a frame.
void free_retired()
{
    std::erase_if(retired, [](const auto& r) {
        for (int i = 0; i < nframes; i++)
            if (frames[i].fn == r.first)
                return false;
        give_back(r.second->at, r.second->size);
        for (const auto& l : r.second->loops)
            if (l->size != 0)
                give_back(l->at, l->size);
        cache.freed++;
        delete r.second;
        return true;
    });
}

// f's code is not to be entered any more: its function was defined anew, or one it calls. It counts from
// the start again, for the code made of what it calls now.
void hides(const VClass* c)
{
    mir_epoch++;
    const std::lock_guard<std::mutex> held(targets_lock);
    for (auto& [of, t] : targets)
        if (std::get<0>(of) == c)
            __atomic_store_n(&t.cls, nullptr, __ATOMIC_RELEASE);
}

// Whether MIR's JIT made code of f, which may name the methods that the classes it met have (unit.py, call_unit)
bool by_type(const Func* f)
{
    if (f->gen_unit != nullptr)
        return true;
    if (f->jit != nullptr)
        for (const auto& l : f->jit->loops)
            if (l->code != nullptr)
                return true;
    return false;
}
void forget(const Func* f)
{
    f->countdown = 1;
    f->met = false;
    f->gen_unit = nullptr;
    mir_epoch++;   // (what the cells say of calls)
    if (f->jit == nullptr)
        return;
    retired.emplace_back(f, const_cast<FnCode*>(f->jit));
    f->jit_code = nullptr;   // (a call of f in code that stays leaves for the interpreter)
    f->unit = f->any_unit = nullptr;
    f->jit = nullptr;
}
// The name that a REPL's definition of a function had before (`f$3`: f$2, `C$2.m`: C.m); empty for another
std::string name_before(std::string_view name)
{
    for (std::size_t at = name.find('$'); at != std::string_view::npos; at = name.find('$', at + 1)) {
        std::size_t end = at + 1;
        std::uint32_t n = 0;
        for (; end < name.size() && end < at + 9 && name[end] >= '0' && name[end] <= '9'; end++)
            n = n * 10 + static_cast<std::uint32_t>(name[end] - '0');
        if (n >= 2 && (end == name.size() || name[end] == '.'))
            return std::string(name.substr(0, at)) + (n == 2 ? std::string() : "$" + std::to_string(n - 1)) + std::string(name.substr(end));
    }
    return {};
}
// When `now` is loaded after other images (a REPL's chunk): the code of the chunk before it, which has run,
// and of the functions that it defines anew under a name of their own. What calls one of these still
// (a value made of it) finds it interpreted, and compiled again once it is hot.
void loaded_after(const Image* before, const Image* now)
{
    bool any = false;
    const auto drop = [&](const Func* f) {
        if (f == nullptr || f->jit == nullptr)
            return;
        for (int i = 0; i < nframes; i++)
            if (frames[i].fn == f)
                return;
        forget(f);
        any = true;
    };
    drop(before->entry);
    for (const Func* f : now->funcs)
        if (const std::string name = name_before(f->name); !name.empty())
            drop(find_named(linker.funcs, name));
    if (any) {
        const std::lock_guard<std::mutex> held(cache_lock);
        free_retired();
    }
}
// After an image whose functions are defined anew (relink)
void forgotten()
{
    const std::lock_guard<std::mutex> held(cache_lock);
    const auto reset = [](const FnCode* code) {
        for (const auto& cell : code->call_cells)
            for (const Target*& to : cell->target)
                __atomic_store_n(&to, &no_target, __ATOMIC_RELEASE);
    };
    for (const Image* i : linker.images)
        for (const Func* f : i->funcs)
            if (f->jit != nullptr)
                reset(f->jit);
    for (const auto& [f, code] : retired)   // (a frame may run it still)
        reset(code);
    free_retired();
    if (cache.stats)
        snakehead::write_line(snakehead::Stream::err, "jit: " + std::to_string(cache.freed) + " functions' code freed, " + std::to_string(retired.size())
                              + " to free, the cache used up to " + std::to_string(cache.top));
}

// Where a function is entered or goes round a loop, its countdown at 1: whether it has compiled
// code. A countdown is 1 at first (a function not met yet), then what is left of the
// threshold; it stays at 1 for one with code, and is as long as it goes for one that stays interpreted, so that it costs the interpreter one subtraction.
[[gnu::noinline]] bool ready(const Func* f)
{
    if (!on) {
        f->countdown = ~0u;
        return false;
    }
    if (!f->met) {
        f->met = true;
        if (threshold > 1) {
            f->countdown = threshold - 1;
            return false;
        }
    }
    const bool ok = compile(f);
    f->countdown = ok ? 1 : ~0u;
    return ok;
}
// (the same, asked by a helper)
inline bool counted(const Func* f)
{
    if (f->countdown != 1) {
        f->countdown--;
        return false;
    }
    return f->jit != nullptr || ready(f);
}

// When an image is loaded. SNAKEHEAD_VM_JIT: off (or 0, no, false); or a number (the calls and loop rounds before a
// function is compiled), "stats" or both ("stats,1")
void start()
{
    const char* v = std::getenv("SNAKEHEAD_VM_JIT");
    if (!asked)
        mir_options(std::getenv("SNAKEHEAD_VM_MIR")), mir_after = mir.after, mir_notes_wanted = mir.after != 0 && !mir.blank;
    if (v == nullptr || asked)
        return;
    asked = true;
    if (const std::string_view no = v; no == "off" || no == "0" || no == "no" || no == "false") {
        on = false;
        return;
    }
    if (std::strncmp(v, "stats", 5) == 0) {
        cache.stats = true;
        v += v[5] == ',' ? 6 : 5;
    }
    if (*v != '\0')
        threshold = static_cast<std::uint32_t>(std::max(1, std::atoi(v)));
}

void left_for_stats(const Func* fn, std::uint32_t pc)
{
    const std::uint32_t* const ip = fn->code + pc;
    const auto op = static_cast<Op>(ip[0] & 0xff);
    cache.left_at[op]++;
    if (op == DYN || op == QDYN || op == DYN2)
        cache.left_dyn[dyn_word(fn->image, ip) & 0xff]++;
}

// Runs compiled code from an instruction's entry: what it answers (abi.hpp) once it leaves. The
// frame it leaves in is the top one then.
[[gnu::always_inline]] inline std::uint64_t enter(const FnCode::Entry& e, Word* R, Frame* fr)
{
    if (cache.stats) [[unlikely]]
        cache.entered++;
    raised_here = &ctx().raised;
    handling_here = &ctx().handling;
    const std::uint64_t r = reinterpret_cast<Code>(cache.base + e.at)(
        reinterpret_cast<W*>(R), reinterpret_cast<F*>(fr), e.t >= 0 ? R[e.t].i : 0, e.f >= 0 ? R[e.f].f : 0.0);
    if (cache.stats) [[unlikely]]
        left_for_stats(frames[nframes - 1].fn, static_cast<std::uint32_t>(r));
    return r;
}

}  // namespace snakehead::vm::jit
