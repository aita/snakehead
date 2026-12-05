// Snakehead runtime, errors: the faults and the raise of a user exception, the recovery jump, what the
// collector reports as faults. (core.cpp's code, moved here; the report of a fault is report.cpp's.)
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/core.hpp"
#endif

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <cctype>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <algorithm>
#include <bit>
#include <cstring>
#include <map>
#include <string>
#include <unordered_set>
#include <vector>
#if defined(__EMSCRIPTEN__)
#include <emscripten.h>
#elif defined(__linux__)
#include <dlfcn.h>
#include <execinfo.h>
#include <unistd.h>
#endif
#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <dbghelp.h>
#include <malloc.h>
#endif
#endif

#include "fault_state.hpp"

#if defined(_MSC_VER) && !defined(__clang__)
#define SNAKEHEAD_RETURN_ADDRESS() _ReturnAddress()
#elif defined(__EMSCRIPTEN__)
// WebAssembly has no addressable return address (Emscripten emulates one only
// with -sUSE_OFFSET_CONVERTER, which is large); the location is taken from the
// JavaScript stack instead (wasm_location).
#define SNAKEHEAD_RETURN_ADDRESS() nullptr
#else
#define SNAKEHEAD_RETURN_ADDRESS() __builtin_return_address(0)
#endif

