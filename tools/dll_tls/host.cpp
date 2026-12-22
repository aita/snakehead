// SPDX-License-Identifier: MIT
// The executable of the prototype (layout.hpp): it owns the two thread_local variables, as the
// runtime does, loads module.dll, gives it the layout of its TLS block, and checks that the DLL
// reads and writes the executable's per-thread state on every thread, those started before the
// DLL was loaded included. Then it times the recursion guard natively, through the TEB from
// the DLL (8.1 (a)) and through an exported accessor (8.1 (b)).
//
//     python tools/dll_tls/run.py      (builds with MSVC and clang, runs both)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <intrin.h>

#include <atomic>
#include <chrono>
#include <cstdio>
#include <thread>
#include <vector>

#include "layout.hpp"

// The CRT's: this module's implicit TLS index, which the loader fills in.
extern "C" unsigned long _tls_index;

Heap the_default_heap = { 0 };
inline constinit thread_local Context context = { 0, nullptr, 1000000 };
inline constinit thread_local Heap* current = &the_default_heap;

namespace {
int failures = 0;
void check(bool ok, const char* what, long long got, long long want)
{
    if (!ok) {
        std::printf("FAIL %s: got %lld, want %lld\n", what, got, want);
        ++failures;
    }
}

char* own_tls_block()
{
    return reinterpret_cast<char**>(__readgsqword(0x58))[_tls_index];
}

PROTO_NOINLINE Context* context_of_thread() { return &context; }

PROTO_NOINLINE std::int64_t work_native(std::int64_t i)
{
    Context& c = context;
    if (++c.depth > c.limit) [[unlikely]]
        return -1;
    std::int64_t r = i ^ (i >> 3);
    --context.depth;
    return r;
}
std::int64_t guard_loop_native(std::int64_t n)
{
    std::int64_t s = 0;
    for (std::int64_t i = 0; i < n; ++i)
        s += work_native(i);
    return s;
}

template <class F>
double best_ns_per_iter(F f, std::int64_t n, std::int64_t& sum)
{
    double best = 1e30;
    for (int round = 0; round < 7; ++round) {
        auto t0 = std::chrono::steady_clock::now();
        sum = f(n);
        auto t1 = std::chrono::steady_clock::now();
        double ns = std::chrono::duration<double, std::nano>(t1 - t0).count() / double(n);
        if (ns < best)
            best = ns;
    }
    return best;
}
}  // namespace

int main(int argc, char** argv)
{
    // A thread started before the DLL is loaded: it checks once the DLL is there.
    std::atomic<const ModuleApi*> loaded{ nullptr };
    std::thread early([&] {
        context.depth = 5;
        while (loaded.load() == nullptr)
            std::this_thread::yield();
        const ModuleApi* api = loaded.load();
        check(api->read_depth() == 5, "early thread: DLL reads the exe's depth", api->read_depth(), 5);
        api->write_depth(6);
        check(context.depth == 6, "early thread: the exe reads the DLL's write", context.depth, 6);
    });

    // The layout of this module's TLS block, the same on every thread.
    char* block = own_tls_block();
    check(block != nullptr, "the exe's TLS block", 0, 1);
    TlsLayout layout = {
        static_cast<std::uint32_t>(_tls_index),
        static_cast<std::uint32_t>(reinterpret_cast<char*>(&context) - block),
        static_cast<std::uint32_t>(reinterpret_cast<char*>(&current) - block),
        context_of_thread,
    };
    std::printf("exe TLS index %u, context at +%u, current at +%u\n", layout.tls_index,
                layout.context_offset, layout.current_offset);

    // The DLL named on the command line, beside the executable.
    if (argc < 2) {
        std::printf("usage: host MODULE.dll\n");
        return 2;
    }
    char path[MAX_PATH];
    DWORD len = GetModuleFileNameA(nullptr, path, MAX_PATH);
    while (len > 0 && path[len - 1] != '\\')
        --len;
    lstrcpynA(path + len, argv[1], MAX_PATH - static_cast<int>(len));
    HMODULE dll = LoadLibraryA(path);
    if (dll == nullptr) {
        std::printf("FAIL LoadLibrary: %lu\n", GetLastError());
        return 1;
    }
    auto init = reinterpret_cast<ModuleInit>(GetProcAddress(dll, "proto_module_init"));
    const ModuleApi* api = init(&layout);

    // The main thread.
    context.depth = 7;
    check(api->read_depth() == 7, "main: DLL reads the exe's depth", api->read_depth(), 7);
    api->write_depth(11);
    check(context.depth == 11, "main: the exe reads the DLL's write", context.depth, 11);
    check(api->read_current() == &the_default_heap, "main: DLL reads the exe's heap pointer",
          reinterpret_cast<long long>(api->read_current()),
          reinterpret_cast<long long>(&the_default_heap));
    context.depth = 0;

    loaded.store(api);
    early.join();

    // Threads started after the DLL is loaded, each with its own values.
    std::vector<std::thread> threads;
    std::vector<Heap> heaps(16);
    for (int t = 0; t < 16; ++t) {
        threads.emplace_back([&, t] {
            for (int k = 0; k < 10000; ++k) {
                std::int64_t v = t * 1000000 + k;
                context.depth = v;
                current = &heaps[t];
                if (api->read_depth() != v)
                    check(false, "thread: DLL reads its own thread's depth", api->read_depth(), v);
                if (api->read_current() != &heaps[t])
                    check(false, "thread: DLL reads its own thread's heap", 0, t);
                api->write_depth(v + 1);
                if (context.depth != v + 1)
                    check(false, "thread: the exe reads the DLL's write", context.depth, v + 1);
            }
            context.depth = 0;
        });
    }
    for (auto& th : threads)
        th.join();
    check(context.depth == 0, "main's depth untouched by other threads", context.depth, 0);

    // Timing: the guard natively, from the DLL through the TEB, and through an accessor.
    const std::int64_t n = 200000000;
    std::int64_t s0 = 0, s1 = 0, s2 = 0, s3 = 0;
    double native = best_ns_per_iter(guard_loop_native, n, s0);
    double teb = best_ns_per_iter(api->guard_loop_teb, n, s1);
    double once = best_ns_per_iter(api->guard_loop_teb_once, n, s3);
    double call = best_ns_per_iter(api->guard_loop_call, n, s2);
    check(s0 == s1 && s0 == s2 && s0 == s3, "the four loops agree", s1, s0);
    std::printf("guarded call, ns/iter (best of 7, n=%lld): native %.3f; DLL: TEB per access %.3f (%+.1f%%), "
                "TEB once per function %.3f (%+.1f%%), accessor %.3f (%+.1f%%)\n",
                static_cast<long long>(n), native, teb, (teb / native - 1) * 100, once,
                (once / native - 1) * 100, call, (call / native - 1) * 100);

    std::printf(failures == 0 ? "ok\n" : "%d failures\n", failures);
    return failures == 0 ? 0 : 1;
}
