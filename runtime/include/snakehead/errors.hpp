// Snakehead runtime, errors: faults, the recovery stack and the context's error state, the
// guards that hide setjmp (try_finally, try_, with_, guarded_call, guarded_loop) and the
// entries (run_main, run_host). Included by core.hpp (before int.hpp, which faults), not on its
// own: the macros and the standard headers are its. The code is core.hpp's, moved here.
#pragma once

SNAKEHEAD_EXPORT namespace snakehead {

// -- faults ------------------------------------------------------------------------------
//
// A fault is reported where it happened by the return address of the fault
// function: the checks are inlined into the generated function, so that
// address is inside it, and debug information (and later the compiler's source
// map) turns it into a C++ and a Python line. No location is passed at the
// check, which keeps `a + b` and `xs[i]` plain.

enum class FaultKind : std::uint8_t {
    IndexError,
    KeyError,
    ZeroDivisionError,
    OverflowError,
    AssertionError,
    RecursionError,
    MemoryError,
    ValueError,
    RuntimeError,   // a dict changed size during iteration
    TypeError,      // ord() of a string whose length is not 1
    AttributeError, // a field tested `is not None` that is None again where it is read
    NotImplementedError, // an abstract method's body (raise NotImplementedError, or `...`)
    NameError,      // a module variable read where the module's top left it unassigned
    UnicodeDecodeError,  // bytes.decode() of bytes the codec rejects
    UnicodeEncodeError,  // str.encode() of a character the codec cannot take
    Uncaught,       // a user exception that reached a host entry (fault_name: its type)
};

[[noreturn]] SNAKEHEAD_COLD void fault(FaultKind kind, const char* message);
// A fault whose message is made at the fault (a KeyError's key); the text is copied.
[[noreturn]] SNAKEHEAD_COLD void fault_message(FaultKind kind, const char* text, std::size_t size);
// fault_built's two steps: the message is copied into the runtime (any length), then raised.
void fault_stage(const char* text, std::size_t size);
[[noreturn]] SNAKEHEAD_COLD void fault_staged(FaultKind kind);

// A fault whose message is built as a std::string (or anything with data() and size()) by
// build(): the message is copied out and destroyed before the fault's longjmp, which must
// not skip a destructor (specification 4.3). Inline, so the fault is located at the caller.
template <class Build>
[[noreturn]] SNAKEHEAD_INLINE void fault_built(FaultKind kind, Build build)
{
    {
        const auto message = build();
        fault_stage(message.data(), message.size());
    }
    fault_staged(kind);
}
[[noreturn]] SNAKEHEAD_COLD void fault_index(std::int64_t index, std::int64_t length);
[[noreturn]] SNAKEHEAD_COLD void fault_store_index(std::int64_t index, std::int64_t length);
[[noreturn]] SNAKEHEAD_COLD void fault_overflow();
// xs[a:b:c] = ys with len(ys) not the slice's length (ValueError, CPython's message)
[[noreturn]] SNAKEHEAD_COLD void fault_slice_size(std::int64_t given, std::int64_t positions);
[[noreturn]] SNAKEHEAD_COLD void fault_zero_division();
[[noreturn]] SNAKEHEAD_COLD void fault_float_division();   // ZeroDivisionError for a float divisor
[[noreturn]] SNAKEHEAD_COLD void fault_recursion();
[[noreturn]] void refault();   // go on outward after a cleanup
const char* fault_name();      // "IndexError", or the type of an uncaught user exception
// After script code under a host entry returned: true when it left a user exception
// pending, which becomes the entry's fault (Uncaught) and is pending no longer, so it
// cannot surface in later script code. guarded_call and guarded_loop call it.
bool entry_uncaught();

// -- recovery points ---------------------------------------------------------------------

// A record on the runtime's recovery stack. A fault jumps to the innermost
// record, popping it: a cleanup record runs its cleanup and calls refault(); a
// host-entry record returns "faulted" to the host. Generated code does not use
// these directly; the guards below do.
struct Recovery {
    std::jmp_buf jump;
    Recovery* outer = nullptr;
    std::uint32_t depth = 0;          // the recursion depth to go back to
    std::uint32_t script_depth = 0;   // the host entries under way, to go back to
    std::uint64_t host_calls = 0;     // the host calls under way when it was pushed
};

struct BaseException;

// FaultInfo and Context have no default member initializers: the one Context of each thread
// (below) spells out its first values, since MSVC constant-initializes a thread_local only of a
// type without them (otherwise every access checks an on-demand initialization).
struct FaultInfo {
    FaultKind kind;
    const char* message;
    void* address;   // the return address of the fault function
    // Set from a fault until a host entry catches it: a fault while it is set (in a cleanup
    // on the way out) replaces it, and the first becomes the report's context, as CPython's
    // "During handling of the above exception".
    bool pending;
    bool has_context;
    FaultKind context_kind;
    void* context_address;
};

struct Descriptor;

struct Context {
    Recovery* recovery;    // innermost record
    BaseException* raised; // the pending user exception
    FaultInfo fault;       // the fault being unwound
    std::uint32_t depth;   // calls of recursive functions under way
    std::uint32_t depth_limit;
    std::uint64_t allocations;   // objects allocated so far (host_call compares it)
    // Host functions under way, called from script code (host_call): a fault must not unwind
    // past one, since the host's frames would be jumped over (4.3); unwind() checks.
    std::uint64_t host_calls;
    // A fault a host function reported (snakehead_host_fault, snakehead/host.h): its caller raises it
    // when the host function returns, so no frame of the host is jumped over.
    bool host_fault;
    FaultKind host_fault_kind;
};
// The heap's state is the collector's (snakehead::gc): the host entries under way are its unrooted
// frames (script_depth(): 0 at an idle point, where it may run, specification 5), whether a
// finalizer runs is snakehead::gc::in_finalizer(), and the type of the object make() is building
// (5.2 A1) is snakehead::gc::constructing().

// The runtime context of the calling thread, reached without a call: the allocator's fast path
// and the recursion guard read it inline. One per thread (S1): script code runs on a
// thread under its host entries, and between them nothing is under way (depth 0), so a worker
// thread runs script code with a context of its own. Root tracers a static initializer adds
// stay on the default heap (snakehead::gc::default_heap()) and read the context of the thread that
// collects it. Defined here, constant-initialized, so that every translation unit sees its
// initializer (MSVC guards each access to an extern thread_local of class type).
inline constinit thread_local Context context = {
    .recovery = nullptr,
    .raised = nullptr,
    .fault = {FaultKind::IndexError, nullptr, nullptr, false, false, FaultKind::IndexError, nullptr},
    .depth = 0,
    .depth_limit = 1000,
    .allocations = 0,
    .host_calls = 0,
    .host_fault = false,
    .host_fault_kind = FaultKind::RuntimeError,
};
SNAKEHEAD_INLINE Context& ctx() { return context; }

inline void push_recovery(Recovery* r)
{
    Context& c = ctx();
    r->outer = c.recovery;
    r->depth = c.depth;
    r->script_depth = snakehead::gc::unrooted_frames();
    r->host_calls = c.host_calls;
    c.recovery = r;
}

// 0 at an idle point: no script code is running under a host entry.
inline std::uint32_t script_depth() { return snakehead::gc::unrooted_frames(); }

[[noreturn]] SNAKEHEAD_COLD void fault_from_host();   // the fault a host function reported

namespace detail {

// After a host call: a fault the host reported is raised here, in the generated function (this
// is inlined there), so the report names the line of the call.
SNAKEHEAD_INLINE void host_returned(Context& c)
{
    --c.host_calls;
    if (c.host_fault) [[unlikely]]
        fault_from_host();
}

[[noreturn]] SNAKEHEAD_COLD void host_allocated();   // a host function allocated without @allocates

}  // namespace detail

// Generated code calls a host function through these: while it runs, a fault in script code
// it calls must come back to a host entry the host pushed itself (a host function that can
// re-enter script code is marked @reenters and does), not jump over the host's frames; a fault
// the host reports is raised when it returns. host_call also checks that the host function
// allocated nothing on the script heap (realtime code may call it); a function marked
// @allocates, or @reenters (the script code it runs may allocate), goes through
// host_call_allocating.
template <class F, class... A>
SNAKEHEAD_INLINE decltype(auto) host_call_allocating(F&& f, A&&... a)
{
    Context& c = ctx();
    ++c.host_calls;
    if constexpr (std::is_void_v<std::invoke_result_t<F, A...>>) {
        f(std::forward<A>(a)...);
        detail::host_returned(c);
    } else {
        decltype(auto) result = f(std::forward<A>(a)...);
        detail::host_returned(c);
        return result;
    }
}

template <class F, class... A>
SNAKEHEAD_INLINE decltype(auto) host_call(F&& f, A&&... a)
{
    Context& c = ctx();
    const std::uint64_t allocations = c.allocations;
    ++c.host_calls;
    if constexpr (std::is_void_v<std::invoke_result_t<F, A...>>) {
        f(std::forward<A>(a)...);
        if (c.allocations != allocations) [[unlikely]]
            detail::host_allocated();
        detail::host_returned(c);
    } else {
        decltype(auto) result = f(std::forward<A>(a)...);
        if (c.allocations != allocations) [[unlikely]]
            detail::host_allocated();
        detail::host_returned(c);
        return result;
    }
}

// A host class's virtual method, called from script code (specification 5.2 B18) as
// `host_method_virtual([](const auto& o, auto... a) { return o->name(a...); }, receiver, args...)`:
// the call may land in a script class's override, which may fault or allocate, so it is neither
// counted nor checked for allocations; a fault the host's own implementation reported is raised
// when it returns, at the line of the call. (A non-virtual method goes through host_call, with
// the same kind of function: B17.)
template <class F, class... A>
SNAKEHEAD_INLINE decltype(auto) host_method_virtual(F&& f, A&&... a)
{
    Context& c = ctx();
    if constexpr (std::is_void_v<std::invoke_result_t<F, A...>>) {
        f(std::forward<A>(a)...);
        if (c.host_fault) [[unlikely]]
            fault_from_host();
    } else {
        decltype(auto) result = f(std::forward<A>(a)...);
        if (c.host_fault) [[unlikely]]
            fault_from_host();
        return result;
    }
}
inline void pop_recovery(Recovery* r)
{
    ctx().recovery = r->outer;
}

// The compiler declares one at the entry of each function on a recursive cycle
// (`snakehead::recursion_guard depth;`): past ctx().depth_limit nested calls it
// faults with RecursionError. A fault does not run the destructor; the recovery
// point it lands on puts the depth back instead.
class recursion_guard {
public:
    SNAKEHEAD_INLINE recursion_guard() : c_(ctx())
    {
        if (++c_.depth > c_.depth_limit) [[unlikely]]
            fault_recursion();
    }
    SNAKEHEAD_INLINE ~recursion_guard() { --c_.depth; }
    recursion_guard(const recursion_guard&) = delete;
    recursion_guard& operator=(const recursion_guard&) = delete;

private:
    Context& c_;
};

// A traceback of the fault being unwound, in CPython's form: the Python file,
// line and source from the source map (<program>.snkmap beside the executable)
// and the generated C++ line from debug information; less without them.
void fault_report(char* out, std::size_t size);

// What the collector reported as a status, as the program's end or a fault: running out of
// memory is a MemoryError fault; a finalizer's misuse, a header in the wrong place and a missed
// mark (test mode) stop the program.
[[noreturn]] SNAKEHEAD_COLD void gc_failed(snakehead::gc::Status status);
// make<T> found T's Object part elsewhere than detail::object_offset<T>: stops the program.
[[noreturn]] SNAKEHEAD_COLD void object_layout_fatal();
// A finalizer did what it may not (debug builds): stops the program.
[[noreturn]] SNAKEHEAD_COLD void finalizer_misuse(const char* what);

// The exception is pending; its first raise is remembered (not inlined: the return address
// is the raise statement in the generated code).
SNAKEHEAD_NOINLINE void raise(BaseException* e);
inline bool raised() { return ctx().raised != nullptr; }

template <class T>
bool raised_is()
{
    BaseException* e = ctx().raised;
    return e != nullptr && is_instance(e, &T::descriptor);
}

// The pending exception, which is no longer pending (an `except` that caught it).
template <class T = BaseException>
T* take_raised()
{
    BaseException* e = ctx().raised;
    ctx().raised = nullptr;
    return static_cast<T*>(e);
}

// -- guards: the setjmp is here, not in generated code -----------------------------------
//
// A function that calls setjmp must still be running when longjmp comes back,
// which holds for these: the body runs inside them. Locals of the generated
// function are captured by reference, so they are in memory and current after
// a longjmp (C leaves only non-volatile locals of the setjmp caller itself
// indeterminate).

// try: body()  finally: cleanup()
// The cleanup runs after a normal exit, after a user exception (which stays
// pending unless the cleanup raises its own), and after a fault (which then
// goes on outward).
template <class Body, class Cleanup>
SNAKEHEAD_NOINLINE void try_finally(Body&& body, Cleanup&& cleanup)
{
    Recovery r;
    if (setjmp(r.jump) != 0) {
        cleanup();
        refault();
    }
    push_recovery(&r);
    body();
    pop_recovery(&r);
    BaseException* pending = take_raised();
    cleanup();
    if (pending != nullptr && !raised())
        raise(pending);
}

// The clauses of snakehead::try_: except<T>(handler), otherwise(body) for `else`,
// and finally(cleanup).
template <class T, class F>
struct Except {
    F handler;
};
template <class F>
struct Otherwise {
    F body;
};
template <class F>
struct Finally {
    F cleanup;
};

// except T as e: handler(e)    (except BaseException catches every user exception)
template <class T, class F>
Except<T, std::decay_t<F>> except(F&& handler)
{
    return {std::forward<F>(handler)};
}

// else: body()
template <class F>
Otherwise<std::decay_t<F>> otherwise(F&& body)
{
    return {std::forward<F>(body)};
}

// finally: cleanup()
template <class F>
Finally<std::decay_t<F>> finally(F&& cleanup)
{
    return {std::forward<F>(cleanup)};
}

namespace detail {

template <class C>
bool run_except(C&) { return false; }
template <class T, class F>
bool run_except(Except<T, F>& clause)
{
    if (!raised_is<T>())
        return false;
    clause.handler(take_raised<T>());
    return true;
}

template <class C>
void run_otherwise(C&) {}
template <class F>
void run_otherwise(Otherwise<F>& clause) { clause.body(); }

template <class C>
void run_finally(C&) {}
template <class F>
void run_finally(Finally<F>& clause) { clause.cleanup(); }

template <class C>
inline constexpr bool is_finally = false;
template <class F>
inline constexpr bool is_finally<Finally<F>> = true;

}  // namespace detail

// try: body()  except ...: ...  else: ...  finally: ...
// The body returns early after a call that raised (`if (snakehead::raised()) return;`).
// The first except clause whose type matches takes the exception; one no clause
// matches stays pending and propagates, after the finally. With a finally the
// whole statement is a cleanup region, so the cleanup also runs after a fault.
template <class Body, class... Clauses>
void try_(Body&& body, Clauses... clauses)
{
    auto statement = [&] {
        body();
        if (raised())
            (detail::run_except(clauses) || ...);
        else
            (detail::run_otherwise(clauses), ...);
    };
    if constexpr ((detail::is_finally<Clauses> || ...))
        try_finally(statement, [&] { (detail::run_finally(clauses), ...); });
    else
        statement();
}

// A generator's resumption inside a `try`/`finally`: body() runs the stretch up to
// the next yield; cleanup() (the finally) runs only if the body unwinds, by a
// fault (which then goes on outward) or by a user exception (which stays
// pending). Reaching a yield does not run it: the generator runs the finally
// itself when the try ends, or when it is closed.
template <class Body, class Cleanup>
SNAKEHEAD_NOINLINE void finally_on_unwind(Body&& body, Cleanup&& cleanup)
{
    Recovery r;
    if (setjmp(r.jump) != 0) {
        cleanup();
        refault();
    }
    push_recovery(&r);
    body();
    pop_recovery(&r);
    if (raised()) {
        BaseException* pending = take_raised();
        cleanup();
        if (!raised())
            raise(pending);
    }
}

// A generator's resumption inside a region whose body has a yield (a try, a with, or a for
// loop over a generator that closes): body() runs the region's body to its next yield and
// returns true there, or false when the body ended (normally, by return, break or continue,
// or with a user exception pending, which the generator acts on after this). cleanup() (the
// finally, __exit__, the inner generator's close()) runs here only if a fault unwinds the
// body, which then goes on outward.
template <class Body, class Cleanup>
SNAKEHEAD_NOINLINE bool cleanup_on_fault(Body&& body, Cleanup&& cleanup)
{
    Recovery r;
    if (setjmp(r.jump) != 0) {
        cleanup();
        refault();
    }
    push_recovery(&r);
    const bool yielded = body();
    pop_recovery(&r);
    return yielded;
}

// After a generator's finally, which ran with the exception leaving its try taken into
// `held`: that exception is pending again, unless the finally raised its own. True when an
// exception is pending.
inline bool after_finally(BaseException*& held)
{
    if (held != nullptr && !raised())
        raise(held);
    held = nullptr;
    return raised();
}

// The end of a generator's with block whose body has a yield: __exit__ gets the exception
// leaving the block (pending, or nullptr), and its true return suppresses it. True when an
// exception is pending.
template <class Manager>
bool exit_with(Manager* manager)
{
    BaseException* pending = take_raised();
    const bool suppress = manager->exit_(pending);
    if (pending != nullptr && !suppress && !raised())
        raise(pending);
    return raised();
}

// The same, telling whether __exit__ suppressed an exception: a return, break or continue
// that a finally in the block cancelled by raising stays cancelled.
template <class Manager>
bool exit_with(Manager* manager, bool& suppressed)
{
    BaseException* pending = take_raised();
    const bool suppress = manager->exit_(pending);
    suppressed = pending != nullptr && suppress;
    if (pending != nullptr && !suppress && !raised())
        raise(pending);
    return raised();
}

// with manager as value: body(value)
// __exit__ gets the user exception leaving the block, or nullptr (also for a
// fault, which has no exception object in step 0); its true return suppresses
// a user exception, never a fault.
namespace detail {

// with_ after __enter__: run() under a cleanup region that calls __exit__.
template <class Manager, class Run>
SNAKEHEAD_NOINLINE bool with_entered(Manager* manager, Run&& run)
{
    if (raised())
        return false;
    Recovery r;
    if (setjmp(r.jump) != 0) {
        manager->exit_(nullptr);
        refault();
    }
    push_recovery(&r);
    run();
    pop_recovery(&r);
    BaseException* pending = take_raised();
    const bool suppress = manager->exit_(pending);
    if (pending != nullptr && !suppress && !raised())
        raise(pending);
    return pending != nullptr && suppress;
}

}  // namespace detail

// __enter__ may return a value (bound by `as`) or nothing; the body takes the value when it
// binds one (`with m as v`), nothing otherwise (`with m:`). True when __exit__ suppressed an
// exception: a return, break or continue that a finally in the block cancelled by raising
// stays cancelled.
template <class Manager, class Body>
bool with_(Manager* manager, Body&& body)
{
    if constexpr (std::is_void_v<decltype(manager->enter_())>) {
        manager->enter_();
        return detail::with_entered(manager, [&] { body(); });
    } else {
        auto value = manager->enter_();
        return detail::with_entered(manager, [&] {
            if constexpr (std::is_invocable_v<Body&, decltype(value)&>)
                body(value);
            else
                body();
        });
    }
}

// For the host: run f(); true if it faulted (the fault was caught here, the
// host reports it).
template <class F>
SNAKEHEAD_NOINLINE bool guarded_call(F&& f)
{
    Recovery r;
#if defined(SNAKEHEAD_DEBUG)
    if (snakehead::gc::in_finalizer()) [[unlikely]]
        finalizer_misuse("runs script code");
#endif
    if (setjmp(r.jump) != 0) {
        ctx().fault.pending = false;
        return true;
    }
    push_recovery(&r);
    snakehead::gc::set_unrooted_frames(snakehead::gc::unrooted_frames() + 1);
    f();
    snakehead::gc::set_unrooted_frames(snakehead::gc::unrooted_frames() - 1);
    pop_recovery(&r);
    return entry_uncaught();
}

// For the host: body(i) for i in [0, count) under one recovery point; after a
// fault in body(i), on_fault(i) runs and the loop goes on with i + 1.
template <class Body, class OnFault>
SNAKEHEAD_NOINLINE void guarded_loop(std::int64_t count, Body&& body, OnFault&& on_fault)
{
    volatile std::int64_t i = 0;   // a local of the setjmp caller, read after longjmp
    Recovery r;
    if (setjmp(r.jump) != 0) {
        ctx().fault.pending = false;
        on_fault(static_cast<std::int64_t>(i));
        i = i + 1;
    }
    push_recovery(&r);
    snakehead::gc::set_unrooted_frames(r.script_depth + 1);   // again after a fault, which restored it
    for (; i < count; i = i + 1) {
        body(static_cast<std::int64_t>(i));
        if (entry_uncaught())
            on_fault(static_cast<std::int64_t>(i));
    }
    snakehead::gc::set_unrooted_frames(r.script_depth);
    pop_recovery(&r);
}

// The entry of a stand-alone program: a fault or an uncaught user exception
// ends it the way an uncaught exception ends a CPython program (exit status 1).
int run_main(void (*body)(), int argc, char** argv);

// The entry of a host's own program (a driver): sys.argv is set and body runs at script depth
// 0, so it may collect between the host entries it makes (guarded_call, guarded_loop).
int run_host(void (*body)(), int argc, char** argv);

}  // namespace snakehead
