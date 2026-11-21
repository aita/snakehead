// pyrt core: sites, faults, recovery points, objects, user exceptions.
//
// Step 0 version (hand-written, see ../../../README.md): no collector yet.
// Objects are allocated through a counting allocator and never freed, which
// is enough to measure allocation per frame; the collector of the
// specification (section 5) replaces it in step 2.
#pragma once

#include <csetjmp>
#include <cstddef>
#include <cstdint>
#include <new>
#include <utility>
#if defined(_MSC_VER) && !defined(__clang__)
#include <intrin.h>
#endif

namespace py {

// -- sites and faults ------------------------------------------------------------------

// Where a fault can happen in the Python source. Generated code passes a pointer
// to a constant, so a check costs no strings at the call.
struct Site {
    const char* file;
    int line;
    int column;
};

enum class FaultKind : std::uint8_t {
    IndexError,
    KeyError,
    ZeroDivisionError,
    OverflowError,
    AssertionError,
    RecursionError,
    MemoryError,
};

#if defined(_MSC_VER) && !defined(__clang__)
#define PYRT_COLD __declspec(noinline)
#define PYRT_NOINLINE __declspec(noinline)
#else
#define PYRT_COLD [[gnu::cold]] [[gnu::noinline]]
#define PYRT_NOINLINE [[gnu::noinline]]
#endif

[[noreturn]] PYRT_COLD void fault(FaultKind kind, const char* message, const Site* site);
[[noreturn]] PYRT_COLD void fault_index(std::int64_t index, std::int64_t length, const Site* site);
[[noreturn]] PYRT_COLD void fault_overflow(const Site* site);
[[noreturn]] PYRT_COLD void fault_zero_division(const Site* site);
// The type name of the fault being unwound ("IndexError").
const char* fault_name();
// Continue a fault that a cleanup region has finished cleaning up after.
[[noreturn]] void refault();

// The checks generated code writes. SNAKEHEAD_NO_CHECKS removes them (step 0 measures
// their cost; a real build never sets it).
inline void check_index(std::int64_t i, std::int64_t length, const Site* site)
{
#ifndef SNAKEHEAD_NO_CHECKS
    if (static_cast<std::uint64_t>(i) >= static_cast<std::uint64_t>(length)) [[unlikely]]
        fault_index(i, length, site);
#endif
}

// xs[i] with Python's negative indexes: the index to use, or a fault.
inline std::int64_t index(std::int64_t i, std::int64_t length, const Site* site)
{
    if (i < 0)
        i += length;
    check_index(i, length, site);
    return i;
}

inline std::int64_t sub(std::int64_t a, std::int64_t b, const Site* site)
{
#ifdef SNAKEHEAD_NO_CHECKS
    return static_cast<std::int64_t>(static_cast<std::uint64_t>(a) - static_cast<std::uint64_t>(b));
#elif defined(__clang__) || defined(__GNUC__)
    std::int64_t r;
    if (__builtin_sub_overflow(a, b, &r)) [[unlikely]]
        fault_overflow(site);
    return r;
#else
    const auto r = static_cast<std::int64_t>(static_cast<std::uint64_t>(a) - static_cast<std::uint64_t>(b));
    if (((a ^ b) & (a ^ r)) < 0) [[unlikely]]
        fault_overflow(site);
    return r;
#endif
}

inline std::int64_t mul(std::int64_t a, std::int64_t b, const Site* site)
{
#ifdef SNAKEHEAD_NO_CHECKS
    return static_cast<std::int64_t>(static_cast<std::uint64_t>(a) * static_cast<std::uint64_t>(b));
#elif defined(__clang__) || defined(__GNUC__)
    std::int64_t r;
    if (__builtin_mul_overflow(a, b, &r)) [[unlikely]]
        fault_overflow(site);
    return r;
#else
    std::int64_t hi;
    const std::int64_t lo = _mul128(a, b, &hi);
    if (hi != (lo >> 63)) [[unlikely]]
        fault_overflow(site);
    return lo;
#endif
}

inline std::int64_t add(std::int64_t a, std::int64_t b, const Site* site)
{
#ifdef SNAKEHEAD_NO_CHECKS
    return static_cast<std::int64_t>(static_cast<std::uint64_t>(a) + static_cast<std::uint64_t>(b));
#elif defined(__clang__) || defined(__GNUC__)
    std::int64_t r;
    if (__builtin_add_overflow(a, b, &r)) [[unlikely]]
        fault_overflow(site);
    return r;
#else
    const auto r = static_cast<std::int64_t>(static_cast<std::uint64_t>(a) + static_cast<std::uint64_t>(b));
    if (((a ^ r) & (b ^ r)) < 0) [[unlikely]]   // both operands differ in sign from the result
        fault_overflow(site);
    return r;
#endif
}

// -- recovery points -------------------------------------------------------------------

// A record on the runtime's recovery stack. A fault jumps to the innermost one:
// a cleanup record runs its `finally` or `__exit__` and calls refault(); a host
// entry record returns "faulted" to the host.
struct Recovery {
    std::jmp_buf jump;
    Recovery* outer = nullptr;
    bool host_entry = false;
};

struct FaultInfo {
    FaultKind kind = FaultKind::IndexError;
    const char* message = nullptr;
    const Site* site = nullptr;
    char text[160] = {};     // the formatted message ("list index out of range")
};

struct Context {
    Recovery* recovery = nullptr;   // innermost record
    int depth = 0;                  // script depth: 0 at the host's top-level loop
    void* raised = nullptr;         // the pending user exception (an Exception*)
    FaultInfo fault;                // the fault being unwound
    std::uint64_t allocations = 0;  // counting allocator
    std::uint64_t allocated_bytes = 0;
};

Context& ctx();

inline void push_recovery(Recovery* r)
{
    Context& c = ctx();
    r->outer = c.recovery;
    c.recovery = r;
}

inline void pop_recovery(Recovery* r)
{
    ctx().recovery = r->outer;
}

// -- objects -----------------------------------------------------------------------------

struct Object;

// One per heap type: what the collector (and later a VM) needs to know about it.
struct Descriptor {
    const char* name;
    const Descriptor* base;
    std::size_t size;
};

struct Object {
    const Descriptor* type;
};

void* allocate(std::size_t bytes);

// `new T(args...)` on the script heap.
template <class T, class... Args>
T* make(Args&&... args)
{
    void* p = allocate(sizeof(T));
    T* o = ::new (p) T(std::forward<Args>(args)...);
    o->type = &T::descriptor;
    return o;
}

inline bool is_instance(const Object* o, const Descriptor* d)
{
    for (const Descriptor* t = o->type; t != nullptr; t = t->base)
        if (t == d)
            return true;
    return false;
}

// A pointer field of a heap object. Its assignment is where the collector's write
// barrier goes (empty in step 0, which has no collector).
template <class T>
class member {
public:
    member() = default;
    member(T* p) : p_(p) {}
    member& operator=(T* p)
    {
        p_ = p;   // barrier: shade p while marking
        return *this;
    }
    T* operator->() const { return p_; }
    T& operator*() const { return *p_; }
    operator T*() const { return p_; }

private:
    T* p_ = nullptr;
};

// -- user exceptions ---------------------------------------------------------------------

struct BaseException : Object {
    static const Descriptor descriptor;
};

struct Exception : BaseException {
    static const Descriptor descriptor;
};

inline void raise(BaseException* e)
{
    ctx().raised = e;
}

inline bool raised()
{
    return ctx().raised != nullptr;
}

template <class T>
bool raised_is()
{
    auto* e = static_cast<Object*>(ctx().raised);
    return e != nullptr && is_instance(e, &T::descriptor);
}

template <class T>
T* raised_as()
{
    return static_cast<T*>(static_cast<Object*>(ctx().raised));
}

inline void clear_raised()
{
    ctx().raised = nullptr;
}

// What an uncaught user exception does at the top of a program: print it as
// CPython does (its type on the last line of stderr) and exit with status 1.
[[noreturn]] void uncaught(const char* where);

// The entry of a stand-alone program: runs `body` at depth 0 with a host-entry
// recovery point, so a fault or an uncaught exception ends the program the way
// an uncaught exception ends a CPython program.
int run_main(void (*body)(), int argc, char** argv);

}  // namespace py
