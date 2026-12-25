// SPDX-License-Identifier: MIT
// Snakehead runtime, errors: the exception classes' descriptors, the faults (each makes its exception
// object, then jumps), the returning raises, the recovery jump, fatal errors, and what the collector
// reports as a status. (The report of a fault is report.cpp's.)
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, the interface is already imported
#include "snakehead/os.hpp"
#include "snakehead/core/message.hpp"
#include "snakehead/bytes.hpp"
#include "snakehead/core.hpp"
#include "snakehead/bigint.hpp"
#include "snakehead/any.hpp"
#include "snakehead/list.hpp"
#include "snakehead/modules.hpp"
#include "snakehead/str.hpp"
#if defined(SNAKEHEAD_HOST_TRACE)
#include "snakehead/trace.hpp"
#endif
#endif

#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include <cctype>
#include <cerrno>
#include <climits>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <algorithm>
#include <bit>
#include <cstring>
#include <map>
#if !defined(__EMSCRIPTEN__) && !defined(SNAKEHEAD_MCU)
#include <mutex>
#endif
#include <string>
#include <unordered_set>
#include <variant>
#include <vector>
#if defined(__EMSCRIPTEN__)
#include <emscripten.h>
#elif defined(__linux__)
#include <dlfcn.h>
#include <execinfo.h>
#include <pthread.h>
#include <sys/auxv.h>
#include <sys/resource.h>
#include <sys/syscall.h>
#include <unistd.h>
#elif defined(__APPLE__)
#include <pthread.h>
#endif
#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <dbghelp.h>
#include <malloc.h>
#endif
#endif

// excpt.h (through <windows.h>) defines exception_code as _exception_code; this file's own
// exception_code keeps its name. In the module build the macro comes from the global fragment.
#ifdef exception_code
#undef exception_code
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

#include "message.hpp"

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

// -- the caller's state kept aside (errors.hpp, save_outer) ----------------------------------

namespace {

// The next fault is an int's overflow (fault_overflow), and the fault being unwound is one:
// fault_to_pending leaves it a fault, which no except clause catches (until C9).
thread_local bool next_fault_uncatchable = false;
thread_local bool uncatchable_fault = false;

struct OuterState {
    FaultInfo fault;
    std::string message;   // the fault's message, copied (it may be in fault_text)
    std::string context;   // context_text
    BaseException* raised;
    BaseException* fault_object;
    BaseException* handling;
    std::uint32_t depth;
    bool host_fault;
    BaseException* (*host_fault_make)();
    BaseException* host_raised;
    std::string host_text;
    bool for_job;
    bool uncatchable;
#if defined(__EMSCRIPTEN__)
    std::string file, offset, context_file, context_offset;
#endif
};

// (a vector of the thread's own, outside every frame: a fatal error's jump skips no destructor)
thread_local std::vector<OuterState> outer_states;

// A host function's exception not yet taken, kept aside while a host entry runs (save_host).
struct HostKept {
    BaseException* (*make)();
    BaseException* raised;
    std::string text;
};
thread_local std::vector<HostKept> host_kept;

// The objects whose generated __repr__ is under way (repr_guard), innermost last; its size is
// Context::repr_level.
thread_local std::vector<const void*> repr_running;

// Back to a record's count of reprs under way: those a jump left behind.
void drop_reprs(Context& c, std::uint32_t level)
{
    if (c.repr_level != level) {
        repr_running.resize(level);
        c.repr_level = level;
    }
}

// A text nested too deep for the stack: CPython's error, where it runs out of its own.
[[noreturn]] void fault_repr_depth()
{
    fault(FaultKind::RecursionError, "maximum recursion depth exceeded while getting the repr of an object");
}

}  // namespace

std::int64_t repr_enter(const void* self)
{
    for (const void* p : repr_running)
        if (p == self)
            return -1;
    if (repr_running.size() >= repr_limit || stack_short(ctx())) [[unlikely]]
        fault_repr_depth();
    const auto at = static_cast<std::int64_t>(repr_running.size());
    repr_running.push_back(self);
    ctx().repr_level = static_cast<std::uint32_t>(repr_running.size());
    return at;
}

void repr_leave(std::int64_t at)
{
    // back to the size at the guard's entry (not pop_back: nothing to pop if a jump already cut it)
    if (static_cast<std::size_t>(at) < repr_running.size())
        repr_running.resize(static_cast<std::size_t>(at));
    ctx().repr_level = static_cast<std::uint32_t>(repr_running.size());
}

std::uint32_t detail::save_outer(bool for_job)
{
    Context& c = ctx();
    OuterState& o = outer_states.emplace_back();
    o.fault = c.fault;
    if (c.fault.message != nullptr)
        o.message.assign(c.fault.message, c.fault.message_size);
    o.context = context_text;
    o.raised = c.raised;
    o.fault_object = c.fault_object;
    o.handling = c.handling;
    o.depth = depth_of(c);
    o.host_fault = c.host_fault;
    o.host_fault_make = c.host_fault_make;
    o.host_raised = c.host_raised;
    if (c.host_fault)
        o.host_text = host_text;
    o.for_job = for_job;
    o.uncatchable = uncatchable_fault;
#if defined(__EMSCRIPTEN__)
    o.file = wasm_file;
    o.offset = wasm_offset;
    o.context_file = context_wasm_file;
    o.context_offset = context_wasm_offset;
#endif
    c.fault.pending = false;   // (the faults inside are their own, not in the caller's cleanup)
    c.raised = nullptr;
    c.fault_object = nullptr;
    c.host_fault = false;
    c.host_raised = nullptr;
    if (for_job) {
        c.handling = nullptr;   // (of the caller's heap; a job starts handling nothing)
        set_depth(c, 0);
        // (the reprs under way stay: a job run inline inside a generated __repr__ that prints the
        // same object sees it under way and gives "...", where a thread of its own would not)
    }
    c.outer_level = static_cast<std::uint32_t>(outer_states.size());
    return c.outer_level;
}

std::uint32_t detail::save_host_()
{
    Context& c = ctx();
    host_kept.push_back(HostKept{c.host_fault_make, c.host_raised, host_text});
    clear_host();
    return static_cast<std::uint32_t>(host_kept.size());
}

void detail::restore_host_(std::uint32_t level)
{
    Context& c = ctx();
    host_kept.resize(level);   // (what a fatal error's jump left above this level)
    HostKept& k = host_kept.back();
    c.host_fault = true;
    c.host_fault_make = k.make;
    c.host_raised = k.raised;
    host_text = std::move(k.text);
    host_kept.pop_back();
}

void detail::restore_outer(std::uint32_t level)
{
    Context& c = ctx();
    outer_states.resize(level);   // (what a fatal error's jump left above this level)
    OuterState& o = outer_states.back();
    c.fault = o.fault;
    if (o.fault.message != nullptr) {
        // the message may have been in fault_text, which a fault inside overwrote
        fault_text = o.message;
        c.fault.message = fault_text.c_str();
        c.fault.message_size = fault_text.size();
    }
    context_text = o.context;
    c.raised = o.raised;
    c.fault_object = o.fault_object;
    c.handling = o.handling;
    if (o.for_job)
        set_depth(c, o.depth);
    c.host_fault = o.host_fault;
    c.host_fault_make = o.host_fault_make;
    c.host_raised = o.host_raised;
    if (o.host_fault)
        host_text = o.host_text;
    uncatchable_fault = o.uncatchable;
#if defined(__EMSCRIPTEN__)
    wasm_file = o.file;
    wasm_offset = o.offset;
    context_wasm_file = o.context_file;
    context_wasm_offset = o.context_offset;
#endif
    outer_states.pop_back();
    c.outer_level = static_cast<std::uint32_t>(outer_states.size());
}

// -- fatal errors ------------------------------------------------------------------------------

namespace {

// True while a fault makes its exception object: a fault in there makes none.
thread_local bool making_fault_object = false;

// The kind's name, as the report's first line gives it (SPEC.md 4.4).
const char* fatal_kind_name(Fatal kind)
{
    switch (kind) {
    case Fatal::memory: return "memory exhaustion";
    case Fatal::native_stack: return "native stack exhaustion";
    case Fatal::host_contract: return "a host broke its contract";
    case Fatal::value: return "a value the subset cannot represent";
    case Fatal::none: break;
    }
    return "stopped";
}

void report_fatal(Fatal kind, const char* text, const char* more)
{
    ctx().stopped = kind;
    snakehead::gc::set_constructing(nullptr);
    // the kind, the text, then the program's frames where the debug information names them
    // (SPEC.md 4.8), or the report of the fault that led to it
#if defined(SNAKEHEAD_HOST_TRACE)
    host_trace::fatal_event(fatal_kind_name(kind), text);
#endif
    // (piece by piece, as there may be no memory to put them together)
    for (const char* part : {"Fatal error: ", fatal_kind_name(kind), "\n", text, "\n"})
        detail::write_report(part, true);
    detail::write_report(more != nullptr ? std::string_view(more) : std::string_view(fatal_frames()), true);
}

// The generators and coroutines a jump to r leaves (their next() under way): finished, as an
// exception leaving them leaves them, so that a later next() is StopIteration and not "already
// executing" (generators.hpp).
void finish_running(Context& c, const Recovery* r)
{
    for (RunningLink* l = c.running; l != nullptr && l != r->running; l = l->outer)
        l->generator->state = -1;   // (the links are in frames the jump has not left yet)
    c.running = r->running;
}

// To the innermost host entry, passing the cleanup records: none of their cleanups runs (4.4).
[[noreturn]] void stop_at_entry(Fatal kind)
{
    Context& c = ctx();
    Recovery* r = c.recovery;
    while (r != nullptr && passes_fatal(r->role))
        r = r->outer;
    // Stand-alone (run_main's record, or no entry at all), or a host function's frames between
    // here and the entry, which no jump may cross (5.2 I3): the process ends.
    if (r == nullptr || r->role == RecoveryRole::main || r->host_calls != c.host_calls)
        fatal_exit(kind);
    detail::drop_held_locks();
    finish_running(c, r);
    c.recovery = r->outer;
    set_depth(c, r->depth);
    c.shadow_frames = r->shadow_frames;
    c.handling = r->handling;
    drop_reprs(c, r->repr_level);
#if defined(__EMSCRIPTEN__)
    c.holders = r->holders;   // the frames the jump leaves (the record's own holder stays)
#endif
    c.raised = nullptr;
    c.fault.pending = false;
    c.fault_object = nullptr;
    making_fault_object = false;   // (out of memory while one was being made)
    snakehead::gc::set_unrooted_frames(r->script_depth);
#if defined(__EMSCRIPTEN__)
    wasm_forget_stack();
#endif
    snakehead::handed_now = 0;
    std::longjmp(r->jump, 2);
}

[[noreturn]] void fatal_with(Fatal kind, const char* text, const char* more)
{
    report_fatal(kind, text, more);
    stop_at_entry(kind);
}

}  // namespace

void fatal(Fatal kind, const char* text)
{
    fatal_with(kind, text, nullptr);
}

void detail::fatal_report(Fatal kind, const char* text)
{
    report_fatal(kind, text, nullptr);
}

void detail::stop_again(Fatal kind)
{
    ctx().stopped = kind;
    stop_at_entry(kind);
}

void fatal_exit(Fatal kind)
{
    detail::flush_last();
    (void)kind;   // every kind ends with status 1, as an uncaught exception
    std::_Exit(1);
}

void detail::pending_where_none_may(const char* where)
{
    char text[200];
    detail::message(text, "an exception (", descriptor_of(ctx().raised)->name, ") is pending ", where, ": a test after the operation that raised it is missing");
    fatal(Fatal::host_contract, text);
}

