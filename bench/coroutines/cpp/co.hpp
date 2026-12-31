// SPDX-License-Identifier: MIT
// EXPERIMENT (docs/design/coroutines.md): stackful coroutines on the C++ path, as a host over the runtime
// as it is. Each has a stack of its own from mmap, with a guard page; a switch saves the six callee-saved
// registers of the System V ABI (aarch64: twenty) and the part of the Context that is the stack's.
#pragma once

#include <sys/mman.h>

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

#include "snakehead/gc/conservative.hpp"
#include "snakehead/host.h"
#include "snakehead/snakehead.hpp"

namespace co {

using snakehead::Int;

// *from gets this stack's pointer, and the processor goes on at `to` (by a jump: a `ret` is foretold wrong at each switch, 18 ns the two against 4)
extern "C" void co_switch(void** from, void* to);
#if defined(__x86_64__)
__asm__(R"(
.text
.p2align 4
.weak co_switch
.type co_switch,@function
co_switch:
    pushq %rbp
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movq %rsp, (%rdi)
    movq %rsi, %rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    popq %rbp
    popq %rcx
    jmpq *%rcx
.size co_switch,.-co_switch
)");
#else
#error "x86-64 System V only"
#endif

// What belongs to a stack, of the thread's Context and of the heap's state
struct Of {
    void* sp = nullptr;
    void* shadow = nullptr;
    snakehead::BaseException* handling = nullptr;
    snakehead::Recovery* recovery = nullptr;
    snakehead::RunningLink* running = nullptr;
    std::uint32_t unrooted = 0;
    std::uint32_t repr_level = 0;
    std::uint64_t host_calls = 0;
};

inline std::size_t stack_bytes()
{
    static const std::size_t n = [] {
        const char* e = std::getenv("CO_STACK_KB");
        return static_cast<std::size_t>(e != nullptr ? std::atoi(e) : 256) << 10;
    }();
    return n;
}
struct Pool {
    std::vector<char*> free;
};
inline Pool pool;
inline char* take_stack()
{
    if (!pool.free.empty()) {
        char* const s = pool.free.back();
        pool.free.pop_back();
        return s;
    }
    void* const p = ::mmap(nullptr, stack_bytes(), PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE | MAP_STACK, -1, 0);
    if (p == MAP_FAILED)
        return nullptr;
    ::mprotect(p, 4096, PROT_NONE);
    return static_cast<char*>(p);
}

enum State { fresh, suspended, running, finished };

struct Fiber : snakehead::Object {
    static const snakehead::GcType gc_type;
    static const snakehead::Descriptor descriptor;

    snakehead::fn<Int(Int)> body{};
    char* stack = nullptr;
    State state = fresh;
    bool conservative = false;   // it was suspended beneath frames of the runtime: its stack is scanned word by word
    Of mine, resumer;
    Fiber* outer = nullptr;      // the coroutine that resumed it
    Int passed = 0;
    snakehead::BaseException* error = nullptr;

