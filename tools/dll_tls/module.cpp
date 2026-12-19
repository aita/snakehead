// SPDX-License-Identifier: MIT
// The DLL of the prototype (layout.hpp): a compiled module built for development. It holds no
// thread_local of its own; it reaches the executable's through the TEB (8.1 (a)) or through an
// exported accessor (8.1 (b)).
#include <intrin.h>

#include "layout.hpp"

namespace {
// Copied once from the executable's TlsLayout when the DLL is loaded.
std::uint32_t g_index;
std::uint32_t g_context_offset;
std::uint32_t g_current_offset;
Context* (*g_context_of_thread)();

// 8.1 (a): the steps the compiler emits for the executable's own implicit TLS access, with the
// executable's index and offsets: TEB.ThreadLocalStoragePointer (gs:[0x58] on x64), indexed by
// the module's TLS index, plus the variable's offset in that module's block.
inline char* exe_tls_block()
{
    char** slots = reinterpret_cast<char**>(__readgsqword(0x58));
    return slots[g_index];
}
inline Context& context()
{
    return *reinterpret_cast<Context*>(exe_tls_block() + g_context_offset);
}
inline Heap*& current()
{
    return *reinterpret_cast<Heap**>(exe_tls_block() + g_current_offset);
}

std::int64_t read_depth() { return context().depth; }
void write_depth(std::int64_t v) { context().depth = v; }
Heap* read_current() { return current(); }

// The measured pattern, as host.cpp's native copy: a guarded call per iteration.
PROTO_NOINLINE std::int64_t work_teb(std::int64_t i)
{
    Context& c = context();
    if (++c.depth > c.limit) [[unlikely]]
        return -1;
    std::int64_t r = i ^ (i >> 3);
    --context().depth;
    return r;
}
std::int64_t guard_loop_teb(std::int64_t n)
{
    std::int64_t s = 0;
    for (std::int64_t i = 0; i < n; ++i)
        s += work_teb(i);
    return s;
}

// The same with the block's address taken once per function, as generated code would hold it:
// __readgsqword is not merged by the compiler (it is volatile), where the executable's own two
// accesses to one thread_local are.
PROTO_NOINLINE std::int64_t work_teb_once(std::int64_t i)
{
    Context& c = context();
    if (++c.depth > c.limit) [[unlikely]]
        return -1;
    std::int64_t r = i ^ (i >> 3);
    --c.depth;
    return r;
}
std::int64_t guard_loop_teb_once(std::int64_t n)
{
    std::int64_t s = 0;
    for (std::int64_t i = 0; i < n; ++i)
        s += work_teb_once(i);
    return s;
}

PROTO_NOINLINE std::int64_t work_call(std::int64_t i)
{
    Context& c = *g_context_of_thread();
    if (++c.depth > c.limit) [[unlikely]]
        return -1;
    std::int64_t r = i ^ (i >> 3);
    --g_context_of_thread()->depth;
    return r;
}
std::int64_t guard_loop_call(std::int64_t n)
{
    std::int64_t s = 0;
    for (std::int64_t i = 0; i < n; ++i)
        s += work_call(i);
    return s;
}

const ModuleApi api = { read_depth, write_depth, read_current, guard_loop_teb, guard_loop_teb_once,
                        guard_loop_call };
}  // namespace

extern "C" __declspec(dllexport) const ModuleApi* proto_module_init(const TlsLayout* l)
{
    g_index = l->tls_index;
    g_context_offset = l->context_offset;
    g_current_offset = l->current_offset;
    g_context_of_thread = l->context_of_thread;
    return &api;
}