void restart()
{
    Context& c = ctx();
    making_fault_object = false;
    c.stopped = Fatal::none;
    c.raised = nullptr;
    c.handling = nullptr;
    c.fault_object = nullptr;
    c.fault.pending = false;
    c.host_fault = false;
    c.host_raised = nullptr;
    set_depth(c, 0);
    c.shadow_frames = nullptr;
    drop_reprs(c, 0);
}

void object_layout_fatal()
{
    fatal(Fatal::host_contract, "an object's Object part is not where make() wrote its type");
}

void finalizer_misuse(const char* what)
{
    char text[200];
    detail::message(text, "a finalizer ", what, ": it may only free what its object owns outside the heap");
    fatal(Fatal::host_contract, text);
}

void gc_failed(snakehead::gc::Status status)
{
    switch (status) {
    case snakehead::gc::Status::out_of_memory:
        // a heap with no id: more heaps alive at once than the collector's side table names
        // (SPEC.md 5.3 J2: jobs' heaps whose results are never taken, among them)
        if (snakehead::gc::current_heap().records != nullptr && snakehead::gc::current_heap().state.id == 0)
            fatal(Fatal::memory, "out of heap ids: more than 16k heaps are alive at once (each job whose "
                                 "arguments or work allocate has one until its result is taken or its Future "
                                 "is let go of: SPEC.md 5.3 J2)");
        fatal(Fatal::memory, "out of memory");   // (SPEC.md 4.3: exhaustion is not catchable)
    case snakehead::gc::Status::in_finalizer:
        finalizer_misuse("allocates");
    case snakehead::gc::Status::bad_layout:
        fatal(Fatal::host_contract, "an object's Object part is not where the collector expects it");
    case snakehead::gc::Status::mark_missed:
        fatal(Fatal::host_contract, "the incremental mark missed an object a stop-the-world mark reaches");
    case snakehead::gc::Status::cross_heap:
        fatal(Fatal::host_contract, "an object refers to an object of another heap");
    case snakehead::gc::Status::not_owned:
        fatal(Fatal::host_contract, "id() of an object of another heap or of the shared space");
    case snakehead::gc::Status::ok:
    case snakehead::gc::Status::not_idle:
        break;
    }
    char text[200];
    detail::message(text, "the collector failed: ", snakehead::gc::status_text(status));
    fatal(Fatal::host_contract, text);
}

// -- the exception classes ---------------------------------------------------------------------