    void trace_fields(snakehead::Tracer& t) const
    {
        snakehead::trace(t, body);
        snakehead::trace(t, passed);
        t.edge(error);
        t.edge(outer);
#if defined(SNAKEHEAD_GC_CONSERVATIVE)
        if (state == suspended && conservative)   // (the registers of the processor lie on it too)
            snakehead::gc::conservative::mark_range(t, mine.sp, stack + stack_bytes(), &snakehead::detail::Buffer::gc_type);
#endif
        if (state == suspended) {
            t.edge(mine.handling);
            for (auto* f = static_cast<const snakehead::shadow::Frame*>(mine.shadow); f != nullptr; f = f->prev)
                f->trace(f, t);
        } else if (state == running) {   // (its frames are the thread's; those of who resumed it are here)
            t.edge(resumer.handling);
            for (auto* f = static_cast<const snakehead::shadow::Frame*>(resumer.shadow); f != nullptr; f = f->prev)
                f->trace(f, t);
        }
    }
    static void finalize(snakehead::Object* o) noexcept
    {
        auto* const f = static_cast<Fiber*>(o);
        if (f->stack != nullptr)
            pool.free.push_back(f->stack);
        f->stack = nullptr;
    }
};

inline const snakehead::GcType Fiber::gc_type = snakehead::heap_type<Fiber, &Fiber::finalize>(true);   // rescanned at a mark's end
inline const snakehead::Descriptor Fiber::descriptor = snakehead::describe<Fiber>("Fiber", "co");
inline Fiber* current = nullptr;

inline void trace_current(snakehead::Tracer& t, void*) noexcept { t.edge(current); }
inline const bool rooted = (snakehead::add_root_tracer(&trace_current, nullptr), true);

SNAKEHEAD_INLINE void leave(Of& o)
{
    snakehead::Context& c = snakehead::ctx();
    o.shadow = c.shadow_frames;
    o.handling = c.handling;
    o.recovery = c.recovery;
    o.running = c.running;
    o.repr_level = c.repr_level;
    o.host_calls = c.host_calls;
    o.unrooted = snakehead::gc::unrooted_frames();
}
SNAKEHEAD_INLINE void arrive(const Of& o)
{
    snakehead::Context& c = snakehead::ctx();
    c.shadow_frames = o.shadow;
    c.handling = o.handling;
    c.recovery = o.recovery;
    c.running = o.running;
    c.repr_level = o.repr_level;
    c.host_calls = o.host_calls;
    snakehead::gc::set_unrooted_frames(o.unrooted);
}

inline void run_body()
{
    Fiber* const f = current;
    const Int r = f->body(f->passed);
    snakehead::Context& c = snakehead::ctx();
    if (c.raised != nullptr) {   // (to the resumer, with its traceback so far)
        f->error = c.raised;
        c.raised = nullptr;
        f->passed = 0;
    } else {
        f->passed = r;
    }
    f->state = finished;
    void* nowhere = nullptr;
    co_switch(&nowhere, f->resumer.sp);
    __builtin_trap();
}

inline Fiber* start(snakehead::fn<Int(Int)> body)
{
    Fiber* const f = snakehead::make<Fiber>();
    f->body = body;
    f->stack = take_stack();
    if (f->stack == nullptr) {
        const char text[] = "no room for a coroutine's stack";
        snakehead_host_fault("RuntimeError", text, sizeof text - 1);
        return f;
    }
    auto* top = reinterpret_cast<std::uint64_t*>(f->stack + stack_bytes());
    *--top = 0;   // (a stack walk ends here; and the ABI wants the stack 8 past a multiple of 16 at an entry)
    *--top = reinterpret_cast<std::uint64_t>(&run_body);
    for (int i = 0; i < 6; i++)
        *--top = 0;
    f->mine.sp = top;
    return f;
}

SNAKEHEAD_NOINLINE inline Int resume(Fiber* f, Int v)
{
    if (f->state == running || f->state == finished) {
        const char dead[] = "cannot resume dead coroutine", busy[] = "cannot resume running coroutine";
        snakehead_host_fault("ValueError", f->state == finished ? dead : busy, f->state == finished ? sizeof dead - 1 : sizeof busy - 1);
        return 0;
    }
    snakehead::Context& c = snakehead::ctx();
    if (f->state == fresh) {   // as deep in the runtime's eyes as its resumer: a rooted entry's safe points go on
        f->mine.unrooted = c.rooted_depth;
        f->mine.recovery = c.recovery;
        f->mine.host_calls = c.recovery != nullptr ? c.recovery->host_calls : 0;   // (a raise in it is tested for: it is not under the host call `resume`)
    }
    leave(f->resumer);
    const std::uintptr_t low = c.stack_low.load(std::memory_order_relaxed);
    const std::int32_t depth = c.depth_left;   // each its own count; the stack's end is what bounds a coroutine
    f->passed = v;
    f->state = running;
    f->outer = current;
    current = f;
    arrive(f->mine);
    c.stack_low.store(reinterpret_cast<std::uintptr_t>(f->stack) + 4096 + 48 * 1024, std::memory_order_relaxed);
    co_switch(&f->resumer.sp, f->mine.sp);
    c.stack_low.store(low, std::memory_order_relaxed);
    c.depth_left = depth;
    current = f->outer;
    f->outer = nullptr;
    arrive(f->resumer);
    if (f->state == finished) {
        pool.free.push_back(f->stack);
        f->stack = nullptr;
    }
    if (f->error != nullptr) [[unlikely]] {
        snakehead_host_raise(static_cast<void*>(f->error));
        f->error = nullptr;
    }
    return f->passed;
}

SNAKEHEAD_NOINLINE inline Int suspend(Int v)
{
    Fiber* const f = current;
    if (f == nullptr) {
        const char text[] = "attempt to yield from outside a coroutine";
        snakehead_host_fault("RuntimeError", text, sizeof text - 1);
        return 0;
    }
#if defined(SNAKEHEAD_GC_CONSERVATIVE)
    f->conservative = snakehead::gc::unrooted_frames() != snakehead::ctx().rooted_depth;
#endif
    if (snakehead::gc::unrooted_frames() != snakehead::ctx().rooted_depth && !f->conservative) {
        // a frame of the runtime or of a host lies between: what it holds is in no root
        const char text[] = "attempt to yield across a C++ call";
        snakehead_host_fault("RuntimeError", text, sizeof text - 1);
        return 0;
    }
    f->passed = v;
    leave(f->mine);
    f->state = suspended;
    co_switch(&f->mine.sp, f->resumer.sp);
    return f->passed;
}

inline bool done(Fiber* f) noexcept { return f->state == finished; }
inline std::int64_t stacks() noexcept { return static_cast<std::int64_t>(pool.free.size()); }
inline std::int64_t rss_kb() noexcept
{
    long pages = 0, resident = 0;
    if (std::FILE* const m = std::fopen("/proc/self/statm", "r")) {
        if (std::fscanf(m, "%ld %ld", &pages, &resident) != 2)
            resident = 0;
        std::fclose(m);
    }
    return resident * 4;
}

}  // namespace co
