// SPDX-License-Identifier: MIT
// Prototype of docs/design/vm-modules.md 8.1 (a): a DLL that holds no runtime reads the
// executable's thread_local variables through the TEB, as the executable's own code does.
// Shared by host.cpp (the executable) and module.cpp (the DLL).
#pragma once
#include <cstdint>

// Stand-ins for the runtime's two per-thread variables (errors.hpp's snakehead::context and
// gc.hpp's snakehead::gc::detail::current): the same shape, an aggregate and a pointer.
struct Context {
    std::int64_t depth;
    void* pending;
    std::int64_t limit;
};
struct Heap {
    std::int64_t allocated;
};

// What the executable gives a DLL when it loads it: its implicit TLS index, the offsets of the
// two variables in its TLS block, and (for 8.1 (b)) accessors it exports as functions.
struct TlsLayout {
    std::uint32_t tls_index;
    std::uint32_t context_offset;
    std::uint32_t current_offset;
    Context* (*context_of_thread)();   // 8.1 (b)
};

// What the DLL exports to the executable.
struct ModuleApi {
    std::int64_t (*read_depth)();
    void (*write_depth)(std::int64_t);
    Heap* (*read_current)();
    std::int64_t (*guard_loop_teb)(std::int64_t n);
    std::int64_t (*guard_loop_teb_once)(std::int64_t n);
    std::int64_t (*guard_loop_call)(std::int64_t n);
};
using ModuleInit = const ModuleApi* (*)(const TlsLayout*);

// The pattern measured: a recursion guard on a function's entry and exit, as generated code
// has around each call (SNAKEHEAD's depth check), around a little work.
#if defined(_MSC_VER)
#define PROTO_NOINLINE __declspec(noinline)
#else
#define PROTO_NOINLINE __attribute__((noinline))
#endif