#define SNAKEHEAD_DESCRIBE(T, ...)                                                                  \
    const GcType T::gc_type = heap_type<T>();                                                      \
    const Descriptor T::descriptor = describe<T, __VA_ARGS__>(#T, "builtins", 0);

const GcType Traceback::gc_type = heap_type<Traceback>();
const Descriptor Traceback::descriptor = describe<Traceback>("traceback", "builtins", 0);
const GcType BaseException::gc_type = heap_type<BaseException>();
const Descriptor BaseException::descriptor = describe<BaseException>("BaseException", "builtins", 0);
SNAKEHEAD_DESCRIBE(Exception, BaseException)
SNAKEHEAD_DESCRIBE(GeneratorExit, BaseException)
SNAKEHEAD_DESCRIBE(KeyboardInterrupt, BaseException)
SNAKEHEAD_DESCRIBE(SystemExit, BaseException)
SNAKEHEAD_DESCRIBE(ArithmeticError, BaseException, Exception)
SNAKEHEAD_DESCRIBE(FloatingPointError, BaseException, Exception, ArithmeticError)
SNAKEHEAD_DESCRIBE(OverflowError, BaseException, Exception, ArithmeticError)
SNAKEHEAD_DESCRIBE(ZeroDivisionError, BaseException, Exception, ArithmeticError)
SNAKEHEAD_DESCRIBE(AssertionError, BaseException, Exception)
SNAKEHEAD_DESCRIBE(AttributeError, BaseException, Exception)
SNAKEHEAD_DESCRIBE(BufferError, BaseException, Exception)
SNAKEHEAD_DESCRIBE(EOFError, BaseException, Exception)
SNAKEHEAD_DESCRIBE(ImportError, BaseException, Exception)
SNAKEHEAD_DESCRIBE(ModuleNotFoundError, BaseException, Exception, ImportError)
SNAKEHEAD_DESCRIBE(LookupError, BaseException, Exception)
SNAKEHEAD_DESCRIBE(IndexError, BaseException, Exception, LookupError)
SNAKEHEAD_DESCRIBE(KeyError, BaseException, Exception, LookupError)
SNAKEHEAD_DESCRIBE(MemoryError, BaseException, Exception)
SNAKEHEAD_DESCRIBE(NameError, BaseException, Exception)
SNAKEHEAD_DESCRIBE(UnboundLocalError, BaseException, Exception, NameError)
SNAKEHEAD_DESCRIBE(OSError, BaseException, Exception)
SNAKEHEAD_DESCRIBE(BlockingIOError, BaseException, Exception, OSError)
SNAKEHEAD_DESCRIBE(ChildProcessError, BaseException, Exception, OSError)
SNAKEHEAD_DESCRIBE(ConnectionError, BaseException, Exception, OSError)
SNAKEHEAD_DESCRIBE(BrokenPipeError, BaseException, Exception, OSError, ConnectionError)
SNAKEHEAD_DESCRIBE(ConnectionAbortedError, BaseException, Exception, OSError, ConnectionError)
SNAKEHEAD_DESCRIBE(ConnectionRefusedError, BaseException, Exception, OSError, ConnectionError)
SNAKEHEAD_DESCRIBE(ConnectionResetError, BaseException, Exception, OSError, ConnectionError)
SNAKEHEAD_DESCRIBE(FileExistsError, BaseException, Exception, OSError)
SNAKEHEAD_DESCRIBE(FileNotFoundError, BaseException, Exception, OSError)
SNAKEHEAD_DESCRIBE(InterruptedError, BaseException, Exception, OSError)
SNAKEHEAD_DESCRIBE(IsADirectoryError, BaseException, Exception, OSError)
SNAKEHEAD_DESCRIBE(NotADirectoryError, BaseException, Exception, OSError)
SNAKEHEAD_DESCRIBE(PermissionError, BaseException, Exception, OSError)
SNAKEHEAD_DESCRIBE(ProcessLookupError, BaseException, Exception, OSError)
SNAKEHEAD_DESCRIBE(TimeoutError, BaseException, Exception, OSError)
SNAKEHEAD_DESCRIBE(ReferenceError, BaseException, Exception)
SNAKEHEAD_DESCRIBE(RuntimeError, BaseException, Exception)
SNAKEHEAD_DESCRIBE(NotImplementedError, BaseException, Exception, RuntimeError)
SNAKEHEAD_DESCRIBE(PythonFinalizationError, BaseException, Exception, RuntimeError)
SNAKEHEAD_DESCRIBE(RecursionError, BaseException, Exception, RuntimeError)
SNAKEHEAD_DESCRIBE(StopAsyncIteration, BaseException, Exception)
SNAKEHEAD_DESCRIBE(StopIteration, BaseException, Exception)
SNAKEHEAD_DESCRIBE(SyntaxError, BaseException, Exception)
SNAKEHEAD_DESCRIBE(IndentationError, BaseException, Exception, SyntaxError)
SNAKEHEAD_DESCRIBE(TabError, BaseException, Exception, SyntaxError, IndentationError)
SNAKEHEAD_DESCRIBE(SystemError, BaseException, Exception)
SNAKEHEAD_DESCRIBE(TypeError, BaseException, Exception)
SNAKEHEAD_DESCRIBE(ValueError, BaseException, Exception)
SNAKEHEAD_DESCRIBE(UnicodeError, BaseException, Exception, ValueError)
SNAKEHEAD_DESCRIBE(UnicodeDecodeError, BaseException, Exception, ValueError, UnicodeError)
SNAKEHEAD_DESCRIBE(UnicodeEncodeError, BaseException, Exception, ValueError, UnicodeError)
SNAKEHEAD_DESCRIBE(UnicodeTranslateError, BaseException, Exception, ValueError, UnicodeError)
SNAKEHEAD_DESCRIBE(Warning, BaseException, Exception)
SNAKEHEAD_DESCRIBE(BytesWarning, BaseException, Exception, Warning)
SNAKEHEAD_DESCRIBE(DeprecationWarning, BaseException, Exception, Warning)
SNAKEHEAD_DESCRIBE(EncodingWarning, BaseException, Exception, Warning)
SNAKEHEAD_DESCRIBE(FutureWarning, BaseException, Exception, Warning)
SNAKEHEAD_DESCRIBE(ImportWarning, BaseException, Exception, Warning)
SNAKEHEAD_DESCRIBE(PendingDeprecationWarning, BaseException, Exception, Warning)
SNAKEHEAD_DESCRIBE(ResourceWarning, BaseException, Exception, Warning)
SNAKEHEAD_DESCRIBE(RuntimeWarning, BaseException, Exception, Warning)
SNAKEHEAD_DESCRIBE(SyntaxWarning, BaseException, Exception, Warning)
SNAKEHEAD_DESCRIBE(UnicodeWarning, BaseException, Exception, Warning)
SNAKEHEAD_DESCRIBE(UserWarning, BaseException, Exception, Warning)

#undef SNAKEHEAD_DESCRIBE

namespace {

// A new exception of a fault kind's class (not Uncaught).
BaseException* make_of_kind(FaultKind kind)
{
    switch (kind) {
    case FaultKind::IndexError: return make<IndexError>();
    case FaultKind::KeyError: return make<KeyError>();
    case FaultKind::ZeroDivisionError: return make<ZeroDivisionError>();
    case FaultKind::OverflowError: return make<OverflowError>();
    case FaultKind::AssertionError: return make<AssertionError>();
    case FaultKind::RecursionError: return make<RecursionError>();
    case FaultKind::MemoryError: return make<MemoryError>();
    case FaultKind::ValueError: return make<ValueError>();
    case FaultKind::RuntimeError: return make<RuntimeError>();
    case FaultKind::TypeError: return make<TypeError>();
    case FaultKind::AttributeError: return make<AttributeError>();
    case FaultKind::NotImplementedError: return make<NotImplementedError>();
    case FaultKind::NameError: return make<NameError>();
    case FaultKind::UnicodeDecodeError: return make<UnicodeDecodeError>();   // (args (message,): C2 makes CPython's five)
    case FaultKind::UnicodeEncodeError: return make<UnicodeEncodeError>();
    case FaultKind::LookupError: return make<LookupError>();
    case FaultKind::BufferError: return make<BufferError>();
    case FaultKind::Uncaught: break;
    }
    return make<RuntimeError>();
}

}  // namespace

void shadow::HeldException::trace_held(const Frame* f, Tracer& t) noexcept
{
    t.mark(static_cast<const HeldException*>(f)->e_);
}

namespace {

// The exceptions a thread holds outside the heap are roots: the one being handled and a fault's
// object (the pending one is core.cpp's root).
void trace_kept(Tracer& t, const Context& c, const std::vector<OuterState>& outer, const std::vector<HostKept>& host) noexcept
{
    t.edge(c.handling);
    t.edge(c.fault_object);
    t.edge(c.host_raised);
    for (const OuterState& o : outer) {
        t.edge(o.raised);
        t.edge(o.fault_object);
        t.edge(o.handling);
        t.edge(o.host_raised);
    }
    for (const HostKept& k : host)
        t.edge(k.raised);
}

void trace_exceptions(Tracer& t, void*) noexcept
{
#if defined(SNAKEHEAD_THREADS)
    // (another thread's stopped heap, where the collecting one says so: threads.cpp)
    if (const Context* c = detail::traced_context; c != nullptr && c != &ctx()) {
        trace_kept(t, *c, *static_cast<const std::vector<OuterState>*>(c->outer_kept),
                   *static_cast<const std::vector<HostKept>*>(c->host_kept));
        return;
    }
#endif
    trace_kept(t, ctx(), outer_states, host_kept);
}
[[maybe_unused]] const bool exceptions_rooted = (snakehead::add_root_tracer(&trace_exceptions, nullptr), true);

}  // namespace

#if defined(SNAKEHEAD_THREADS)
void detail::register_kept_states()
{
    ctx().outer_kept = &outer_states;
    ctx().host_kept = &host_kept;
}

void detail::trace_context(Tracer& t, const Context& c) noexcept
{
    t.edge(c.raised);
    for (const auto* f = static_cast<const shadow::Frame*>(c.shadow_frames); f != nullptr; f = f->prev)
        f->trace(f, t);
    trace_kept(t, c, *static_cast<const std::vector<OuterState>*>(c.outer_kept),
               *static_cast<const std::vector<HostKept>*>(c.host_kept));
}
#endif

const Descriptor* fault_class(FaultKind kind)
{
    switch (kind) {
    case FaultKind::IndexError: return &IndexError::descriptor;
    case FaultKind::KeyError: return &KeyError::descriptor;
    case FaultKind::ZeroDivisionError: return &ZeroDivisionError::descriptor;
    case FaultKind::OverflowError: return &OverflowError::descriptor;
    case FaultKind::AssertionError: return &AssertionError::descriptor;
    case FaultKind::RecursionError: return &RecursionError::descriptor;
    case FaultKind::MemoryError: return &MemoryError::descriptor;
    case FaultKind::ValueError: return &ValueError::descriptor;
    case FaultKind::RuntimeError: return &RuntimeError::descriptor;
    case FaultKind::TypeError: return &TypeError::descriptor;
    case FaultKind::AttributeError: return &AttributeError::descriptor;
    case FaultKind::NotImplementedError: return &NotImplementedError::descriptor;
    case FaultKind::NameError: return &NameError::descriptor;
    case FaultKind::UnicodeDecodeError: return &UnicodeDecodeError::descriptor;
    case FaultKind::UnicodeEncodeError: return &UnicodeEncodeError::descriptor;
    case FaultKind::LookupError: return &LookupError::descriptor;
    case FaultKind::BufferError: return &BufferError::descriptor;
    case FaultKind::Uncaught: break;
    }
    return nullptr;
}

const Descriptor* exception_type(const BaseException* e) { return e != nullptr ? descriptor_of(e) : nullptr; }
Traceback* exception_traceback(const BaseException* e) { return e != nullptr ? e->traceback : nullptr; }
BaseException* fault_exception() { return ctx().fault_object; }

// -- str(e), repr(e) and the other attributes scripts read (C2) -----------------------

// repr() of a value only dynamic code makes (dynamic.cpp): set by its first operation, so that a
// program without dynamic code (the VM's image among them) does not link that code in
std::string any_repr_text(const Any& a);
static std::atomic<DynamicReprFn> dyn_repr_hook{nullptr};
static thread_local bool without_dynamic_repr = false;
void set_dynamic_repr(DynamicReprFn f)
{
    link_argument_texts();
    dyn_repr_hook.store(f, std::memory_order_relaxed);
}
std::string any_repr_alone(const Any& a)
{
    without_dynamic_repr = true;
    std::string text = any_repr_text(a);
    without_dynamic_repr = false;
    return text;
}
std::atomic<bool (*)(const Any& a, dict<str, Any>& out)> dyn_dict_hook{nullptr};
std::atomic<char (*)(const Any& a, DynPair pair, void* data)> dyn_pairs_hook{nullptr};
std::atomic<Any (*)(const Object* o, const str* name, bool* found)> dyn_extras_hook{nullptr};

// The text of an exception by its class's own __str__ or __repr__ (report.cpp's, set once a class
// of the program registers one): false where it has none
bool (*own_text_hook)(BaseException* e, bool as_str, str& out) = nullptr;
// The same of an object of another class
bool (*object_text_hook)(Object* o, bool as_str, str& out) = nullptr;

namespace {

// What CPython's report writes where str(e) raises
constexpr std::string_view failed_text = "<exception str() failed>";

bool exception_repr_into(std::string& out, const BaseException* e);

bool exception_str_into(std::string& out, const BaseException* e);

// str(e) or repr(e) of an exception held in another's args: by its class's own __str__ or
// __repr__ where it has one. False where that raised: nothing more is to run (as in every
// function here that returns a bool).
bool held_text_into(std::string& out, BaseException* e, bool as_str)
{
    // counted, and not looked for: an exception met again inside its own text is shown again, down to
    // a container that is under way (one that is its own argument goes on to the limit, as in CPython)
    const char place = 0;
    repr_guard guard(&place);
    if (str own; own_text_hook != nullptr && own_text_hook(e, as_str, own)) {
        if (raised())
            return false;
        out += own.view();
        return true;
    }
    if (!as_str)
        return exception_repr_into(out, e);
    return exception_str_into(out, e);
}

// The list a box holds: a typed object's, read as a list of Anys, is made anew at each read
const void* list_identity(const Any& a)
{
    return a.type() == &FieldList::descriptor ? static_cast<const FieldList*>(a.object())->of : a.object();
}

// str(o) or repr(o) of an object of another class: 1, 0 where its class registered none, -1 where
// it raised
int object_text_into(std::string& out, const Any& a, bool as_str)
{
    str own;
    if (object_text_hook == nullptr || a.object() == nullptr || !object_text_hook(a.object(), as_str, own))
        return 0;
    if (raised())
        return -1;
    out += own.view();
    return 1;
}

// repr(a) of a value in args, as CPython writes it (see exception_str in any.hpp for the limits)
bool any_repr_into(std::string& out, const Any& a)
{
    if (a.is_none()) {
        out += "None";
    } else if (any_is_bool(a)) {
        out += unbox_bool(a) ? "True" : "False";
    } else if (any_is_int(a)) {
        out += to_text(unbox_int(a));
    } else if (any_is_float(a)) {
        out += to_text(unbox_float(a));
    } else if (any_is_str(a)) {
        out += repr(unbox_str(a)).view();
    } else if (a.type() == &BytesObject::descriptor) {
        out += to_text(bytes::of_object(static_cast<BytesObject*>(a.object())));
    } else if (a.type() == &ByteArrayObject::descriptor) {
        out += to_text(bytearray::of_object(static_cast<ByteArrayObject*>(a.object())));
    } else if (a.type() == &ListObject<Any>::descriptor || a.type() == &FieldList::descriptor) {   // (the VM's own: the hook's)
        repr_guard guard(list_identity(a));
        if (guard.running()) {
            out += "[...]";
            return true;
        }
        out += '[';
        bool first = true;
        for (const Any& x : unbox_list(a)) {
            if (!first)
                out += ", ";
            first = false;
            if (!any_repr_into(out, x))
                return false;
        }
        out += ']';
    } else if (a.type() == &DictObject<str, Any>::descriptor) {
        repr_guard guard(a.object());
        if (guard.running()) {
            out += "{...}";
            return true;
        }
        out += '{';
        bool first = true;
        for (auto [k, v] : unbox_dict(a).items()) {
            if (!first)
                out += ", ";
            first = false;
            out += repr(k).view();
            out += ": ";
            if (!any_repr_into(out, v))
                return false;
        }
        out += '}';
    } else if (a.type() == &tuple_type) {
        // a tuple key boxed by any.hpp's box(std::tuple): its elements as a tuple's repr
        const auto items = list<Any>::of_object(static_cast<ListObject<Any>*>(a.object()));
        repr_guard guard(a.object());
        if (guard.running()) {
            out += "(...)";
            return true;
        }
        out += '(';
        bool first = true;
        for (const Any& x : items) {
            if (!first)
                out += ", ";
            first = false;
            if (!any_repr_into(out, x))
                return false;
        }
        if (!first && items.size().value() == 1)
            out += ",";
        out += ')';
    } else if (a.kind() == Kind::Type) {
        out += type_repr(a.type_value()).view();   // <class 'm.C'>
    } else if (a.object() != nullptr && is_instance(a.object(), &BaseException::descriptor)) {
        return held_text_into(out, static_cast<BaseException*>(a.object()), false);
    } else if (const DynamicReprFn hook = without_dynamic_repr ? nullptr : dyn_repr_hook.load(std::memory_order_relaxed); hook != nullptr && hook(out, a)) {
        // a value of dynamic code (dynamic.cpp): a dict of any key, a set, a view, a range
    } else if (const int own = object_text_into(out, a, false); own != 0) {
        return own > 0;
    } else {
        // object.__repr__: <module.Name object at 0x...>
        const Descriptor* d = a.type();
        const std::string_view name = type_qual_name(d);
        const std::string address = detail::address_text(a.object());
        out += '<';
        out += d->module != nullptr ? d->module : "builtins";
        out += '.';
        out += name;
        out += " object at ";
        out += address;
        out += '>';
    }
    return true;
}

const ListObject<Any>* args_of(const BaseException* e)
{
    return static_cast<const ListObject<Any>*>(e->args_);
}

std::size_t args_size(const BaseException* e)
{
    return e->args_ == nullptr ? 0 : args_of(e)->items.size();
}

const Any& arg_at(const BaseException* e, std::size_t i)
{
    return detail::ListSlot<Any>::get(args_of(e)->items[i]);
}

// repr(e.args): (a,) for one, (a, b) for more
bool args_repr_into(std::string& out, const BaseException* e)
{
    const std::size_t n = args_size(e);
    repr_guard guard(n > 0 ? static_cast<const void*>(e->args_) : &n);
    if (guard.running()) {
        out += "(...)";
        return true;
    }
    out += '(';
    for (std::size_t i = 0; i < n; i++) {
        if (i > 0)
            out += ", ";
        if (!any_repr_into(out, arg_at(e, i)))
            return false;
    }
    if (n == 1)
        out += ',';
    out += ')';
    return true;
}

// repr(e.args[0]) of an exception with one argument. The KeyError of a missing key keeps the
// key's repr as its message (dict.hpp's fault_key, made where the key's type is known): that
// text, for a key the Any in args cannot print (an object's __repr__, a dataclass by value).
// Whether a KeyError's kept text says that the key's repr raised (report_text): asked for by the
// program, it is made again, and raises
bool unmade_text(const StrObject* text) { return std::string_view(text->data(), static_cast<std::size_t>(text->size)) == failed_text; }

bool arg_repr_into(std::string& out, const BaseException* e)
{
    if (e->fault_kind_ == FaultKind::KeyError && e->fault_text_ != nullptr && !unmade_text(static_cast<const StrObject*>(e->fault_text_))) {
        const StrObject* kept = static_cast<const StrObject*>(e->fault_text_);
        out.append(kept->data(), static_cast<std::size_t>(kept->size));
        return true;
    }
    return any_repr_into(out, arg_at(e, 0));
}

// BaseException.__repr__: the class's __name__, then (arg) for one argument, else repr(args)
bool exception_repr_into(std::string& out, const BaseException* e)
{
    std::string_view name = descriptor_of(e)->name;
    if (const auto dot = name.rfind('.'); dot != std::string_view::npos)
        name.remove_prefix(dot + 1);
    out += name;
    if (args_size(e) != 1)
        return args_repr_into(out, e);
    out += '(';
    if (!arg_repr_into(out, e))
        return false;
    out += ')';
    return true;
}

}  // namespace

// -- OSError --------------------------------------------------------------------------------

namespace {

// The subclass OSError() gives for an errno (CPython's errnomap, Objects/exceptions.c)
BaseException* make_os_error(std::int64_t code)
{
#if defined(__EMSCRIPTEN__)
    // Python's numbers are Linux's there, not Emscripten's (stdlib/snakehead_system_build.py)
    static constexpr short numbers[][2] = {{11, EAGAIN}, {114, EALREADY}, {115, EINPROGRESS}, {32, EPIPE}, {10, ECHILD},
        {103, ECONNABORTED}, {111, ECONNREFUSED}, {104, ECONNRESET}, {17, EEXIST}, {2, ENOENT}, {21, EISDIR},
        {20, ENOTDIR}, {4, EINTR}, {13, EACCES}, {1, EPERM}, {3, ESRCH}, {110, ETIMEDOUT}};
    std::int64_t native = 0;
    for (const auto& n : numbers)
        if (n[0] == code)
            native = n[1];
    code = native;
#endif
    switch (code) {
    case EAGAIN: case EALREADY: case EINPROGRESS:
#if EWOULDBLOCK != EAGAIN
    case EWOULDBLOCK:
#endif
        return make<BlockingIOError>();
    case EPIPE:
#if defined(ESHUTDOWN)
    case ESHUTDOWN:
#endif
        return make<BrokenPipeError>();
    case ECHILD: return make<ChildProcessError>();
    case ECONNABORTED: return make<ConnectionAbortedError>();
    case ECONNREFUSED: return make<ConnectionRefusedError>();
    case ECONNRESET: return make<ConnectionResetError>();
    case EEXIST: return make<FileExistsError>();
    case ENOENT: return make<FileNotFoundError>();
    case EISDIR: return make<IsADirectoryError>();
    case ENOTDIR: return make<NotADirectoryError>();
    case EINTR: return make<InterruptedError>();
    case EACCES: case EPERM:
#if defined(ENOTCAPABLE)
    case ENOTCAPABLE:
#endif
        return make<PermissionError>();
    case ESRCH: return make<ProcessLookupError>();
    case ETIMEDOUT: return make<TimeoutError>();
    default: return make<OSError>();
    }
}

#if defined(_WIN32)
// The errno of a Win32 error (CPython's winerror_to_errno, PC/errmap.h)
int errno_of_winerror(std::int64_t code)
{
    switch (code) {
    case 2: case 3: case 15: case 18: case 53: case 65: case 67: case 161: case 206: return ENOENT;
    case 10: return E2BIG;
    case 11: case 188: case 189: case 190: case 191: case 192: case 193: case 194: case 195: case 196:
    case 197: case 198: case 199: case 200: case 201: case 202: return ENOEXEC;
    case 6: case 114: case 130: return EBADF;
    case 128: case 129: return ECHILD;
    case 89: case 164: case 215: return EAGAIN;
    case 7: case 8: case 9: case 1816: return ENOMEM;
    case 5: case 16: case 19: case 20: case 21: case 22: case 23: case 24: case 25: case 26: case 27: case 28:
    case 29: case 30: case 31: case 32: case 33: case 34: case 35: case 36: case 82: case 83: case 108:
    case 132: case 158: case 167: return EACCES;
    case 80: case 183: return EEXIST;
    case 17: return EXDEV;
    case 267: return ENOTDIR;
    case 4: return EMFILE;
    case 112: return ENOSPC;
    case 109: case 232: return EPIPE;
    case 145: return ENOTEMPTY;
    case 1113: return EILSEQ;
    case 10004: return EINTR;
    case 10009: return EBADF;
    case 10013: return EACCES;
    case 10014: return EFAULT;
    case 10022: return EINVAL;
    case 10024: return EMFILE;
    default: return code >= 10000 && code < 12000 ? static_cast<int>(code) : EINVAL;
    }
}
#endif

const ListObject<Any>* os_error_values(const BaseException* e) { return static_cast<const ListObject<Any>*>(e->os_error_); }

}  // namespace

void os_error_of_args(BaseException* e, const tuple_of<Any>& args)
{
    link_argument_texts();
    const std::size_t n = static_cast<std::size_t>(args.size().value());
    Any code = args.unchecked(0);
    const bool named = n > 2 && !args.unchecked(2).is_none();
    Any winerror;
#if defined(_WIN32)
    if (n > 3 && args.unchecked(3).kind() == Kind::Int) {   // the errno is the Win32 error's
        winerror = args.unchecked(3);
        code = box(Int(errno_of_winerror(unbox_int(winerror).value())));
    }
#endif
    tuple_of<Any> kept;   // CPython leaves the file names out of args, where there is one
    kept.append(code);
    kept.append(args.unchecked(1));
    for (std::size_t i = 2; !named && i < n; i++)
        kept.append(args.unchecked(static_cast<std::int64_t>(i)));
    e->args_ = stored(e, static_cast<Object*>(kept.object()));
    tuple_of<Any> own;
    own.append(code);
    own.append(args.unchecked(1));
    own.append(named ? args.unchecked(2) : Any());
    own.append(named && n > 4 ? args.unchecked(4) : Any());
    own.append(winerror);
    e->os_error_ = stored(e, static_cast<Object*>(own.object()));
}

BaseException* os_error_for(const tuple_of<Any>& args)
{
    Any code = args.unchecked(0);
#if defined(_WIN32)
    if (args.size().value() > 3 && args.unchecked(3).kind() == Kind::Int)
        code = box(Int(errno_of_winerror(unbox_int(args.unchecked(3)).value())));
#endif
    BaseException* e = code.kind() == Kind::Int && unbox_int(code).is_small() ? make_os_error(unbox_int(code).value()) : make<OSError>();
    os_error_of_args(e, args);
    return e;
}

BaseException* detail::system_error(int code)
{
    tuple_of<Any> args;
    args.append(box(Int(code)));
    args.append(box(str(std::strerror(code))));
    return os_error_for(args);
}

Any os_error_attribute(const BaseException* e, int which)
{
    return e->os_error_ == nullptr ? Any() : detail::ListSlot<Any>::get(os_error_values(e)->items[static_cast<std::size_t>(which)]);
}

namespace {
// raise TypeError: an errno or a strerror of a type that typeshed's does not allow
void os_error_holds(const char* name, const char* type, const Any& v)
{
    char text[200];
    const std::size_t size = detail::message(text, "OSError.", name, " holds a ", detail::Start{type_short_name(v.type()), 80},
                                             ", which ", type, " (typeshed's type) cannot hold here");
    raise_text<TypeError>(text, size);
}
}  // namespace

std::variant<Int, std::monostate> os_error_errno(const BaseException* e)
{
    const Any v = os_error_attribute(e, 0);
    if (v.is_none())
        return std::monostate{};
    if (v.kind() == Kind::Int)
        return unbox_int(v);
    os_error_holds("errno", "int | None", v);
    return std::monostate{};
}

std::variant<str, std::monostate> os_error_strerror(const BaseException* e)
{
    const Any v = os_error_attribute(e, 1);
    if (v.is_none())
        return std::monostate{};
    if (any_is_str(v))
        return unbox_str(v);
    os_error_holds("strerror", "str | None", v);
    return std::monostate{};
}

Int os_error_winerror(const BaseException* e)
{
#if defined(_WIN32)
    const Any v = os_error_attribute(e, 4);
    if (v.kind() == Kind::Int)
        return unbox_int(v);
    raise_text<TypeError>("OSError.winerror is None here, which int (typeshed's type) cannot hold");
#else
    std::string_view name = descriptor_of(e)->name;
    if (const auto dot = name.rfind('.'); dot != std::string_view::npos)
        name.remove_prefix(dot + 1);
    char text[200];
    const std::size_t n = detail::message(text, "'", detail::Start{name, 120}, "' object has no attribute 'winerror'");
    raise_text<AttributeError>(text, n);
#endif
    return Int(0);
}

namespace {

// BaseException.__str__: "" for (), str(arg) for one (KeyError: repr(arg)), else str(args)
#if defined(SNAKEHEAD_MCU)
bool any_str_into(std::string& out, const BaseException* e);
bool key_str_into(std::string& out, const BaseException* e)
{
    out += repr(unbox_str(arg_at(e, 0))).view();
    return true;
}
bool (*argument_text)(std::string& out, const BaseException* e) = nullptr;
bool (*key_text)(std::string& out, const BaseException* e) = nullptr;

// (any.hpp, link_argument_texts) A str, nothing, and the key of a dict's KeyError, whose text was
// made with it, by themselves; the rest where the program has it
bool exception_str_into(std::string& out, const BaseException* e)
{
    if (argument_text != nullptr)
        return argument_text(out, e);
    const std::size_t n = args_size(e);
    if (n == 0)
        return true;
    const bool text = n == 1 && any_is_str(arg_at(e, 0));
    if (!is_instance(e, &KeyError::descriptor)) {
        if (text) {
            out += unbox_str(arg_at(e, 0)).view();
            return true;
        }
    } else if (const auto* kept = static_cast<const StrObject*>(e->fault_text_); kept != nullptr && e->fault_kind_ == FaultKind::KeyError) {
        if (unmade_text(kept)) {   // (only a key with an int of too many digits has no text here)
            char why[160];
            const std::size_t size = detail::message(why, "Exceeds the limit (", snk_int_max_str_digits,
                                                     " digits) for integer string conversion; use sys.set_int_max_str_digits() to increase the limit");
            fault_message(FaultKind::ValueError, why, size);   // (a jump, as to_text(Int)'s)
        }
        out.append(kept->data(), static_cast<std::size_t>(kept->size));
        return true;
    } else if (text && key_text != nullptr) {
        return key_text(out, e);
    }
    fatal(Fatal::host_contract, "an exception's args are of a kind the runtime was not told of (link_argument_texts)");
}

bool any_str_into(std::string& out, const BaseException* e)
#else
bool exception_str_into(std::string& out, const BaseException* e)
#endif
{
    // OSError.__str__: its file names are not in its args
    if (e->os_error_ != nullptr) {
        const auto show = [&out](const Any& v) {   // str(v), false where its text raises
            if (!any_is_str(v))
                return any_repr_into(out, v);
            out += unbox_str(v).view();
            return true;
        };
        const Any code = os_error_attribute(e, 0), text = os_error_attribute(e, 1), file = os_error_attribute(e, 2),
                  file2 = os_error_attribute(e, 3), win = os_error_attribute(e, 4);
        out += win.is_none() ? "[Errno " : "[WinError ";
        if (!show(win.is_none() ? code : win))
            return false;
        out += "] ";
        if (!show(text))
            return false;
        if (!file.is_none()) {
            out += ": ";
            if (!any_repr_into(out, file))
                return false;
            if (!file2.is_none()) {
                out += " -> ";
                if (!any_repr_into(out, file2))
                    return false;
            }
        }
        return true;
    }
    const std::size_t n = args_size(e);
    if (n == 1) {
        const Any& a = arg_at(e, 0);
        const bool key = is_instance(e, &KeyError::descriptor);
        if (any_is_str(a) && !key)
            out += unbox_str(a).view();
        else if (!key && a.object() != nullptr && is_instance(a.object(), &BaseException::descriptor))
            return held_text_into(out, static_cast<BaseException*>(a.object()), true);   // str(arg)
        else if (const int own = key ? 0 : object_text_into(out, a, true); own != 0)
            return own > 0;
        else
            return arg_repr_into(out, e);
    } else if (n > 1) {
        return args_repr_into(out, e);
    }
    return true;
}

}  // namespace

#if defined(SNAKEHEAD_MCU)
std::string whole_exception_text(const BaseException* e, Fatal* stopped);   // report.cpp
std::string (*whole_text_hook)(const BaseException* e, Fatal* stopped) = nullptr;
void link_argument_texts()
{
    argument_text = any_str_into;
    whole_text_hook = whole_exception_text;
}
void link_key_text() { key_text = key_str_into; }
#endif

str exception_str(const BaseException* e)
{
    if (args_size(e) == 1 && any_is_str(arg_at(e, 0)) && !is_instance(e, &KeyError::descriptor))
        return unbox_str(arg_at(e, 0));   // (the object itself)
    std::string out;
    (void)exception_str_into(out, e);
    return str(std::string_view(out));
}

str exception_repr(const BaseException* e)
{
    std::string out;
    (void)exception_repr_into(out, e);
    return str(std::string_view(out));
}

list<str> exception_notes(BaseException* e)
{
    if (e->notes_ == nullptr) {
        // on the stack: nothing with a destructor is live while the raise allocates (5.2 I1)
        std::string_view name = descriptor_of(e)->name;
        if (const auto dot = name.rfind('.'); dot != std::string_view::npos)
            name.remove_prefix(dot + 1);
        char text[200];
        const std::size_t n = detail::message(text, "'", detail::Start{name, 120}, "' object has no attribute '__notes__'");
        raise_text<AttributeError>(text, n);
        return list<str>::of_object(make<ListObject<str>>());
    }
    return list<str>::of_object(static_cast<ListObject<str>*>(e->notes_));
}

std::variant<Int, str, std::monostate> exception_code(const BaseException* e)
{
    const std::size_t n = args_size(e);
    if (n == 0)
        return std::monostate{};
    const char* held = "tuple";
    if (n == 1) {
        const Any& a = arg_at(e, 0);
        if (a.is_none())
            return std::monostate{};
        if (a.type() == &int_type)
            return Int(a.int_value());
        if (a.type() == &StrObject::descriptor)
            return str::of_object(static_cast<StrObject*>(a.object()));
        held = type_short_name(a.type());
    }
    // on the stack: nothing with a destructor is live while the raise allocates (5.2 I1)
    char text[200];
    const std::size_t size = detail::message(text, "SystemExit.code holds a ", detail::Start{held, 80},
                                             ", which int | str | None (typeshed's sys._ExitCode) cannot hold here");
    raise_text<TypeError>(text, size);
    return std::monostate{};
}

int system_exit_status(const BaseException* e)
{
    if (args_size(e) == 0)
        return 0;
    if (args_size(e) == 1) {
        const Any& a = arg_at(e, 0);
        if (a.is_none())
            return 0;
        if (a.type() == &int_type)
            return static_cast<int>(a.int_value().clamped());
        if (a.type() == &bool_type)
            return a.bool_value() ? 1 : 0;
    }
    // str(code): str(e) from args, which is str(arg) for one and str(args) for several (a class's
    // own __str__ is not CPython's choice here either)
    const str text = exception_str(e);
    detail::write_report(text.text() + "\n");
    return 1;
}

void detail::narrow_failed(const char* expected, const char* got)
{
    char text[240];
    const std::size_t size = detail::message(text, "expected ", detail::Start{expected, 100}, ", got ", detail::Start{got, 100});
    raise_text<TypeError>(text, size);
}

void detail::narrow_any_failed(const char* expected, const Any& a)
{
    const char* got = a.is_none() ? "NoneType" : type_short_name(a.type());
    if (a.type() == &bool_type && std::strcmp(expected, "int") == 0) {
        static constexpr char text[] =
            "snakehead.narrow(int, x) of a bool: an int cannot hold a bool here (CPython gives the bool back; narrow to bool first)";
        raise_text<TypeError>(text, sizeof text - 1);
        return;
    }
    narrow_failed(expected, got);
}

#if defined(SNAKEHEAD_MCU)
BaseException* detail::make_plain_exception(const GcType* type)
{
    BaseException* e = make<BaseException>();
    e->type = type;
    return e;
}
#endif

BaseException* no_active_exception()
{
    static constexpr char text[] = "No active exception to reraise";
    return exception_of<RuntimeError>(text, sizeof text - 1);
}

void set_text_args(BaseException* e, const char* text, std::size_t size)
{
    if (size == 0) {
        e->args_ = nullptr;
        return;
    }
    tuple_of<Any> args;
    args.append(box(str(std::string_view(text, size))));
    e->args_ = stored(e, static_cast<Object*>(args.object()));
}

void add_note(BaseException* e, const char* text, std::size_t size)
{
    if (e->notes_ == nullptr) {
        list<str> notes;
        e->notes_ = stored(e, static_cast<Object*>(notes.object()));
    }
    list<str>::of_object(static_cast<ListObject<str>*>(e->notes_)).append(str(std::string_view(text, size)));
}

void tb_here(const Function* f, std::int32_t line)
{
    BaseException* e = ctx().raised;
    if (f == nullptr || e == nullptr)
        return;
    Traceback* tb = make<Traceback>();
    tb->next = stored(tb, load(e->traceback));
    tb->function = f;
    tb->line = line;
    store(e->traceback, stored(e, tb));
}

void raise_kind(FaultKind kind, const char* text) { raise_kind(kind, text, std::strlen(text)); }
void raise_kind(FaultKind kind, const char* text, std::size_t size)
{
    BaseException* e = make_of_kind(kind);
    set_text_args(e, text, size);
    raise(e);
}
void raise_index_error() { raise_kind(FaultKind::IndexError, "list index out of range"); }
void raise_zero_division() { raise_kind(FaultKind::ZeroDivisionError, "division by zero"); }
void raise_recursion() { raise_kind(FaultKind::RecursionError, "maximum recursion depth exceeded"); }

// (generators.hpp)
#if defined(SNAKEHEAD_THREADS)
void detail::made_elsewhere(const Object* g, bool coroutine)
{
    const std::string text = std::string(coroutine ? "coroutine '" : "generator '") + descriptor_of(g)->name + "' was made on another thread";
    raise_text<RuntimeError>(text.data(), text.size());
}
#endif

void detail::already_executing() { raise_text<ValueError>("generator already executing"); }

void detail::sent_none(const char* type_name)
{
    char text[200];
    detail::message(text, "a yield whose value is a ", type_name,
                    " (the generator's send type) was resumed with None, by next(), a for loop or send(None)");
    raise_text<TypeError>(text);
}

void detail::stop_iteration_left(bool coroutine)
{
    Context& c = ctx();
    if (!is_instance(c.raised, &StopIteration::descriptor))
        return;
    BaseException* stop = take_raised();
    RuntimeError* e = exception_of<RuntimeError>(coroutine ? "coroutine raised StopIteration" : "generator raised StopIteration",
                                                 30);   // (both 30 characters)
    e->cause = stored(e, stop);
    e->suppress_context = true;
    BaseException* const outer = c.handling;
    c.handling = stop;   // (its __context__ too, as CPython's _PyErr_FormatFromCause sets it)
    raise(e);
    c.handling = outer;
}

static void raise_key(const Any& key)
{
    KeyError* e = make<KeyError>();
    tuple_of<Any> args;
    args.append(key);
    e->args_ = stored(e, static_cast<Object*>(args.object()));
    raise(e);
}

void raise_key_error(const Any& key)
{
    link_argument_texts();
    raise_key(key);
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
    case FaultKind::LookupError: return "LookupError";
    case FaultKind::BufferError: return "BufferError";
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
    fatal(Fatal::host_contract, "a host function allocated on the script heap but its stub does not mark it "
                                "@allocates (@noalloc code may call it)");
}

}  // namespace detail