namespace snakehead {

// Fault messages made at the fault, of any length (CPython's KeyError shows the whole key):
// the fault's, the one it replaced in a cleanup (its context), one being staged by
// fault_built, and one a host function reported. Globals, so no longjmp skips them; one set per
// thread, since a job's thread faults on its own (jobs.hpp).
// (context_text, the one it replaced, is fault_state.hpp's: the report reads it.)
namespace {

thread_local std::string fault_text;
thread_local std::string staged_text;
thread_local std::string host_text;

}  // namespace

thread_local std::string context_text;

void object_layout_fatal()
{
    std::fputs("fatal: an object's Object part is not where make() wrote its type\n", stderr);
    std::abort();
}

void finalizer_misuse(const char* what)
{
    std::fflush(stdout);
    std::fprintf(stderr, "fatal: a finalizer %s: it may only free what its object owns outside the heap\n", what);
    std::abort();
}

void gc_failed(snakehead::gc::Status status)
{
    switch (status) {
    case snakehead::gc::Status::out_of_memory:
        fault(FaultKind::MemoryError, "out of memory");
    case snakehead::gc::Status::in_finalizer:
        finalizer_misuse("allocates");
    case snakehead::gc::Status::bad_layout:
        std::fputs("fatal: an object's Object part is not where the collector expects it\n", stderr);
        std::abort();
    case snakehead::gc::Status::mark_missed:
        std::fputs("fatal: the incremental mark missed an object a stop-the-world mark reaches\n", stderr);
        std::abort();
    case snakehead::gc::Status::cross_heap:
        std::fputs("fatal: an object refers to an object of another heap\n", stderr);
        std::abort();
    case snakehead::gc::Status::ok:
    case snakehead::gc::Status::not_idle:
        break;
    }
    std::fprintf(stderr, "fatal: the collector failed: %s\n", snakehead::gc::status_text(status));
    std::abort();
}

const char* kind_name(FaultKind kind)
{
    switch (kind) {
    case FaultKind::IndexError: return "IndexError";
    case FaultKind::KeyError: return "KeyError";
    case FaultKind::ZeroDivisionError: return "ZeroDivisionError";
    case FaultKind::OverflowError: return "OverflowError";
    case FaultKind::AssertionError: return "AssertionError";
    case FaultKind::RecursionError: return "RecursionError";
    case FaultKind::MemoryError: return "MemoryError";
    case FaultKind::ValueError: return "ValueError";
    case FaultKind::RuntimeError: return "RuntimeError";
    case FaultKind::TypeError: return "TypeError";
    case FaultKind::AttributeError: return "AttributeError";
    case FaultKind::NotImplementedError: return "NotImplementedError";
    case FaultKind::NameError: return "NameError";
    case FaultKind::UnicodeDecodeError: return "UnicodeDecodeError";
    case FaultKind::UnicodeEncodeError: return "UnicodeEncodeError";
    case FaultKind::Uncaught: return "Exception";
    }
    return "Fault";
}

const char* fault_name()
{
    const Context& c = ctx();
    return c.fault.kind == FaultKind::Uncaught ? c.fault.message : kind_name(c.fault.kind);
}

namespace detail {

void host_allocated()
{
    std::fflush(stdout);
    std::fputs("fatal: a host function allocated on the script heap but its stub does not mark it "
               "@allocates (realtime code may call it)\n",
               stderr);
    std::abort();
}

}  // namespace detail

bool entry_uncaught()
{
    Context& c = ctx();
    BaseException* e = c.raised;
    if (e == nullptr)
        return false;
    c.raised = nullptr;
    c.fault.kind = FaultKind::Uncaught;
    c.fault.message = descriptor_of(e)->name;
#if defined(__EMSCRIPTEN__)
    c.fault.address = nullptr;
    wasm_file = e->raised_in;   // where it was first raised, for fault_report
    wasm_offset = e->raised_offset;
#else
    c.fault.address = e->raised_at;
#endif
    return true;
}

namespace {

// Jump to the innermost recovery record, popping it.
[[noreturn]] void unwind()
{
    Context& c = ctx();
    snakehead::gc::set_constructing(nullptr);   // a constructor the fault left (make restores it only on return)
    Recovery* r = c.recovery;
    if (r == nullptr) {   // no recovery point at all (not under run_main): report and exit
        const std::string report = fault_report_text();
        std::fflush(stdout);
        std::fputs(report.c_str(), stderr);
        std::exit(1);
    }
    if (r->host_calls != c.host_calls) {
        // the jump would skip the frames of a host function under way (specification 4.3)
        const std::string report = fault_report_text();
        std::fflush(stdout);
        std::fputs("fatal: a fault crossed a host function: a host function that calls script code "
                   "must be marked @reenters (and push its own host entry), and host code must not fault\n",
                   stderr);
        std::fputs(report.c_str(), stderr);
        std::abort();
    }
    c.recovery = r->outer;
    c.depth = r->depth;
    snakehead::gc::set_unrooted_frames(r->script_depth);
    c.raised = nullptr;   // a fault replaces a pending user exception (specification 4.3)
    std::longjmp(r->jump, 1);
}

// copy: the message is in a buffer of its caller's, copied into the fault's own.
[[noreturn]] void fault_at(FaultKind kind, const char* message, void* address, bool copy = false)
{
    Context& c = ctx();
#if defined(SNAKEHEAD_DEBUG)
    if (snakehead::gc::in_finalizer())
        finalizer_misuse("faults");
#endif
    if (c.fault.pending) {
        // a fault in a cleanup on the way out of another: that one becomes the context
        c.fault.has_context = true;
        c.fault.context_kind = c.fault.kind;
        c.fault.context_address = c.fault.address;
        context_text = c.fault.message;   // it may be fault_text: copied before that changes
#if defined(__EMSCRIPTEN__)
        context_wasm_file = wasm_file;
        context_wasm_offset = wasm_offset;
#endif
    } else {
        c.fault.has_context = false;
    }
    c.fault.pending = true;
    c.fault.kind = kind;
    if (copy) {
        fault_text = message;
        message = fault_text.c_str();
    }
    c.fault.message = message;
    c.fault.address = address;
#if defined(__EMSCRIPTEN__)
    wasm_location();
    wasm_all_frames = false;
#endif
    unwind();
}

}  // namespace

void raise(BaseException* e)
{
    ctx().raised = e;
    if (e->raised_at != nullptr)
        return;   // raised again (a bare raise, or after a finally): CPython's frame stays the first
#if defined(__EMSCRIPTEN__)
    e->raised_at = e;   // marked as located
    // wasm_file and wasm_offset hold a fault's location, which a cleanup on its way out (a
    // finally, a generator's close()) may raise during: kept as they were
    std::string fault_file = std::move(wasm_file), fault_offset = std::move(wasm_offset);
    wasm_location();
    std::snprintf(e->raised_in, sizeof e->raised_in, "%s", wasm_file.c_str());
    std::snprintf(e->raised_offset, sizeof e->raised_offset, "%s", wasm_offset.c_str());
    wasm_file = std::move(fault_file);
    wasm_offset = std::move(fault_offset);
#else
    e->raised_at = SNAKEHEAD_RETURN_ADDRESS();
#endif
}

void fault(FaultKind kind, const char* message)
{
    fault_at(kind, message, SNAKEHEAD_RETURN_ADDRESS());
}

void fault_message(FaultKind kind, const char* text, std::size_t size)
{
    // staged first: fault_text may still hold the message of a fault this one replaces
    staged_text.assign(text, size);
    fault_at(kind, staged_text.c_str(), SNAKEHEAD_RETURN_ADDRESS(), true);
}

void fault_stage(const char* text, std::size_t size)
{
    staged_text.assign(text, size);
}

void fault_staged(FaultKind kind)
{
    fault_at(kind, staged_text.c_str(), SNAKEHEAD_RETURN_ADDRESS(), true);
}

void fault_from_host()
{
    Context& c = ctx();
    c.host_fault = false;
    staged_text = host_text;
    fault_at(c.host_fault_kind, staged_text.c_str(), SNAKEHEAD_RETURN_ADDRESS(), true);
}

void fault_index(std::int64_t, std::int64_t)
{
    // The index and length could go into the message; CPython's own has neither.
    fault_at(FaultKind::IndexError, "list index out of range", SNAKEHEAD_RETURN_ADDRESS());
}

void fault_store_index(std::int64_t, std::int64_t)
{
    fault_at(FaultKind::IndexError, "list assignment index out of range", SNAKEHEAD_RETURN_ADDRESS());
}

// located at the caller (narrowed_as and attr_as are inlined into the generated function)
void detail::narrowed_fault(const Object* o, const Descriptor* to, const char* attr)
{
    (void)to;
    if (attr == nullptr)
        fault_at(FaultKind::TypeError, "a field narrowed by isinstance() holds another type where it is read",
                 SNAKEHEAD_RETURN_ADDRESS());
    {   // destroyed before the fault's longjmp, which skips no destructor (4.3)
        std::string message = "'";
        message += type_name(o);
        message += "' object has no attribute '";
        message += attr;
        message += "'";
        staged_text.assign(message);
    }
    fault_at(FaultKind::AttributeError, staged_text.c_str(), SNAKEHEAD_RETURN_ADDRESS(), true);
}

// The return address where the program's own code called the generated method calling
// unset_fault_in_caller: the first frame out from it, inline frames included, that is the
// program's line (program_line), passing the runtime's templates (to_text for repr()) and the
// other generated methods between (object's __str__ for print(x), a dataclass's __repr__ of a
// field). Where the stack cannot be walked, or no frame qualifies, the generated method itself
// (fallback): its class's line.
namespace {
#if defined(_MSC_VER) && !defined(__clang__)
__declspec(noinline)
#else
[[gnu::noinline]]
#endif
void* caller_of_caller(void* fallback)
{
    // [0] here, [1] unset_fault_in_caller, [2] the generated method (with what it is inlined
    // into), [3] ...
    void* frames[16] = {};
#if defined(_WIN32)
    const int n = CaptureStackBackTrace(0, 16, frames, nullptr);
#elif defined(__linux__) && !defined(__EMSCRIPTEN__)
    const int n = backtrace(frames, 16);
#else
    const int n = 0;
#endif
    for (int i = 2; i < n; ++i) {
        std::string file;
        unsigned long line = 0;
        if (cpp_line(frames[i], file, line, program_line))
            return frames[i];
    }
    return fallback;
}
}  // namespace

void detail::unset_fault_in_caller(const Object* o, const char* attr)
{
#if defined(__EMSCRIPTEN__)
    wasm_all_frames = true;   // cleared once fault_at has taken the location
#endif
    void* at = caller_of_caller(SNAKEHEAD_RETURN_ADDRESS());
    past_generated_at = at;
    {   // destroyed before the fault's longjmp, which skips no destructor (4.3)
        std::string message = "'";
        message += type_name(o);
        message += "' object has no attribute '";
        message += attr;
        message += "'";
        staged_text.assign(message);
    }
    fault_at(FaultKind::AttributeError, staged_text.c_str(), at, true);
}

void fault_slice_size(std::int64_t given, std::int64_t positions)
{
    char text[120];
    const int n = std::snprintf(text, sizeof text, "attempt to assign sequence of size %lld to extended slice of size %lld",
                                static_cast<long long>(given), static_cast<long long>(positions));
    staged_text.assign(text, static_cast<std::size_t>(n));
    fault_at(FaultKind::ValueError, staged_text.c_str(), SNAKEHEAD_RETURN_ADDRESS(), true);
}

void fault_overflow()
{
    fault_at(FaultKind::OverflowError, "integer overflow", SNAKEHEAD_RETURN_ADDRESS());
}

void fault_zero_division()
{
    fault_at(FaultKind::ZeroDivisionError, "division by zero", SNAKEHEAD_RETURN_ADDRESS());
}

void fault_float_division()
{
    fault_at(FaultKind::ZeroDivisionError, "division by zero", SNAKEHEAD_RETURN_ADDRESS());
}

void fault_recursion()
{
    fault_at(FaultKind::RecursionError, "maximum recursion depth exceeded", SNAKEHEAD_RETURN_ADDRESS());
}

void refault()
{
    unwind();
}

}  // namespace snakehead

// The host's C API (snakehead/host.h).
extern "C" void snakehead_host_fault(const char* kind, const char* text, std::size_t size)
{
    snakehead::Context& c = snakehead::ctx();
    c.host_fault_kind = snakehead::FaultKind::RuntimeError;
    for (int k = 0; k <= static_cast<int>(snakehead::FaultKind::UnicodeEncodeError); k++)
        if (std::strcmp(snakehead::kind_name(static_cast<snakehead::FaultKind>(k)), kind) == 0)
            c.host_fault_kind = static_cast<snakehead::FaultKind>(k);
    snakehead::host_text.assign(text, size);
    c.host_fault = true;
}
