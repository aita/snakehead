// SPDX-License-Identifier: MIT
// What the VM calls (runtime/vm/jit/mir.inc): numbers in and out, no object of either heap across. This file, the compiler's C++ and
// a runtime of its own become one object that shows nothing but these functions (build.py). Every call has to be made on one thread, which is not the program's (mir.inc, MirWorker).
#include "mir_lib.hpp"

#include "natives_sig.inc"   // (build.py: natives.sig's text)

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <sys/mman.h>

namespace py = snakehead;
static constexpr const char* snk_file_ = "shim.cpp";
static bool started = false;

// The process ends while the compiler's thread may be at work, so nothing of the compiler's is taken down then. These two are the compiler's alone: build.py hides
// every name but the last functions' here
extern "C" int __cxa_atexit(void (*)(void*), void*, void*) noexcept { return 0; }
extern "C" int atexit(void (*)()) noexcept { return 0; }

// What the files here do before main, in a section that build.py gives another name, so that the program does not do it: a runtime that starts takes a
// range of addresses for its heap, and no run without MIR's JIT has to have room for two. False: there is none for this one (ulimit -v), and nothing is compiled.
extern "C" {
using Starts = void (*)();
[[gnu::weak, gnu::visibility("hidden")]] extern Starts const __start_mir_starts[];
[[gnu::weak, gnu::visibility("hidden")]] extern Starts const __stop_mir_starts[];
}
static bool start_runtime()
{
    static const bool there = [] {
        constexpr std::size_t least = (std::size_t{1} << 30) + (std::size_t{1} << 16);   // (gc/space.inc, reserve_space)
        void* const p = mmap(nullptr, least, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
        if (p == MAP_FAILED)
            return false;
        munmap(p, least);
        for (const Starts* f = __start_mir_starts; f != __stop_mir_starts; ++f)
            (*f)();
        return true;
    }();
    return there;
}

static void start()
{
    if (!started) {
        started = true;
        snk::mir_lib::snk_h_init();
    }
}

// What was asked, one after another, into the file that SNAKEHEAD_VM_MIR_KEEP names: replay.py does it again without the VM. 0: an image,
// 1: a loop, 2: what it gave, and how many ns that took, 3: what the baseline met; then numbers of 64 bits, and before each list how long it is
static std::FILE* kept()
{
    static const char* const name = std::getenv("SNAKEHEAD_VM_MIR_KEEP");
    static std::FILE* const file = name != nullptr ? std::fopen(name, "wb") : nullptr;
    return file;
}
static std::int64_t now()
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return std::int64_t{t.tv_sec} * 1000000000 + t.tv_nsec;
}
static void keep(std::int64_t n) { std::fwrite(&n, 8, 1, kept()); }
template <class T>
static void keep(const T* from, std::size_t n)
{
    keep(static_cast<std::int64_t>(n));
    std::fwrite(from, sizeof(T), n, kept());
}

template <class T>
static void fill(py::list<py::Int>& to, const T* from, std::size_t n)
{
    for (std::size_t i = 0; i < n; i++)
        to.append(py::Int(static_cast<std::int64_t>(from[i])));
}

extern "C" [[gnu::visibility("default")]] long snkmir_open(const unsigned char* bytes, std::size_t size)
{
    long n = -1;
    if (!start_runtime())
        return n;
    if (kept() != nullptr) {
        keep(0);
        keep(bytes, size);
        std::fflush(kept());
    }
    const bool raised = snakehead::guarded_call([&] {
        SNK_DEF("open", 1, void);
        start();
        py::list<py::Int> data, signatures;
        SNK_ROOTS(data, signatures);
        fill(data, bytes, size);
        fill(signatures, natives_sig, sizeof natives_sig);
        const py::Int r = snk::mir_lib::open_image(data, signatures);
        if (!snakehead::raised())
            n = static_cast<long>(r.value());
    });
    return raised ? -1 : n;
}

extern "C" [[gnu::visibility("default")]] long snkmir_loop(long image, const char* name, std::size_t length, long head, const std::int64_t* held, std::size_t nregs,
                                                          long fail, long every, long regs, long lose, long layout, const std::int64_t* seen, std::size_t nseen, std::int64_t* out, std::size_t room, char* said,
                                                          std::size_t said_room)
{
    long n = 0;
    if (kept() != nullptr) {
        keep(1);
        for (const long x : {image, head, fail, every, regs, lose, layout})
            keep(std::int64_t{x});
        keep(name, length);
        keep(held, nregs);
        keep(seen, nseen);
    }
    const std::int64_t began = now();
    const bool raised = snakehead::guarded_call([&] {
        SNK_DEF("loop", 1, void);
        py::list<py::Int> a, b, c, r, why;
        SNK_ROOTS(a, b, c, r, why);
        fill(a, reinterpret_cast<const unsigned char*>(name), length);
        fill(b, held, nregs);
        fill(c, seen, nseen);
        r = snk::mir_lib::compile_loop(py::Int(image), a, py::Int(head), b, py::Int(fail), py::Int(every), py::Int(regs), py::Int(lose), py::Int(layout), c);
        if (snakehead::raised())
            return;
        n = static_cast<long>(r.size().value());
        if (static_cast<std::size_t>(n) > room)
            n = 0;
        for (long i = 0; i < n; i++)
            out[i] = r.unchecked(i).value();
        if (n == 0) {
            why = snk::mir_lib::said();
            if (snakehead::raised())
                return;
            std::size_t k = 0;
            for (; k + 1 < said_room && k < static_cast<std::size_t>(why.size().value()); k++)
                said[k] = static_cast<char>(why.unchecked(static_cast<long>(k)).value());
            said[k] = 0;
        }
    });
    if (kept() != nullptr) {
        for (const std::int64_t x : {std::int64_t{2}, raised ? 0 : std::int64_t{n}, now() - began})
            keep(x);
        std::fflush(kept());
    }
    if (raised) {
        std::strncpy(said, snakehead::fault_name(), said_room - 1);
        return 0;
    }
    return n;
}

extern "C" [[gnu::visibility("default")]] void snkmir_note(long image, const std::int64_t* notes, std::size_t n)
{
    if (kept() != nullptr) {
        keep(3);
        keep(std::int64_t{image});
        keep(notes, n);
    }
    (void)snakehead::guarded_call([&] {
        SNK_DEF("note", 1, void);
        py::list<py::Int> a;
        SNK_ROOTS(a);
        fill(a, notes, n);
        snk::mir_lib::note(py::Int(image), a);
    });
}

// Called once an answer was given. What a unit took is garbage then (some MB, up to 35), and nothing else collects this heap: all of it at once, each
// `tidy_after` bytes, as nobody waits for this thread now. Steps did not keep up: the heap grew to 170 MB, of which 5 were in use
static constexpr std::uint64_t tidy_after = std::uint64_t{24} << 20;
extern "C" [[gnu::visibility("default")]] void snkmir_tidy()
{
    static std::uint64_t before = 0;
    const std::uint64_t allocated = snakehead::gc::allocated_bytes();
    if (allocated - before < tidy_after)
        return;
    before = allocated;
    snakehead::collect();
}