namespace {
// Where a fault's object was raised, for the report (fault_to_pending located it): the fault's
// place, or with `context` the context's.
void located_at(const BaseException* e, void*& address, [[maybe_unused]] bool context)
{
#if defined(__EMSCRIPTEN__)
    address = nullptr;
    (context ? context_wasm_file : wasm_file) = e->raised_in;
    (context ? context_wasm_offset : wasm_offset) = e->raised_offset;
#else
    address = load(e->raised_at);
#endif
}
}  // namespace

bool entry_uncaught()
{
    Context& c = ctx();
    BaseException* e = c.raised;
    if (e == nullptr)
        return false;
    c.raised = nullptr;
    c.fault_object = e;
    uncatchable_fault = false;   // (a pending exception: never an int's overflow)
    if (e->fault_text_ != nullptr) {
        // a fault's exception that a try_, a finally or a with passed on: reported as the fault
        // it was (its kind, message and place), with the fault it replaced or that was being
        // handled when it happened as the context
        c.fault.kind = e->fault_kind_;
        const StrObject* kept = static_cast<const StrObject*>(e->fault_text_);
        fault_text.assign(kept->data(), static_cast<std::size_t>(kept->size));
        c.fault.message = fault_text.c_str();
        c.fault.message_size = fault_text.size();
        located_at(e, c.fault.address, false);
        const BaseException* x = e->context;
        c.fault.has_context = x != nullptr && x->fault_text_ != nullptr;
        if (c.fault.has_context) {
            c.fault.context_kind = x->fault_kind_;
            const StrObject* xtext = static_cast<const StrObject*>(x->fault_text_);
            context_text.assign(xtext->data(), static_cast<std::size_t>(xtext->size));
            located_at(x, c.fault.context_address, true);
        }
        return true;
    }
    c.fault.has_context = false;   // (E3 reports a script exception's __context__)
    c.fault.kind = FaultKind::Uncaught;
    c.fault.message = descriptor_of(e)->name;
    c.fault.message_size = std::strlen(c.fault.message);
#if defined(__EMSCRIPTEN__)
    c.fault.address = nullptr;
    wasm_file = e->raised_in;   // where it was first raised, for fault_report
    wasm_offset = e->raised_offset;
#else
    c.fault.address = load(e->raised_at);
#endif
    return true;
}

