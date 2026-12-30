// SPDX-License-Identifier: MIT
// Part of jit.inc: loops compiled by MIR's JIT, a TRIAL (docs/design/mir-vm.md, backend/snkpy/unit.py). Off unless the environment
// has SNAKEHEAD_VM_MIR and the compiler, which is Python compiled by Snakehead, is linked in (backend/vm/build.py).
//
// A request is numbers and an answer is numbers: the compiler follows no pointer of the VM's, so that it could run on another
// thread (docs/design/mir-thread.md). The lock of the code cache is held only while the answer is put in place.

// The image as the file had it; the compiler's number for it
extern "C" [[gnu::weak]] long snkmir_open(const unsigned char* bytes, std::size_t size);
// Code for the loop at `head` of a function: how many numbers are in `out` (0: not taken; why, in `said`)
extern "C" [[gnu::weak]] long snkmir_loop(long image, const char* name, std::size_t length, long head, const std::int64_t* held, std::size_t nregs, long fail,
                                          long every, long regs, long lose, long fields, std::int64_t* out, std::size_t room, char* said, std::size_t said_room);

constexpr std::size_t mir_room = std::size_t{1} << 20;
constexpr std::int64_t mir_fails = 200;   // the guards of a loop's code that may fail before it is given up
constexpr int mir_tries = 3;              // how often a loop is compiled, each time for what it holds then
struct Mir {
    std::uint32_t after = 0;   // the rounds of a loop in the baseline's code; 0: off
    long fail = -1, every = 1, regs = 99, lose = 0;
    bool stats = false, why = false;
    std::uint64_t loops = 0, refused = 0, dropped = 0, guards = 0, bytes = 0, ns = 0, first = 0, opened = 0;
    std::int64_t count = 0;    // the guards met, in a test that lets some fail
    std::vector<std::pair<const Image*, long>> images;
} mir;

std::uint64_t mir_now()
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return static_cast<std::uint64_t>(t.tv_sec) * 1000000000u + static_cast<std::uint64_t>(t.tv_nsec);
}

// What the code names (unit.py, PLACES)
const void* mir_place(std::int64_t which, Loop* loop)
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
    default: return &mir.count;
    }
}

long mir_image(const Image* im)
{
    for (const auto& [i, number] : mir.images)
        if (i == im)
            return number;
    const std::uint64_t t0 = mir_now();
    const long number = im->bytes == nullptr ? -1 : snkmir_open(im->bytes, im->nbytes);
    mir.opened += mir_now() - t0;
    mir.images.emplace_back(im, number);
    if (mir.why && number < 0)
        snakehead::write_line(snakehead::Stream::err, "mir: an image that the compiler cannot read");
    return number;
}

// Where the fields of an object start, if that is the same for all but exceptions (whose classes the compiler knows by their bases);
// 0: it is not (a host's class)
long mir_fields()
{
    const std::size_t plain = align8(sizeof(VObj));
    for (const auto& [name, c] : linker.classes)
        if (!c->exception && c->field_offset != plain)
            return 0;
    return static_cast<long>(plain);
}

const void* optimise(Word* R, Frame*, MirLoop* loop)
{
    if (loop->code != nullptr) {   // it left by guards too often
        loop->code = nullptr;
        mir.dropped++;
        loop->asked = ++loop->tries >= mir_tries;
        const std::lock_guard<std::mutex> held(cache_lock);
        give_back(loop->at, loop->size);
        loop->size = 0;
        loop->left = loop->asked ? INT64_MAX : mir.after;
        return nullptr;
    }
    loop->left = INT64_MAX;
    if (loop->asked)
        return nullptr;
    loop->asked = true;
    const Func* const fn = loop->fn;
    const long image = mir_image(fn->image);
    if (image < 0)
        return nullptr;
    static std::unique_ptr<std::int64_t[]> out(new std::int64_t[mir_room]);   // (not cleared: its pages cost nothing until they are used)
    static_assert(sizeof(Word) == 8);
    char said[200] = "";
    const std::uint64_t t0 = mir_now();
    const long n = snkmir_loop(image, fn->name.data(), fn->name.size(), loop->pc, reinterpret_cast<const std::int64_t*>(R), fn->nregs, mir.fail, mir.every, mir.regs,
                               mir.lose, mir_fields(), out.get(), mir_room, said, sizeof said);
    if (mir.why)
        snakehead::write_line(snakehead::Stream::err, "mir: " + std::string(fn->name) + " at " + std::to_string(loop->pc) + (n > 0 ? ": compiled" : std::string(": ") + said));
    if (n <= 0) {
        mir.refused++;
        return nullptr;
    }
    const std::size_t places = static_cast<std::size_t>(out[1]), from = 2 + 2 * places, size = static_cast<std::size_t>(n) - from;
    std::vector<unsigned char> b(size);
    for (std::size_t i = 0; i < size; i++)
        b[i] = static_cast<unsigned char>(out[from + i]);
    for (std::size_t i = 0; i < places; i++) {
        const auto to = reinterpret_cast<std::uint64_t>(mir_place(out[3 + 2 * i], loop));
        std::memcpy(&b[static_cast<std::size_t>(out[2 + 2 * i])], &to, 8);
    }
    {
        const std::lock_guard<std::mutex> held(cache_lock);
        const std::size_t start = room(size);
        if (start + size > cache.size || !put(start, b.data(), size))
            return nullptr;
        taken(start, size);
        loop->at = static_cast<std::uint32_t>(start);
        loop->size = static_cast<std::uint32_t>(size);
    }
    const std::uint64_t ns = mir_now() - t0;
    if (mir.loops++ == 0)
        mir.first = ns;
    mir.ns += ns;
    mir.bytes += size;
    mir.guards += static_cast<std::uint64_t>(out[0]);
    loop->fails = mir_fails;
    loop->asked = false;
    loop->code = cache.base + loop->at;
    loop->left = -1;
    return loop->code;
}

void print_mir_stats()
{
    snakehead::write_line(snakehead::Stream::err, "mir: " + std::to_string(mir.loops) + " loops compiled, " + std::to_string(mir.refused) + " refused, " + std::to_string(mir.dropped)
                          + " dropped, " + std::to_string(mir.guards) + " guards, " + std::to_string(mir.bytes) + " bytes, " + std::to_string(mir.ns / 1000) + " us, the first "
                          + std::to_string(mir.first / 1000) + ", reading images " + std::to_string(mir.opened / 1000));
}

// SNAKEHEAD_VM_MIR: the rounds of a loop in the baseline's code before it is compiled, then any of ,stats ,why (each loop, and why it is
// not taken) and for tests ,fail=K (that guard; -2: all) ,every=N ,regs=N ,lose (a register is not written back)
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
    mir.lose = std::strstr(v, "lose") != nullptr ? 1 : 0;
    mir.regs = number("regs=", 99);
    mir.fail = number("fail=", -1);
    mir.every = static_cast<long>(std::bit_ceil(static_cast<std::uint32_t>(std::max(1l, number("every=", 1)))));
}
