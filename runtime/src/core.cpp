// pyrt core: the context, the counting allocator, faults and recovery.
#include "pyrt/core.hpp"

#include <cstdio>
#include <cstdlib>

#include "pyrt/str.hpp"

namespace py {

const Descriptor BaseException::descriptor{"BaseException", nullptr, sizeof(BaseException)};
const Descriptor Exception::descriptor{"Exception", &BaseException::descriptor, sizeof(Exception)};

Context& ctx()
{
    static Context context;
    return context;
}

void* allocate(std::size_t bytes)
{
    Context& c = ctx();
    c.allocations += 1;
    c.allocated_bytes += bytes;
    void* p = std::malloc(bytes);
    if (p == nullptr)
        fault(FaultKind::MemoryError, "out of memory", nullptr);
    return p;
}

static const char* kind_name(FaultKind kind)
{
    switch (kind) {
    case FaultKind::IndexError: return "IndexError";
    case FaultKind::KeyError: return "KeyError";
    case FaultKind::ZeroDivisionError: return "ZeroDivisionError";
    case FaultKind::OverflowError: return "OverflowError";
    case FaultKind::AssertionError: return "AssertionError";
    case FaultKind::RecursionError: return "RecursionError";
    case FaultKind::MemoryError: return "MemoryError";
    }
    return "Fault";
}

// Jump to the innermost recovery record, popping it first.
[[noreturn]] static void unwind()
{
    Context& c = ctx();
    Recovery* r = c.recovery;
    if (r == nullptr) {
        // No recovery point at all: report and exit, as an uncaught exception would.
        std::fprintf(stderr, "Traceback (most recent call last):\n");
        if (c.fault.site != nullptr)
            std::fprintf(stderr, "  File \"%s\", line %d\n", c.fault.site->file, c.fault.site->line);
        std::fprintf(stderr, "%s: %s\n", kind_name(c.fault.kind), c.fault.text);
        std::exit(1);
    }
    c.recovery = r->outer;
    std::longjmp(r->jump, 1);
}

void fault(FaultKind kind, const char* message, const Site* site)
{
    Context& c = ctx();
    c.fault.kind = kind;
    c.fault.message = message;
    c.fault.site = site;
    std::snprintf(c.fault.text, sizeof c.fault.text, "%s", message);
    unwind();
}

void fault_index(std::int64_t, std::int64_t, const Site* site)
{
    // The values could go into the message; CPython's own message has none.
    fault(FaultKind::IndexError, "list index out of range", site);
}

void fault_overflow(const Site* site)
{
    fault(FaultKind::OverflowError, "integer overflow", site);
}

void fault_zero_division(const Site* site)
{
    fault(FaultKind::ZeroDivisionError, "division by zero", site);
}

void refault()
{
    unwind();
}

const char* fault_name()
{
    return kind_name(ctx().fault.kind);
}

void uncaught(const char* where)
{
    auto* e = static_cast<Object*>(ctx().raised);
    std::fprintf(stderr, "Traceback (most recent call last):\n  in %s\n%s\n", where,
                 e != nullptr ? e->type->name : "Exception");
    std::exit(1);
}

static int saved_argc;
static char** saved_argv;

void init_argv(int argc, char** argv);

int run_main(void (*body)(), int argc, char** argv)
{
    saved_argc = argc;
    saved_argv = argv;
    init_argv(argc, argv);
    Recovery entry;
    entry.host_entry = true;
    if (setjmp(entry.jump) != 0) {
        Context& c = ctx();
        std::fflush(stdout);
        std::fprintf(stderr, "Traceback (most recent call last):\n");
        if (c.fault.site != nullptr)
            std::fprintf(stderr, "  File \"%s\", line %d\n", c.fault.site->file, c.fault.site->line);
        std::fprintf(stderr, "%s: %s\n", kind_name(c.fault.kind), c.fault.text);
        return 1;
    }
    push_recovery(&entry);
    ctx().depth = 1;
    body();
    ctx().depth = 0;
    pop_recovery(&entry);
    if (raised()) {
        std::fflush(stdout);
        uncaught("main");
    }
    return 0;
}

}  // namespace py