namespace {

[[noreturn]] void unwind();

}  // namespace

// (errors.hpp) The pending exception becomes the fault it was again (entry_uncaught rebuilds the
// fault from it, as for the report), and the fault goes on to the next recovery record, where a
// try_ with a matching clause catches it.
thread_local bool leaves_refused = false;

void raise_refused()
{
    leaves_refused = is_instance(ctx().raised, &RecursionError::descriptor);
    raise_onward();
}

void raise_onward()
{
    (void)entry_uncaught();   // (onward_if_raised calls it only when one is pending)
    ctx().fault.pending = true;
    unwind();
}

void onward_unless_closing_()
{
    if (!is_instance(ctx().raised, &GeneratorExit::descriptor))
        raise_onward();
}

namespace {

// Jump to the innermost recovery record, popping it.
[[noreturn]] void unwind()
{
    Context& c = ctx();
    detail::drop_held_locks();
    snakehead::gc::set_constructing(nullptr);   // a constructor the fault left (make restores it only on return)
    Recovery* r = c.recovery;
    if (r == nullptr) {
        // no recovery point at all (not under run_main or a host entry): nothing can catch it
        const std::string report = fault_report_text();
        fatal_with(Fatal::host_contract, "a fault with no host entry under way", report.c_str());
    }
    if (r->host_calls != c.host_calls) {
        // the jump would skip the frames of a host function under way (specification 4.3)
        const std::string report = fault_report_text();
        fatal_with(Fatal::host_contract,
                   "a fault crossed a host function: a host function that calls script code "
                   "must be marked @reenters (and push its own host entry), and host code must not fault",
                   report.c_str());
    }
    // the frames the jump leaves, for the traceback (E3), recorded while the record is
    // still the innermost; not where the clause that takes the exception cannot show it (an
    // uncatchable fault, an int's overflow, is taken by no clause)
    if (r->quiet == nullptr || c.fault_object == nullptr || uncatchable_fault || !r->quiet(c.fault_object))
        native_leg(c.fault_object, r);
    leaves_refused = false;
#if defined(__EMSCRIPTEN__)
    wasm_forget_stack();   // (a fault's: native_leg read it, or nothing did)
#endif
    finish_running(c, r);
    c.recovery = r->outer;
    set_depth(c, r->depth);
    c.shadow_frames = r->shadow_frames;
    c.handling = r->handling;
    drop_reprs(c, r->repr_level);
#if defined(__EMSCRIPTEN__)
    c.holders = r->holders;   // the frames the jump leaves (the record's own holder stays)
#endif
    if (c.outer_level != r->outer_level) {   // (a try_ in a cleanup the fault jumped out of)
        outer_states.resize(r->outer_level);
        c.outer_level = r->outer_level;
    }
    snakehead::gc::set_unrooted_frames(r->script_depth);
    c.raised = nullptr;   // a fault replaces a pending user exception (specification 4.3)
    snakehead::handed_now = 0;
    std::longjmp(r->jump, 1);
}

// __context__ as CPython's _PyErr_SetObject sets it: e's context becomes `handled` (the exception
// being handled), unless that is e itself; a link from handled's chain back to e is cut first, so
// that no cycle forms (the walk is bounded, as CPython's is by Floyd's check).
void set_context(BaseException* e, BaseException* handled)
{
    if (handled == nullptr || handled == e)
        return;
    BaseException* o = handled;
    for (int steps = 0; o->context != nullptr && steps < 100000; ++steps) {
        if (o->context == e) {
            store(o->context, nullptr);
            break;
        }
        o = o->context;
    }
    store(e->context, stored(e, handled));
}

// The exception object of a fault: of its kind's class, args = (message,) or the given tuple,
// __context__ the fault it replaces in a cleanup (pending) or the exception being handled. None
// while the heap is out of memory, or in a finalizer (which may not allocate).
// The place a fault's object was raised: the fault's (fault_to_pending, or a fault replacing it
// on its way out), unless it was located already.
void locate(BaseException* e, [[maybe_unused]] void* address)
{
#if defined(__EMSCRIPTEN__)
    if (e->raised_at == nullptr) {
        e->raised_at = e;   // marked as located
        detail::message(e->raised_in, wasm_file);
        detail::message(e->raised_offset, wasm_offset);
    }
#else
    if (load(e->raised_at) == nullptr)
        store(e->raised_at, address);
#endif
}

// The fault's kind and message kept on its object (BaseException::fault_text_). Making the str
// may fault (out of memory): that fault then has no object and replaces this one. An object that
// several threads raise again (a Future's) has its record already, and keeps it.
void record_fault(BaseException* e, FaultKind kind, const char* message, std::size_t size)
{
    if (making_fault_object || snakehead::gc::in_finalizer() || (detail::shared_now(e) && load(e->fault_text_) != nullptr))
        return;
    making_fault_object = true;
    store(e->fault_kind_, kind);
    store(e->fault_text_, stored(e, static_cast<Object*>(str(std::string_view(message, size)).object())));
    making_fault_object = false;
}

BaseException* make_fault_object(FaultKind kind, const char* message, std::size_t size, Object* args, BaseException* context)
{
    if (making_fault_object || snakehead::gc::in_finalizer()) {
        // (a fault while making one jumps on from here: the flag is cleared for the next fault)
        making_fault_object = false;
        return nullptr;
    }
    if (kind == FaultKind::Uncaught)
        return nullptr;
    making_fault_object = true;
    BaseException* e = make_of_kind(kind);
    if (args != nullptr)
        e->args_ = stored(e, args);
    else
        set_text_args(e, message, size);
    if (kind == FaultKind::UnicodeDecodeError || kind == FaultKind::UnicodeEncodeError)
        detail::fill_unicode_error(static_cast<UnicodeError*>(e));   // a codec's attributes, staged with the message
    set_context(e, context);
    making_fault_object = false;
    return e;
}

// copy: the message is in a buffer of its caller's, copied into the fault's own. args: the
// exception's args when they are not (message,) (a KeyError's key). size: the message's length;
// a str may hold a NUL, so it is never taken from a C string.
[[noreturn]] void fault_at_sized(FaultKind kind, const char* message, std::size_t size, void* address, bool copy = false,
                                 Object* args = nullptr, BaseException* given = nullptr)
{
    Context& c = ctx();
#if defined(SNAKEHEAD_DEBUG)
    if (snakehead::gc::in_finalizer())
        finalizer_misuse("faults");
#endif
    snakehead::gc::set_constructing(nullptr);   // a constructor the fault left (before the object is made)
    uncatchable_fault = next_fault_uncatchable;
    next_fault_uncatchable = false;
    // the report's context: the fault this one replaces (in a cleanup on the way out of it), or
    // the fault's exception being handled (in the except clause, finally or __exit__ that runs
    // with it, after fault_to_pending)
    const BaseException* handled = c.handling;
    if (c.fault.pending) {
        c.fault.has_context = true;
        c.fault.context_kind = c.fault.kind;
        c.fault.context_address = c.fault.address;
        if (c.fault.message != nullptr)   // it may be fault_text: copied before that changes
            context_text.assign(c.fault.message, c.fault.message_size);
#if defined(__EMSCRIPTEN__)
        context_wasm_file = wasm_file;
        context_wasm_offset = wasm_offset;
#endif
    } else if (handled != nullptr && handled->fault_text_ != nullptr) {
        c.fault.has_context = true;
        c.fault.context_kind = handled->fault_kind_;
        const StrObject* kept = static_cast<const StrObject*>(handled->fault_text_);
        context_text.assign(kept->data(), static_cast<std::size_t>(kept->size));
        located_at(handled, c.fault.context_address, true);
    } else {
        c.fault.has_context = false;
    }
    if (copy) {
        fault_text.assign(message, size);
        message = fault_text.c_str();
    }
    // the object, before the fault is recorded: making it may fault (out of memory), which then
    // replaces this one
    // __context__: the fault this one replaces, which is pending while cleanups run on its way
    // out, or the exception being handled
    BaseException* context = c.fault.pending ? c.fault_object : c.handling;
    if (c.fault.pending && context != nullptr)
        locate(context, c.fault.address);
    BaseException* object = given;
    if (object != nullptr)
        set_context(object, context);
    else
        object = make_fault_object(kind, message, size, args, context);
    if (object != nullptr)
        record_fault(object, kind, message, size);
    c.fault_object = object;
    c.fault.pending = true;
    c.fault.kind = kind;
    c.fault.message = message;
    c.fault.message_size = size;
    c.fault.address = address;
#if defined(__EMSCRIPTEN__)
    wasm_keep_stack();
    wasm_location();
    wasm_all_frames = false;
#endif
    unwind();
}

// A message that is a C string (a literal, or a host API's): its length is strlen's.
[[noreturn]] void fault_at(FaultKind kind, const char* message, void* address, bool copy = false, Object* args = nullptr,
                           BaseException* given = nullptr)
{
    fault_at_sized(kind, message, message != nullptr ? std::strlen(message) : 0, address, copy, args, given);
}

}  // namespace

void raise(BaseException* e)
{
    Context& c = ctx();
    // a raise where nothing can test: no host entry under way, or a host function called through
    // host_call innermost (COMPILER.md "Exceptions", question 5)
    {
        const Recovery* r = c.recovery;
        while (r != nullptr && passes_fatal(r->role))
            r = r->outer;
        if (r == nullptr || r->host_calls != c.host_calls) {
            char text[200];
            detail::message(text, "an exception (", descriptor_of(e)->name, ") was raised where nothing can test for it: ",
                            r == nullptr ? "no host entry is under way" : "inside a host function called from script code");
            fatal(Fatal::host_contract, text);
        }
    }
    set_context(e, c.handling);
    c.raised = e;
    snakehead::handed_now = 0;
    if (load(e->raised_at) != nullptr)
        return;   // raised again (a bare raise, or after a finally): CPython's frame stays the first
#if defined(__EMSCRIPTEN__)
    e->raised_at = e;   // marked as located
    // wasm_file and wasm_offset hold a fault's location, which a cleanup on its way out (a
    // finally, a generator's close()) may raise during: kept as they were
    std::string fault_file = std::move(wasm_file), fault_offset = std::move(wasm_offset);
    wasm_location();
    detail::message(e->raised_in, wasm_file);
    detail::message(e->raised_offset, wasm_offset);
    wasm_file = std::move(fault_file);
    wasm_offset = std::move(fault_offset);
#else
    store(e->raised_at, SNAKEHEAD_RETURN_ADDRESS());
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
    fault_at_sized(kind, staged_text.data(), staged_text.size(), SNAKEHEAD_RETURN_ADDRESS(), true);
}

void fault_stage(const char* text, std::size_t size)
{
    staged_text.assign(text, size);
}

void report_text(void (*make)(const void* from, std::string& out), const void* from, std::string& out, BaseException** left)
{
#if defined(__EMSCRIPTEN__)
    HolderFrame snk_holder_frame_;   // (the macro's: as a module, the runtime's sources have none)
#endif
    Recovery r;
    if (setjmp(r.jump) == 0) {
        r.role = RecoveryRole::handler;
        push_recovery(&r);
        make(from, out);
        pop_recovery(&r);
    } else if (!detail::fault_to_pending()) {
        refault();
    }
    if (left != nullptr) {
        *left = ctx().raised;
        if (*left != nullptr && !is_instance(*left, &Exception::descriptor))
            onward_if_raised();
        ctx().raised = nullptr;
        return;
    }
    if (raised()) {
        ctx().raised = nullptr;
        out = failed_text;
    }
}

void fault_staged(FaultKind kind)
{
    fault_at_sized(kind, staged_text.data(), staged_text.size(), SNAKEHEAD_RETURN_ADDRESS(), true);
}

void fault_staged_args(FaultKind kind, Object* args)
{
    fault_at_sized(kind, staged_text.data(), staged_text.size(), SNAKEHEAD_RETURN_ADDRESS(), true, args);
}

void raise_missing_key(const char* key)
{
#if defined(SNAKEHEAD_MCU)
    link_key_text();
#endif
    raise_key(box(str{std::string_view(key)}));
}

void fault_again(FaultKind kind, const char* text, std::size_t size, BaseException* e, bool uncatchable)
{
    staged_text.assign(text, size);
    next_fault_uncatchable = uncatchable;
    fault_at_sized(kind, staged_text.data(), staged_text.size(), SNAKEHEAD_RETURN_ADDRESS(), true, nullptr, e);
}

BaseException* detail::take_host_exception()
{
    Context& c = ctx();
    c.host_fault = false;
    BaseException* e = c.host_raised;
    c.host_raised = nullptr;
    if (e == nullptr) {
        e = c.host_fault_make != nullptr ? c.host_fault_make() : make<RuntimeError>();
        set_text_args(e, host_text.data(), host_text.size());
    }
    return e;
}

bool detail::host_left_()
{
    Context& c = ctx();
    if (c.raised != nullptr) {   // (the script code's own exception wins)
        clear_host();
        return false;
    }
    c.fault_object = take_host_exception();
    return true;
}

void detail::noraise_host_raised()
{
    const BaseException* e = take_host_exception();
    char text[200];
    detail::message(text, "a @noraise host method raised ", descriptor_of(e)->name);
    fatal(Fatal::host_contract, text);
}

void raise_from_host()
{
#if defined(SNAKEHEAD_DEBUG)
    if (ctx().raised != nullptr)
        fatal(Fatal::host_contract, "a host function raised while an exception was pending: it returns at once instead");
#endif
    BaseException* e = detail::take_host_exception();
    // an object raised before (handed on from a host entry) goes on as it is: no new __context__
    // and its first place kept, as CPython's exception passing a frame (a re-raise, RERAISE)
    if (load(e->raised_at) != nullptr) {
        detail::repend(e);
        return;
    }
    raise(e);
}

namespace {

// Debug builds: a host function raises once, then returns.
void expect_no_host_fault([[maybe_unused]] const Context& c)
{
#if defined(SNAKEHEAD_DEBUG)
    if (c.host_fault)
        fatal(Fatal::host_contract, "a host function raised twice: it raises once and returns at once");
#endif
}

}  // namespace

void host_raise(BaseException* e)
{
    Context& c = ctx();
    expect_no_host_fault(c);
    c.host_raised = e != nullptr ? detail::only_shaded(e) : nullptr;   // (a root; shaded, as a store into a root is)
    c.host_fault_make = nullptr;   // (no object: a RuntimeError with no message)
    host_text.clear();
    c.host_fault = true;
}

void reentry_failed()
{
    if (!raised())
        refault();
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
namespace {
std::string narrowed_type_text(detail::NarrowForm form, const char* name, const char* expected, const char* names, std::size_t index,
                               const char* object_name)
{
    std::string got;
    if (object_name != nullptr) {
        got = object_name;
    } else if (names != nullptr) {
        // the index-th of "int|str|NoneType"
        const char* p = names;
        for (std::size_t i = 0; i < index && *p != '\0'; ++p)
            if (*p == '|')
                ++i;
        const char* end = std::strchr(p, '|');
        got.assign(p, end != nullptr ? static_cast<std::size_t>(end - p) : std::strlen(p));
    } else {
        got = "another type";
    }
    std::string message;
    if (form == detail::NarrowForm::overload) {
        message = name;
        message += "() returned ";
        message += got == "NoneType" ? "None" : got;   // a value, not its type
        message += ", but the overload chosen for this call gives ";
        message += expected;
    } else {
        if (name != nullptr) {
            message = name;
            message += ": ";
        }
        message += "expected ";
        message += expected;
        message += ", got ";
        message += got;
    }
    return message;
}

std::string no_attribute_text(const Object* o, const char* attr)
{
    std::string message = "'";
    message += type_name(o);
    message += "' object has no attribute '";
    message += attr;
    message += "'";
    return message;
}
}  // namespace

void detail::raise_narrowed_type(NarrowForm form, const char* name, const char* expected, const char* names, std::size_t index,
                                 const char* object_name)
{
    const std::string text = narrowed_type_text(form, name, expected, names, index, object_name);
    raise_kind(FaultKind::TypeError, text.data(), text.size());
}

void detail::raise_no_attribute(const Object* o, const char* attr)
{
    const std::string text = no_attribute_text(o, attr);
    raise_kind(FaultKind::AttributeError, text.data(), text.size());
}

void detail::raise_none_used(const char* text)
{
    if (text == nullptr) raise_key_error(Any{});
    else raise_kind(FaultKind::TypeError, text, std::strlen(text));
}

void detail::raise_none_store(const char* attr)
{
    std::string text = "'NoneType' object has no attribute '";
    text += attr;
    text += "' and no __dict__ for setting new attributes";
    raise_kind(FaultKind::AttributeError, text.data(), text.size());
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
    fault_at_sized(FaultKind::AttributeError, staged_text.data(), staged_text.size(), at, true);
}

void fault_slice_size(std::int64_t given, std::int64_t positions)
{
    char text[120];
    const std::size_t n = detail::message(text, "attempt to assign sequence of size ", given, " to extended slice of size ", positions);
    staged_text.assign(text, n);
    fault_at_sized(FaultKind::ValueError, staged_text.data(), staged_text.size(), SNAKEHEAD_RETURN_ADDRESS(), true);
}

void fault_overflow()
{
    next_fault_uncatchable = true;   // (an int's 64 bits: CPython's int does not overflow; C9)
    fault_at(FaultKind::OverflowError, "integer overflow", SNAKEHEAD_RETURN_ADDRESS());
}

void detail::request_refused(std::uint64_t cpython_bytes)
{
    if (cpython_bytes > max_request)
        fault_at(FaultKind::MemoryError, "", SNAKEHEAD_RETURN_ADDRESS());
    fatal(Fatal::memory, "out of memory: a request larger than the heap can ever hold");
}

void fault_zero_division()
{
    fault_at(FaultKind::ZeroDivisionError, "division by zero", SNAKEHEAD_RETURN_ADDRESS());
}

void fault_float_division()
{
    fault_at(FaultKind::ZeroDivisionError, "division by zero", SNAKEHEAD_RETURN_ADDRESS());
}

void fault_float_range()
{
    // the C library's text, as CPython's PyErr_SetFromErrno takes it ("Numerical result out of
    // range" on glibc, "Result too large" on Windows)
#if defined(_WIN32)
    char why[96];
    strerror_s(why, sizeof why, ERANGE);
#else
    const char* why = std::strerror(ERANGE);
#endif
    char text[128];
    const std::size_t n = detail::message(text, "(", ERANGE, ", '", why, "')");
    fault_at_sized(FaultKind::OverflowError, text, n, SNAKEHEAD_RETURN_ADDRESS(), true);
}

void raise_float_range()
{
#if defined(_WIN32)
    char why[96];
    strerror_s(why, sizeof why, ERANGE);
#else
    const char* why = std::strerror(ERANGE);
#endif
    char text[128];
    const std::size_t n = detail::message(text, "(", ERANGE, ", '", why, "')");
    raise_kind(FaultKind::OverflowError, text, n);
}

// -- the native stack and the recursion limit (SPEC.md 4.3) ----------------------------------

namespace {

struct StackBounds {
    std::uintptr_t low = 0, high = 0;   // [low, high): both 0 where they are not known
    bool found = false;                 // looked up, or given by the host (set_stack)
};
thread_local StackBounds stack_bounds;

// The threads that may be running script code, for sys.setrecursionlimit() to reach. One of a
// WebAssembly program or of a board is alone.
#if defined(__EMSCRIPTEN__) || defined(SNAKEHEAD_MCU)
void list_thread() {}
void reach_threads() {}
#else
#if defined(__MINGW32__)   // (its library's mutex has no constexpr constructor)
snakehead::os::mutex listed_lock;
#else
constinit snakehead::os::mutex listed_lock;
#endif
constinit struct Listed* listed = nullptr;
struct Listed {
    Context* context = nullptr;   // null: not in the list
    Listed *next = nullptr, *prev = nullptr;
    bool ended = false;
    ~Listed()
    {
        ended = true;
        if (context == nullptr)
            return;
        std::lock_guard<snakehead::os::mutex> hold(listed_lock);
        (prev != nullptr ? prev->next : listed) = next;
        if (next != nullptr)
            next->prev = prev;
        context = nullptr;
    }
};
thread_local Listed listed_here;

void list_thread()
{
    Listed& l = listed_here;
    if (l.context != nullptr || l.ended) [[likely]]
        return;
    std::lock_guard<snakehead::os::mutex> hold(listed_lock);
    l.context = &ctx();
    l.next = listed;
    if (listed != nullptr)
        listed->prev = &l;
    listed = &l;
}

// Every other thread's next count goes to detail::count_slow()
void reach_threads()
{
    std::lock_guard<snakehead::os::mutex> hold(listed_lock);
    for (Listed* l = listed; l != nullptr; l = l->next)
        if (l->context != &ctx())
            l->context->stack_low.store(UINTPTR_MAX, std::memory_order_seq_cst);
}
#endif

// Counts from the limit under way, where it changed since this thread last looked. Sequentially
// consistent with reach_threads(): a thread that writes its stack_low after a reach, and so loses
// it, reads the new limit here.
void follow_limit(Context& c)
{
    const std::uint32_t now = depth_limit.load(std::memory_order_seq_cst);
    if (now != c.limit) [[unlikely]] {
        const std::uint32_t depth = depth_of(c);
        c.limit = now;
        set_depth(c, depth);
    }
}

// What stays free below the last activation: what the runtime calls between two tests, a raise and
// its traceback, a host function. A quarter of a small stack.
constexpr std::uintptr_t stack_margin = 256 << 10;

void find_stack(StackBounds& b)
{
    b = StackBounds{0, 0, true};
#if defined(_WIN32)
    ULONG_PTR low = 0, high = 0;
    GetCurrentThreadStackLimits(&low, &high);
    b.low = low;
    b.high = high;
#elif defined(__APPLE__)
    b.high = reinterpret_cast<std::uintptr_t>(pthread_get_stackaddr_np(pthread_self()));
    b.low = b.high - pthread_get_stacksize_np(pthread_self());
#elif defined(__linux__)
    // The first thread's stack ends where the kernel put the program's name (AT_EXECFN), the last thing on it but a
    // null word, and grows up to the limit set where the program started; without one (ulimit -s unlimited), to
    // 256 MiB here, so that an endless recursion ends. (pthread_getattr_np reads /proc/self/maps for the same.)
    if (getpid() == static_cast<pid_t>(syscall(SYS_gettid))) {
        rlimit most{};
        const char* const name = reinterpret_cast<const char*>(getauxval(AT_EXECFN));
        const long page = sysconf(_SC_PAGESIZE);
        if (name != nullptr && page > 0 && getrlimit(RLIMIT_STACK, &most) == 0) {
            const std::uintptr_t last = reinterpret_cast<std::uintptr_t>(name) + std::strlen(name) + 1 + sizeof(void*);
            const std::uintptr_t high = (last + static_cast<std::uintptr_t>(page) - 1) & ~(static_cast<std::uintptr_t>(page) - 1);
            const std::uintptr_t bytes = (std::min)(most.rlim_cur == RLIM_INFINITY ? std::uintptr_t{256} << 20 : static_cast<std::uintptr_t>(most.rlim_cur), high);
            // (another kernel may lay it out in another way: then as for any thread)
            if (const std::uintptr_t here = stack_address(); here < high && high - here < bytes) {
                b.high = high;
                b.low = high - bytes;
                return;
            }
        }
    }
    pthread_attr_t attr;
    if (pthread_getattr_np(pthread_self(), &attr) != 0)
        return;
    void* low = nullptr;
    std::size_t size = 0;
    if (pthread_attr_getstack(&attr, &low, &size) == 0) {
        b.low = reinterpret_cast<std::uintptr_t>(low);
        b.high = b.low + size;
        // the first thread's stack grows up to the limit set where the program started; without
        // one (ulimit -s unlimited), to 256 MiB here, so that an endless recursion ends
        rlimit most{};
        if (getpid() == static_cast<pid_t>(syscall(SYS_gettid)) && getrlimit(RLIMIT_STACK, &most) == 0) {
            const std::uintptr_t most_bytes = most.rlim_cur == RLIM_INFINITY ? std::uintptr_t{256} << 20 : most.rlim_cur;
            b.low = b.high - (std::min)(most_bytes, b.high);
        }
    }
    pthread_attr_destroy(&attr);
#endif
}

// What sys.getrecursionlimit() gives: the value set, also where the limit under way is lower.
std::atomic<std::uint32_t> limit_set{default_depth_limit};

}  // namespace

namespace {
// The thread's stack_low, from where its stack is now; the limit looked at
void set_stack_low(Context& c)
{
#if !defined(__EMSCRIPTEN__)
    StackBounds& b = stack_bounds;
    if (!b.found) [[unlikely]]
        find_stack(b);
    const std::uintptr_t here = stack_address();
    c.stack_low.store(b.low <= here && here < b.high ? b.low + (std::min)(stack_margin, (b.high - b.low) / 4) : 0, std::memory_order_seq_cst);
#endif
    follow_limit(c);
}
}  // namespace

std::uintptr_t detail::enter_stack()
{
    Context& c = ctx();
    const std::uintptr_t was = c.stack_low.load(std::memory_order_relaxed);
    list_thread();
    set_stack_low(c);
    return was;
}

void detail::leave_stack(std::uintptr_t was)
{
    Context& c = ctx();
    c.stack_low.store(was, std::memory_order_seq_cst);
    follow_limit(c);
}

bool detail::stack_short_slow(Context& c)
{
    if (c.stack_low.load(std::memory_order_relaxed) == UINTPTR_MAX)
        set_stack_low(c);
    return below_stack_low(c);
}

bool detail::count_slow(Context& c)
{
    const bool is_short = stack_short(c);
    follow_limit(c);
    if (!is_short && c.depth_left >= 0)
        return true;
    count_out(c);
    return false;
}

void set_stack(void* low, std::size_t size)
{
    const auto at = reinterpret_cast<std::uintptr_t>(low);
    stack_bounds = StackBounds{at, at + size, low != nullptr};
    if (ctx().recovery != nullptr)   // script code is under way: from here on
        set_stack_low(ctx());
}

extern "C" void snakehead_set_stack(void* low, unsigned long long size)
{
    set_stack(low, static_cast<std::size_t>(size));
}

Int sys::getrecursionlimit() { return static_cast<std::int64_t>(limit_set.load(std::memory_order_relaxed)); }

void sys::setrecursionlimit(Int n) { set_limit_at(n, depth_of(ctx())); }

void sys::set_limit_at(Int n, std::uint32_t depth)
{
    if (n < Int(INT_MIN) || n > Int(INT_MAX))
        return raise_kind(FaultKind::OverflowError, "Python int too large to convert to C int");
    const std::int64_t limit = n.value();
    if (limit < 1)
        return raise_kind(FaultKind::ValueError, "recursion limit must be greater or equal than 1");
    if (depth >= limit) {
        char text[128];
        const std::size_t size = detail::message(text, "cannot set the recursion limit to ", static_cast<int>(limit), " at the recursion depth ",
                                                 static_cast<unsigned>(depth), ": the limit is too low");
        return raise_kind(FaultKind::RecursionError, text, size);
    }
    const auto set = static_cast<std::uint32_t>(limit);
    limit_set.store(set, std::memory_order_relaxed);
#if defined(__EMSCRIPTEN__)
    depth_limit.store((std::min)(set, default_depth_limit), std::memory_order_seq_cst);
#else
    depth_limit.store(set, std::memory_order_seq_cst);
#endif
    follow_limit(ctx());
    reach_threads();
}

void fault_recursion()
{
    fault_at(FaultKind::RecursionError, "maximum recursion depth exceeded", SNAKEHEAD_RETURN_ADDRESS());
}

void refault()
{
    unwind();
}

bool detail::fault_uncatchable() { return uncatchable_fault; }

void detail::fault_replaced()
{
    Context& c = ctx();
    c.fault.pending = false;
    c.fault_object = nullptr;
    uncatchable_fault = false;
}

bool detail::fault_to_pending()
{
    Context& c = ctx();
    BaseException* e = c.fault_object;
    if (e == nullptr || uncatchable_fault)
        return false;   // on outward, to the host entry (after the cleanup, if any)
    c.fault.pending = false;
    c.fault_object = nullptr;
    c.raised = e;   // its __context__ was set when it was made
    locate(e, c.fault.address);
    return true;
}

namespace {

// str(e) of an exception whose argument is an int, for the report: past 4300 digits CPython's str()
// raises there, and the report says so
std::string int_message(const Int& v)
{
#if SNAKEHEAD_BIGINT
    if (!v.is_small()) {
        std::string text = bigint::to_decimal(v.word());
        if (raised()) {
            ctx().raised = nullptr;
            return "<exception str() failed>";
        }
        return text;
    }
#endif
    return to_text(v);
}

}  // namespace

std::string detail::uncaught_message(const BaseException* e)
{
    std::string text = descriptor_of(e)->name;
    if (e->args_ == nullptr)
        return text;
    const auto* args = static_cast<const ListObject<Any>*>(e->args_);
    if (args->items.size() != 1)
        return text;   // (str() of a tuple of Any: E3)
    const Any& a = detail::ListSlot<Any>::get(args->items[0]);
    const bool key = is_instance(e, &KeyError::descriptor);
    std::string arg;
    if (any_is_str(a))
        arg = key ? std::string(repr(unbox_str(a)).view()) : std::string(unbox_str(a).view());
    else if (any_is_bool(a))
        arg = unbox_bool(a) ? "True" : "False";
    else if (any_is_int(a))
        arg = int_message(unbox_int(a));
    else if (any_is_float(a))
        arg = to_text(unbox_float(a));
    else if (a.is_none())
        arg = "None";
    else
        return text;
    if (arg.empty())
        return text;   // CPython: the type alone when str(e) is empty
    return text + ": " + arg;
}

// repr(a), as any_repr_into writes it (dynamic code's repr() and str() on the C++ path)
std::string any_repr_text(const Any& a)
{
    std::string out;
    any_repr_into(out, a);
    return out;
}

std::string any_object_str(const Any& a)
{
    std::string out;
    if (object_text_into(out, a, true) == 0)
        any_repr_into(out, a);
    return out;
}

}  // namespace snakehead

// The host's C API (snakehead/host.h).
namespace {

// The built-in classes a host may name in snakehead_host_fault: every class of CPython's
// hierarchy the runtime has (exceptions.hpp), each with a function that makes one; not
// GeneratorExit, which only close() delivers.
struct NamedClass {
    const char* name;
    snakehead::BaseException* (*make)();
};
template <class E>
snakehead::BaseException* make_named() { return snakehead::make<E>(); }
#define SNAKEHEAD_NAMED(Name) {#Name, &make_named<snakehead::Name>},
constexpr NamedClass named_classes[] = {
    SNAKEHEAD_NAMED(BaseException) SNAKEHEAD_NAMED(Exception)
    SNAKEHEAD_NAMED(KeyboardInterrupt) SNAKEHEAD_NAMED(SystemExit) SNAKEHEAD_NAMED(ArithmeticError)
    SNAKEHEAD_NAMED(FloatingPointError) SNAKEHEAD_NAMED(OverflowError) SNAKEHEAD_NAMED(ZeroDivisionError)
    SNAKEHEAD_NAMED(AssertionError) SNAKEHEAD_NAMED(AttributeError) SNAKEHEAD_NAMED(BufferError)
    SNAKEHEAD_NAMED(EOFError) SNAKEHEAD_NAMED(ImportError) SNAKEHEAD_NAMED(ModuleNotFoundError)
    SNAKEHEAD_NAMED(LookupError) SNAKEHEAD_NAMED(IndexError) SNAKEHEAD_NAMED(KeyError)
    SNAKEHEAD_NAMED(MemoryError) SNAKEHEAD_NAMED(NameError) SNAKEHEAD_NAMED(UnboundLocalError)
    SNAKEHEAD_NAMED(OSError) SNAKEHEAD_NAMED(BlockingIOError) SNAKEHEAD_NAMED(ChildProcessError)
    SNAKEHEAD_NAMED(ConnectionError) SNAKEHEAD_NAMED(BrokenPipeError) SNAKEHEAD_NAMED(ConnectionAbortedError)
    SNAKEHEAD_NAMED(ConnectionRefusedError) SNAKEHEAD_NAMED(ConnectionResetError) SNAKEHEAD_NAMED(FileExistsError)
    SNAKEHEAD_NAMED(FileNotFoundError) SNAKEHEAD_NAMED(InterruptedError) SNAKEHEAD_NAMED(IsADirectoryError)
    SNAKEHEAD_NAMED(NotADirectoryError) SNAKEHEAD_NAMED(PermissionError) SNAKEHEAD_NAMED(ProcessLookupError)
    SNAKEHEAD_NAMED(TimeoutError) SNAKEHEAD_NAMED(ReferenceError) SNAKEHEAD_NAMED(RuntimeError)
    SNAKEHEAD_NAMED(NotImplementedError) SNAKEHEAD_NAMED(PythonFinalizationError) SNAKEHEAD_NAMED(RecursionError)
    SNAKEHEAD_NAMED(StopAsyncIteration) SNAKEHEAD_NAMED(StopIteration) SNAKEHEAD_NAMED(SyntaxError)
    SNAKEHEAD_NAMED(IndentationError) SNAKEHEAD_NAMED(TabError) SNAKEHEAD_NAMED(SystemError)
    SNAKEHEAD_NAMED(TypeError) SNAKEHEAD_NAMED(ValueError) SNAKEHEAD_NAMED(UnicodeError)
    SNAKEHEAD_NAMED(UnicodeDecodeError) SNAKEHEAD_NAMED(UnicodeEncodeError) SNAKEHEAD_NAMED(UnicodeTranslateError)
    SNAKEHEAD_NAMED(Warning) SNAKEHEAD_NAMED(BytesWarning) SNAKEHEAD_NAMED(DeprecationWarning)
    SNAKEHEAD_NAMED(EncodingWarning) SNAKEHEAD_NAMED(FutureWarning) SNAKEHEAD_NAMED(ImportWarning)
    SNAKEHEAD_NAMED(PendingDeprecationWarning) SNAKEHEAD_NAMED(ResourceWarning) SNAKEHEAD_NAMED(RuntimeWarning)
    SNAKEHEAD_NAMED(SyntaxWarning) SNAKEHEAD_NAMED(UnicodeWarning) SNAKEHEAD_NAMED(UserWarning)
};
#undef SNAKEHEAD_NAMED

void host_fault_of(snakehead::BaseException* (*make)(), const char* text, std::size_t size)
{
    snakehead::Context& c = snakehead::ctx();
#if defined(SNAKEHEAD_MCU)
    snakehead::link_key_text();   // (it may name KeyError)
#endif
    snakehead::expect_no_host_fault(c);
    c.host_fault_make = make;
    snakehead::host_text.assign(text, size);
    c.host_raised = nullptr;
    c.host_fault = true;
}

}  // namespace

extern "C" void snakehead_host_fault(const char* kind, const char* text, std::size_t size)
{
    snakehead::BaseException* (*make)() = &make_named<snakehead::RuntimeError>;
    for (const NamedClass& n : named_classes)
        if (std::strcmp(n.name, kind) == 0)
            make = n.make;
    host_fault_of(make, text, size);
}

namespace snakehead::detail {

// (each with its own class, not by its name: the table of names links every exception class, 13 KB)
void host_arg_too_big()
{
    static const char text[] = "int too big to convert";
    if (!ctx().host_fault)   // the first argument that does not convert
        host_fault_of(&make_named<OverflowError>, text, sizeof text - 1);
}

void host_index_too_big()
{
    static const char text[] = "cannot fit 'int' into an index-sized integer";
    if (!ctx().host_fault)
        host_fault_of(&make_named<IndexError>, text, sizeof text - 1);
}

void host_index_out_of_range()
{
    static const char text[] = "list index out of range";
    if (!ctx().host_fault)   // (the container's len() may have raised)
        host_fault_of(&make_named<IndexError>, text, sizeof text - 1);
}

}  // namespace snakehead::detail

extern "C" void snakehead_host_raise(void* exception)
{
    snakehead::host_raise(static_cast<snakehead::BaseException*>(exception));
}

extern "C" int snakehead_stopped(void)
{
    return static_cast<int>(snakehead::stopped());
}

extern "C" void snakehead_restart(void)
{
    snakehead::restart();
}
