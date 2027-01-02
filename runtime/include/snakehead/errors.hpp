// SPDX-License-Identifier: MIT
// Snakehead runtime, errors: fatal errors, the kinds of the runtime's own exceptions, the context's
// error state, the depth count, the guards (try_finally, try_, with_) and the host entries (enter,
// enter_each, guarded_call, guarded_loop, run_main, run_host). Included by core.hpp (before int.hpp,
// which raises), not on its own: the macros and the standard headers are its. The exception classes
// are exceptions.hpp's.
//
// An operation that fails makes the exception object of CPython's class, leaves it pending and
// returns; its caller tests (docs/design/exceptions.md). Nothing jumps but a fatal error (4.4), to
// the innermost host entry, past every guard: no cleanup runs.
#pragma once

SNAKEHEAD_EXPORT namespace snakehead {

struct Object;
struct BaseException;
struct RunningLink;    // (generators.hpp)
struct Traceback;
struct Function;
struct Descriptor;
class Any;

// A runtime function that can raise (leave an exception pending and return) says so in its
// declaration, so that a review or a script can find a caller that does not test (COMPILER.md,
// "Exceptions", question 1, rule 3). It expands to nothing.
#define SNAKEHEAD_RAISES

// -- fatal errors (specification 4.4) -------------------------------------------------------
//
// Not an exception: no except, finally or __exit__ runs after one. Stand-alone (under run_main)
// the program ends with status 1 for every kind, as for an uncaught exception;
// under a host, the innermost host entry returns "stopped" with the kind, and every
// later entry returns it at once without running script code until the host calls restart().
// With a host function's frames between the stop and that entry, which a jump may not cross
// (5.2 I3), the process ends with status 1 too.
enum class Fatal : std::uint8_t {
    none = 0,
    memory = 1,          // the heap ran out (4.3)
    native_stack = 2,    // the native stack ran out (4.3)
    host_contract = 3,   // a host broke its contract (5.2), or the runtime's own invariant broke
    value = 4,           // a value the subset cannot represent (4.3): an int read as a narrower one
};

// Writes "fatal: <text>" (flushing stdout first) and stops as above.
[[noreturn]] SNAKEHEAD_COLD void fatal(Fatal kind, const char* text);
// Ends the process with status 1 (every kind), the report already written: where a
// fatal error cannot be handed to a host (a job's thread, for now).
[[noreturn]] SNAKEHEAD_COLD void fatal_exit(Fatal kind);

// -- the runtime's own exceptions ------------------------------------------------------------
//
// The classes the runtime's operations raise, by a number each (raise_kind, fault_class).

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
    LookupError,    // a codec named when the program runs that is unknown, or an unknown error handler
    BufferError,    // the length of a bytearray or an array changed while its buffer is lent
};

// KeyError with these args (the tuple of the key), pending; the key's text is kept with it (dict.hpp).
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_key_with_text(const char* text, std::size_t size, Object* args);
// A TypedDict's key it does not have (core.hpp's key_check, del_key): KeyError(key), as CPython's,
// raised (pending).
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_missing_key(const char* key);
// The text of a message for the report, which make() writes into out from the value at from; what
// CPython's report says where making it raises ("<exception str() failed>"), as nothing is raised
// here. With `raised`, the exception itself instead (null where there was none; `out` is then
// unchanged): an Exception alone, as `except Exception`: a KeyboardInterrupt or a SystemExit stays pending.
SNAKEHEAD_COLD void report_text(void (*make)(const void* from, std::string& out), const void* from, std::string& out,
                                BaseException** raised = nullptr);

// xs[a:b:c] = ys with len(ys) not the slice's length (ValueError, CPython's message)
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_slice_size(std::int64_t given, std::int64_t positions);
// The raises int.hpp's operations use (exceptions.hpp declares them with the rest of
// the family; errors.cpp): ZeroDivisionError("division by zero"), E(text) of a kind, and a float
// result out of range (OverflowError, CPython's errno form, two args: 34, strerror(ERANGE)).
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_zero_division();
// The element reads and stores that say whether they failed (item(), put()): a list's index past either
// end, read and stored.
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_index_error();
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_store_index();
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_kind(FaultKind kind, const char* text);
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_kind(FaultKind kind, const char* text, std::size_t size);
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_float_range();
// The class of the exception that left the last host entry ("IndexError"), and what str() gives for it
const char* fault_name();
// After script code under a host entry returned: true when it left an exception pending, which is the
// entry's (fault_exception()) and pending no longer, so that it cannot surface in later script code.
bool entry_uncaught();

// The parts of an exception the guards read, for code that comes before the class
// (exceptions.hpp): type(e) and e.__traceback__, null for a null e.
const Descriptor* exception_type(const BaseException* e);
Traceback* exception_traceback(const BaseException* e);
// e.__traceback__ as a script reads it (SPEC.md 4.2), and the traceback an __exit__ gets: one
// entry per frame of user code. Null for none.
Traceback* exception_traceback_read(BaseException* e);
// The traceback entry of a frame the pending exception passes (exceptions.hpp).
SNAKEHEAD_COLD void tb_here(const Function* f, std::int32_t line);
// The same for code that the compiler put in the place of its call (SNK_IN, check.hpp; TakenIn, exceptions.hpp)
struct TakenIn;
SNAKEHEAD_COLD void tb_here(const Function* f, const TakenIn* at);

// -- recovery points ---------------------------------------------------------------------

// The record of a host entry, innermost first on the context's stack: where a fatal error goes, and
// what it puts back there. Generated code has none.
struct Recovery {
    std::jmp_buf jump;
    Recovery* outer = nullptr;
    std::uint32_t depth = 0;          // the recursion depth to go back to, where it is counted
    std::int32_t level = 0;           // Context::level, to go back to
    std::uint32_t script_depth = 0;   // the host entries under way, to go back to
    std::uint64_t host_calls = 0;     // the host calls under way when it was pushed
    BaseException* handling = nullptr;   // the exception being handled, to go back to
    RunningLink* running = nullptr;      // the innermost generator running when it was pushed
    std::uint32_t repr_level = 0;        // the reprs under way (repr_guard) when it was pushed
    void* shadow_frames = nullptr;       // the shadow stack's innermost frame, to go back to
    bool is_main = false;               // run_main's entry: a fatal error there ends the program
};

// What guards a recursion (SPEC.md 4.3). Where the native stack can be read, the stack alone: the limit n allows the thread
// n times stack_per_activation bytes of it, and never more than it has. Nothing is counted: a function's entry is one
// comparison. On WebAssembly, whose stack is the JavaScript engine's, and on a microcontroller the activations are counted.
#if defined(__EMSCRIPTEN__) || defined(SNAKEHEAD_MCU)
#define SNAKEHEAD_COUNT_DEPTH 1
#endif

// Context has no default member initializers: the one Context of each thread (below) spells out its
// first values, since MSVC constant-initializes a thread_local only of a type without them (otherwise
// every access checks an on-demand initialization).
struct Context {
    Recovery* recovery;    // the innermost host entry's record
    BaseException* raised; // the pending exception (a root of the collector)
    // The exception being handled (a root): what an except clause took, or what was in flight
    // when a finally or __exit__ began; what sys.exception() and a bare raise read, and what a
    // new raise takes as its __context__ (COMPILER.md "Exceptions", question 2).
    BaseException* handling;
    // The exception that left the last host entry (a root, until the next entry starts): its Outcome.
    BaseException* fault_object;
#if defined(SNAKEHEAD_COUNT_DEPTH)
    // The activations that may still begin under `limit` (count_in()): it counts down, so that one
    // instruction counts and tests. Negative only after a limit set below the depth under way.
    std::int32_t depth_left;
#endif
    // How many calls of dynamic code are under way inside one another (call_level): which of them an operation is in
    std::int32_t level;
    std::uint32_t limit;   // the recursion limit this thread last saw (follow_limit())
    // The lowest address the native stack may reach at a counted activation (stack_short()), set
    // at each host entry (detail::enter_stack()) from the limit and the stack's end; 0: no entry yet, or not known where
    // the depth is counted. The thread's own, but that sys.setrecursionlimit() on another thread writes the highest
    // address here: every test then looks at the limit (detail::count_slow()).
    snakehead::gc::detail::ThreadAtomic<std::uintptr_t> stack_low;
    Fatal stopped;         // a fatal error stopped script code (until restart())
    std::uint64_t allocations;   // objects allocated so far, with the mini collector (detail::allocation_mark())
    // Host functions under way, called from script code (host_call): a raise inside one, with no host
    // entry of its own, has nothing that tests for it, and a fatal error does not jump over its frames.
    std::uint64_t host_calls;
    // An exception a host function raised (snakehead_host_fault or snakehead_host_raise,
    // snakehead/host.h): its caller raises it when the host function returns, so no frame of the
    // host is jumped over (specification 5.2 B4). host_raised is the object the host gave (a root
    // until it is raised); without one, host_fault_make makes one of the class the host named,
    // with the message the host gave.
    bool host_fault;
    BaseException* (*host_fault_make)();
    BaseException* host_raised;
    // The innermost generator or coroutine running (its next() under way), each linked to the one
    // running when it was resumed (a RunningLink in its next()'s frame, generators.hpp): a fatal
    // error finishes those it leaves, which "already executing" would otherwise see running.
    RunningLink* running;
    // The objects whose generated __repr__ is under way on this thread (repr_guard), counted:
    // a fatal error puts the count back to its entry's, dropping the entries it jumped past.
    std::uint32_t repr_level;
    // The innermost frame of the shadow stack (snakehead/gc/shadow.hpp: measured only, under
    // SNAKEHEAD_SHADOW_STACK=ctx). A fatal error puts back its entry's, as it puts back
    // the depth: the frames it jumps past run no destructor that would unlink them.
    void* shadow_frames;
    // The unrooted frames (script_depth()) at which every frame under way is rooted, so that a
    // safe point of compiled code may collect (snakehead::shadow::safe_point): the depth inside
    // the program's main entry (run_main), whose frames are all compiled code; ~0 when none.
    std::uint32_t rooted_depth;
#if defined(SNAKEHEAD_THREADS) || defined(SNAKEHEAD_VM_THREADS)
    // The states save_outer and save_host set aside on this thread (errors.cpp), for another
    // thread that collects this one's heap (null: none yet).
    const void* outer_kept;
    const void* host_kept;
#endif
};
// The heap's state is the collector's (snakehead::gc): the host entries under way are its unrooted
// frames (script_depth(): 0 at an idle point, where it may run, specification 5), whether a
// finalizer runs is snakehead::gc::in_finalizer(), and the type of the object make() is building
// (5.2 A1) is snakehead::gc::constructing().

// The recursion limit (SPEC.md 4.3): the activation past it raises RecursionError. 1000, as
// CPython's; on WebAssembly a depth V8's default JavaScript stack holds (984 KB in node and in
// Chromium, which a page cannot raise): a WebAssembly frame takes that stack, and the deepest
// recursion of the tests (a key function called from sorted(), in the dev profile) needs about
// 2.5 KB an activation, so 1000 would end in V8's RangeError instead. At 200 that worst
// case needs about 570 KB: a margin of 1.7 for deeper runtime frames and other V8 versions.
// (Dynamic code's engine has larger ones, which count as more: LargeFrame, dynamic.cpp.)
#if defined(__EMSCRIPTEN__)
inline constexpr std::uint32_t default_depth_limit = 200;
#else
inline constexpr std::uint32_t default_depth_limit = 1000;
#endif
// (the default's 1000 are the 8 MiB that a program's first thread has; the largest activations of the tests take 3 KB in dev)
inline constexpr std::uintptr_t stack_per_activation = 8 << 10;
// The limit under way, the process's as CPython's is (sys::setrecursionlimit(), which on WebAssembly never raises it past the
// default). Where it is counted, each thread counts its own depth, down from the limit it last saw (Context::limit).
inline constinit std::atomic<std::uint32_t> depth_limit{default_depth_limit};

// Each function's entry (but of those that call nothing) compares the stack's address with Context::stack_low, and so do
// the runtime's own recursions over nested values. The frame's address, not a local's, which
// AddressSanitizer may keep in a stack of its own.
SNAKEHEAD_INLINE std::uintptr_t stack_address()
{
#if defined(_MSC_VER) && !defined(__clang__)
    return reinterpret_cast<std::uintptr_t>(_AddressOfReturnAddress());
#elif defined(SNAKEHEAD_MCU) && (defined(__arm__) || defined(__mips__))
    // The stack pointer itself: __builtin_frame_address makes the function keep a frame pointer,
    // and Thumb-1 code reaches a local far from it by several additions each time.
    std::uintptr_t sp;
#if defined(__arm__)
    __asm__ volatile("mov %0, sp" : "=r"(sp));
#else
    __asm__ volatile("move %0, $sp" : "=r"(sp));
#endif
    return sp;
#else
    return reinterpret_cast<std::uintptr_t>(__builtin_frame_address(0));
#endif
}

// The runtime context of the calling thread, reached without a call: the allocator's fast path
// and the recursion guard read it inline. One per thread (S1): script code runs on a
// thread under its host entries, and between them nothing is under way (depth 0), so a worker
// thread runs script code with a context of its own. Root tracers a static initializer adds
// stay on the default heap (snakehead::gc::default_heap()) and read the context of the thread that
// collects it. Defined here, constant-initialized, so that every translation unit sees its
// initializer (MSVC guards each access to an extern thread_local of class type).
#if defined(SNAKEHEAD_NATIVE_MODULE)
extern constinit thread_local Context context;   // (a module that is loaded: the program's, docs/design/loading.md, 4)
#else
inline constinit thread_local Context context = {
    .recovery = nullptr,
    .raised = nullptr,
    .handling = nullptr,
    .fault_object = nullptr,
#if defined(SNAKEHEAD_COUNT_DEPTH)
    .depth_left = static_cast<std::int32_t>(default_depth_limit),
#endif
    .level = 0,
    .limit = default_depth_limit,
    .stack_low = {0},
    .stopped = Fatal::none,
    .allocations = 0,
    .host_calls = 0,
    .host_fault = false,
    .host_fault_make = nullptr,
    .host_raised = nullptr,
    .running = nullptr,
    .repr_level = 0,
    .shadow_frames = nullptr,
    .rooted_depth = ~std::uint32_t{0},
#if defined(SNAKEHEAD_THREADS) || defined(SNAKEHEAD_VM_THREADS)
    .outer_kept = nullptr,
    .host_kept = nullptr,
#endif
};
#endif
SNAKEHEAD_INLINE Context& ctx() { return context; }

// `return NotImplemented` of a method whose result is a bool (__eq__, __lt__): false, and this mark, which
// the comparison clears before it calls the method and reads after it (Asking).
#if defined(SNAKEHEAD_NATIVE_MODULE)
extern constinit thread_local bool declined;
#else
inline constinit thread_local bool declined = false;
#endif
// How many lists the operation of dynamic code under way was given that nothing else holds (dynamic.hpp, hand):
// a raise forgets them.
#if defined(SNAKEHEAD_NATIVE_MODULE)
extern constinit thread_local std::uint32_t handed_now;
#else
inline constinit thread_local std::uint32_t handed_now = 0;
#endif
SNAKEHEAD_INLINE bool decline()
{
    declined = true;
    return false;
}
// The answer of such a method where it is not the caller's own: its mark is no longer of use.
SNAKEHEAD_INLINE bool undeclined(bool answer)
{
    declined = false;
    return answer;
}
// Around a finally clause that runs after a method declined (Hold.declining): the mark put aside, then back.
SNAKEHEAD_INLINE bool put_aside()
{
    const bool kept = declined;
    declined = false;
    return kept;
}
SNAKEHEAD_INLINE bool put_back(bool kept) { return declined = kept; }

#if defined(SNAKEHEAD_THREADS)
namespace detail {
// The Context whose references the root tracers of the main thread's heap trace, while another
// thread collects that heap in a stopped world (null: the calling thread's). threads.cpp sets it.
inline constinit thread_local const Context* traced_context = nullptr;
// The calling thread's states kept aside (errors.cpp) named in its Context, once per thread.
void register_kept_states();
// What a thread holds outside the heap: its shadow stack and its exceptions.
void trace_context(gc::Tracer& t, const Context& c) noexcept;
}  // namespace detail
SNAKEHEAD_INLINE const Context& roots_context() { return detail::traced_context != nullptr ? *detail::traced_context : ctx(); }
#else
#if defined(SNAKEHEAD_VM_THREADS)
namespace detail {
void register_kept_states();
void trace_context(gc::Tracer& t, const Context& c) noexcept;
}  // namespace detail
#endif
SNAKEHEAD_INLINE const Context& roots_context() { return ctx(); }
#endif
#if defined(SNAKEHEAD_COUNT_DEPTH)
// The activations under way (enter(), recursion_guard).
SNAKEHEAD_INLINE std::uint32_t depth_of(const Context& c) { return c.limit - static_cast<std::uint32_t>(c.depth_left); }
SNAKEHEAD_INLINE void set_depth(Context& c, std::uint32_t depth) { c.depth_left = static_cast<std::int32_t>(c.limit - depth); }
#else
// The same by the stack in use since the thread's first entry: as many as the limit reckons for it. Nothing to put back.
std::uint32_t depth_of(const Context& c);
SNAKEHEAD_INLINE void set_depth(Context&, std::uint32_t) {}
#endif

namespace detail {
// Out of line: whether the stack is short in fact, not only by a stack_low another thread wrote.
SNAKEHEAD_COLD bool stack_short_slow(Context& c);
// A count that passed the limit or the stack: true where the limit was changed since the thread
// last looked and the activation may go on; false with the count put back.
SNAKEHEAD_COLD bool count_slow(Context& c);
}  // namespace detail

// Whether the stack's address is under stack_low. On WebAssembly the stack that runs out is the
// JavaScript engine's, which cannot be read: the depth is the guard there.
SNAKEHEAD_INLINE bool below_stack_low([[maybe_unused]] const Context& c)
{
#if defined(__EMSCRIPTEN__)
    return false;
#else
    return stack_address() < c.stack_low.load(std::memory_order_relaxed);
#endif
}
// Whether the native stack is nearly used up.
SNAKEHEAD_INLINE bool stack_short(Context& c)
{
    return below_stack_low(c) && detail::stack_short_slow(c);
}
// Whether one more activation has room (where they are counted, it is): false past the limit or past the stack.
[[nodiscard]] SNAKEHEAD_INLINE bool count_in(Context& c)
{
#if defined(SNAKEHEAD_COUNT_DEPTH)
    if (--c.depth_left < 0) [[unlikely]]   // (tested alone, so that it is the decrement's own flag)
        return detail::count_slow(c);
    if (below_stack_low(c)) [[unlikely]]
        return detail::count_slow(c);
    return true;
#elif defined(__x86_64__) && defined(__GNUC__) && !defined(_MSC_VER)
    // Each function of a program does this. __builtin_frame_address() keeps a frame pointer in the function; this does not.
    __asm__ goto("cmpq %%rsp, %c[low](%[c])\n\tja %l[slow]"
                 : : [c] "r"(&c), [low] "i"(__builtin_offsetof(Context, stack_low))
                 : "cc", "memory" : slow);
    return true;
slow:
    return detail::count_slow(c);
#else
    if (below_stack_low(c)) [[unlikely]]
        return detail::count_slow(c);
    return true;
#endif
}
SNAKEHEAD_INLINE void count_out([[maybe_unused]] Context& c)
{
#if defined(SNAKEHEAD_COUNT_DEPTH)
    ++c.depth_left;
#endif
}
// A call of dynamic code under way, or of what converts its values: what a list is handed for (dynamic.hpp, hand) is asked
// at the level of the operation alone.
class call_level {
public:
    SNAKEHEAD_INLINE call_level() : c_(ctx()) { ++c_.level; }
    SNAKEHEAD_INLINE ~call_level() { --c_.level; }
    call_level(const call_level&) = delete;
    call_level& operator=(const call_level&) = delete;

private:
    Context& c_;
};

namespace detail {
// At a host entry: stack_low from the bounds of the stack the thread runs on, found once for
// each thread; 0 where they are not known, or are not of the stack in use (a host's own, of a
// coroutine: set_stack()). Returns what it was, for the entry's end.
std::uintptr_t enter_stack();
// At the entry's end: stack_low as it was.
void leave_stack(std::uintptr_t was);
}  // namespace detail

// For a host that runs script code on a stack it made (a fiber's): the calling thread's stack is
// now the `size` bytes from `low` up. Called after each switch, before script code runs on the
// new stack; low null: the thread's own again. Without it such a stack is taken to have 512 KiB
// below the entry (where the activations are counted, they alone guard it). (C: snakehead_set_stack.)
void set_stack(void* low, std::size_t size);

inline void push_recovery(Recovery* r)
{
    Context& c = ctx();
    r->outer = c.recovery;
    r->level = c.level;
#if defined(SNAKEHEAD_COUNT_DEPTH)
    r->depth = depth_of(c);
#endif
    r->script_depth = snakehead::gc::unrooted_frames();
    r->host_calls = c.host_calls;
    r->handling = c.handling;
    r->running = c.running;
    r->repr_level = c.repr_level;
    r->shadow_frames = c.shadow_frames;
    c.recovery = r;
}

// 0 at an idle point: no script code is running under a host entry.
inline std::uint32_t script_depth() { return snakehead::gc::unrooted_frames(); }

// The exception a host function raised, pending now (the caller tests after the call, which adds
// its line to the traceback). An object the host gave goes on as it is: an exception that left
// script code under a host entry and that the host hands on keeps its traceback and chain
// (specification 5.2 B5).
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_from_host();

// For the host: the C++ form of snakehead_host_raise (snakehead/host.h), for an object of any
// exception class, the host's own or the runtime's (exception_of<ValueError>(text, size)), or
// the one an entry's Outcome holds.
void host_raise(BaseException* e);
// The same for a pointer to a subclass, converted to its BaseException part (which a class with
// virtual functions has elsewhere than the object's address).
template <class E>
void host_raise(E* e)
{
    static_assert(std::is_base_of_v<BaseException, E>, "host_raise takes an exception object");
    host_raise(static_cast<BaseException*>(e));
}

// After a re-entering host function returned true (the script code it ran failed, SPEC.md 5.2
// B19): the exception the host handed on (host_raise) is pending, or the one that left its last host
// entry becomes so; a fatal error there stops the caller too.
SNAKEHEAD_RAISES SNAKEHEAD_COLD void reentry_failed();

namespace detail {
// A value the program's int does not hold, where nothing asked first (Int::fit, Int::from_u64).
[[noreturn]] SNAKEHEAD_COLD void int_too_small();
// A host method its stub claims @noraise raised (SPEC.md 5.2 B5): the fatal error "a host broke
// its contract", naming the exception's class.
[[noreturn]] SNAKEHEAD_COLD void noraise_host_raised();
}  // namespace detail

// Generated code calls a host method its stub claims @noraise through f wrapped in this, inside
// host_call or host_method_virtual: an exception the host's implementation raises (it promised
// none, so the caller does not test for one) is the fatal error, at once.
template <class F>
SNAKEHEAD_INLINE auto host_noraise(F f)
{
    return [f](auto&&... a) -> decltype(auto) {
        if constexpr (std::is_void_v<decltype(f(std::forward<decltype(a)>(a)...))>) {
            f(std::forward<decltype(a)>(a)...);
            if (ctx().host_fault) [[unlikely]]
                detail::noraise_host_raised();
        } else {
            auto result = f(std::forward<decltype(a)>(a)...);
            if (ctx().host_fault) [[unlikely]]
                detail::noraise_host_raised();
            return result;
        }
    };
}

namespace detail {

// After a host call: an exception the host raised becomes pending here, in the generated function
// (this is inlined there), whose test after the call names the line of the call.
SNAKEHEAD_INLINE void host_returned(Context& c)
{
    --c.host_calls;
    if (c.host_fault) [[unlikely]]
        raise_from_host();
}

[[noreturn]] SNAKEHEAD_COLD void host_allocated();   // a host function allocated without @allocates

}  // namespace detail

// Generated code calls a host function through these: while it runs, an exception in script code
// it calls must come back to a host entry the host pushed itself (a host function that can
// re-enter script code is marked @reenters and does), not jump over the host's frames; an
// exception the host raises is raised when it returns. host_call also checks that the host
// function allocated nothing on the script heap (@noalloc code may call it), unless it raised:
// making the exception object is no allocation of the path that does not raise (4.5); a function
// marked @allocates, or @reenters (the script code it runs may allocate), goes through
// host_call_allocating.
//
// An argument that did not convert (host_int: an int past 64 bits) has made an OverflowError
// pending as a host's own: the function is not entered, and the error is raised as the host's.
template <class F, class... A>
SNAKEHEAD_INLINE decltype(auto) host_call_allocating(F&& f, A&&... a)
{
    Context& c = ctx();
    ++c.host_calls;
    if constexpr (std::is_void_v<std::invoke_result_t<F, A...>>) {
        if (!c.host_fault) [[likely]]
            f(std::forward<A>(a)...);
        detail::host_returned(c);
    } else if constexpr (!std::is_reference_v<std::invoke_result_t<F, A...>>) {
        if (c.host_fault) [[unlikely]] {
            detail::host_returned(c);
            return std::invoke_result_t<F, A...>{};
        }
        auto result = f(std::forward<A>(a)...);
        detail::host_returned(c);
        return result;
    } else {
        decltype(auto) result = f(std::forward<A>(a)...);
        detail::host_returned(c);
        return result;
    }
}

namespace detail {
// A number that an allocation changes: how many objects or bytes there were so far.
SNAKEHEAD_INLINE std::uint64_t allocation_mark()
{
#if defined(SNAKEHEAD_GC_MINI)
    return ctx().allocations;
#else
    return snakehead::gc::current_heap().state.made;
#endif
}
}  // namespace detail

template <class F, class... A>
SNAKEHEAD_INLINE decltype(auto) host_call(F&& f, A&&... a)
{
    Context& c = ctx();
    const std::uint64_t allocations = detail::allocation_mark();
    ++c.host_calls;
    if constexpr (std::is_void_v<std::invoke_result_t<F, A...>>) {
        if (!c.host_fault) [[likely]]
            f(std::forward<A>(a)...);
        if (detail::allocation_mark() != allocations && !c.host_fault) [[unlikely]]
            detail::host_allocated();
        detail::host_returned(c);
    } else if constexpr (!std::is_reference_v<std::invoke_result_t<F, A...>>) {
        if (c.host_fault) [[unlikely]] {
            detail::host_returned(c);
            return std::invoke_result_t<F, A...>{};
        }
        auto result = f(std::forward<A>(a)...);
        if (detail::allocation_mark() != allocations && !c.host_fault) [[unlikely]]
            detail::host_allocated();
        detail::host_returned(c);
        return result;
    } else {
        decltype(auto) result = f(std::forward<A>(a)...);
        if (detail::allocation_mark() != allocations && !c.host_fault) [[unlikely]]
            detail::host_allocated();
        detail::host_returned(c);
        return result;
    }
}

// A host class's virtual method, called from script code (specification 5.2 B18) as
// `host_method_virtual([](const auto& o, auto... a) { return o->name(a...); }, receiver, args...)`:
// the call may land in a script class's override, which may raise or allocate, so it is neither
// counted nor checked for allocations. An override's exception is pending when it returns, as
// after any call; an exception the host's own implementation raised (B4) becomes pending when it
// returns; the caller's test after the call takes either, at the line of the call. (A
// non-virtual method goes through host_call, with the same kind of function: B17.)
template <class F, class... A>
SNAKEHEAD_INLINE decltype(auto) host_method_virtual(F&& f, A&&... a)
{
    Context& c = ctx();
    if constexpr (std::is_void_v<std::invoke_result_t<F, A...>>) {
        f(std::forward<A>(a)...);
        if (c.host_fault) [[unlikely]]
            raise_from_host();
    } else {
        decltype(auto) result = f(std::forward<A>(a)...);
        if (c.host_fault) [[unlikely]]
            raise_from_host();
        return result;
    }
}
inline void pop_recovery(Recovery* r)
{
    ctx().recovery = r->outer;
}

// The compiler declares one at the entry of each function on a recursive cycle
// (`snakehead::recursion_guard depth;`): past the recursion limit, or
// where the native stack is nearly used up, it is false with a RecursionError pending, and the function
// returns at once. (A fatal error runs no destructor; the host entry it lands on puts the depth back.)
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_recursion();
class recursion_guard {
public:
    SNAKEHEAD_INLINE recursion_guard() : c_(ctx()), in_(count_in(c_))
    {
        ++c_.level;
        if (!in_) [[unlikely]]
            raise_recursion();
    }
    SNAKEHEAD_INLINE ~recursion_guard()
    {
        --c_.level;
        if (in_) [[likely]]
            count_out(c_);
    }
    // whether there is room for the activation: where there is none, its RecursionError is pending
    SNAKEHEAD_INLINE explicit operator bool() const { return in_; }
    recursion_guard(const recursion_guard&) = delete;
    recursion_guard& operator=(const recursion_guard&) = delete;

private:
    Context& c_;
    const bool in_;
};

// The guard of a generated __repr__ that may reach its own object again (a dataclass's on a
// cycle), as reprlib.recursive_repr wraps CPython's: an object whose repr is already under way
// on this thread gives "..." (`if (guard.running()) return snakehead::str("...");`), and so does one
// nested too deep, its RecursionError pending. The entries
// are the objects' addresses, compared only, never traced: an entry is the `this` of a frame
// still under way, and leaves with it. The destructor drops it on a return, a pending exception's
// included; a fatal error drops those it jumps past (Context::repr_level).
std::int64_t repr_enter(const void* self);   // self's place on the stack; -1: its repr is under way, or RecursionError is pending
void repr_leave(std::int64_t at);            // the stack back to `at` entries
// How many texts may be under way inside one another (each object, container and exception on the
// way counts one): past it the text is a RecursionError, as CPython's is where its stack ends.
inline constexpr std::size_t repr_limit = 2 * std::size_t{default_depth_limit};
class repr_guard {
public:
    SNAKEHEAD_INLINE explicit repr_guard(const void* self) : at_(repr_enter(self)) {}
    SNAKEHEAD_INLINE ~repr_guard()
    {
        if (at_ >= 0)
            repr_leave(at_);
    }
    SNAKEHEAD_INLINE bool running() const { return at_ < 0; }
    repr_guard(const repr_guard&) = delete;
    repr_guard& operator=(const repr_guard&) = delete;

private:
    std::int64_t at_;
};

// -- a function's entry (specification 4.3; COMPILER.md "Exceptions", question 4) ----------------
//
// One test per activation of a user function and per resumption of a generator or coroutine, the one of recursion_guard:
//
//     if (!snakehead::enter()) [[unlikely]]   // count_in(): no room, and RecursionError is
//         return {};                         // pending; the caller's test adds its line.
//     snakehead::activation depth_;          // The destructor is count_out().
//
// Where the activations are counted nothing jumps over a destructor but a fatal error, whose host entry puts the
// depth back from its record, and each thread counts its own (a job's starts at 0).

namespace detail {
// Something was left pending where nothing may be (a test left out, question 1 rule 2): a fatal
// error naming where. Not inlined.
SNAKEHEAD_COLD void pending_where_none_may(const char* where);
}  // namespace detail

// Debug builds: nothing may be pending here (a function's entry, an operation that can raise, a
// suspension). Nothing in release builds.
SNAKEHEAD_INLINE void expect_clear([[maybe_unused]] const char* where = "here")
{
#if defined(SNAKEHEAD_DEBUG)
    if (ctx().raised != nullptr) [[unlikely]]
        detail::pending_where_none_may(where);
#endif
}

SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_recursion();   // (exceptions.hpp)

// What a frame counted for a build without optimisation takes in this one: an optimised build keeps
// few of the values (measured: a hundredth); AddressSanitizer puts a zone around each.
constexpr std::size_t frame_room(std::size_t bytes)
{
#if defined(__SANITIZE_ADDRESS__)
    return bytes * 4;
#elif defined(__OPTIMIZE__) || (defined(_MSC_VER) && defined(NDEBUG))
    return bytes / 8;
#else
#if defined(__has_feature)
#if __has_feature(address_sanitizer)
    return bytes * 4;
#endif
#endif
    return bytes;
#endif
}
// Before a call whose frame may take so many bytes: whether the stack has them beside what is kept
// free; else RecursionError is pending. More than half of the thread's stack is not asked for: the
// count is an upper bound, and such a function would never run.
[[nodiscard]] bool enter_room(std::size_t bytes);
// (the type that SNK_LARGE_FRAME is given, as one name: a module's importer need not have <type_traits>)
template <class T>
using ResultOf = T;

[[nodiscard]] SNAKEHEAD_INLINE bool enter()
{
    Context& c = ctx();
    expect_clear("at a function's entry");
    if (!count_in(c)) [[unlikely]] {
        raise_recursion();
        return false;
    }
    return true;
}

// Whether `n` more activations may begin here, one inside another (the quick copy of a loop, which counts none)
[[nodiscard]] SNAKEHEAD_INLINE bool quick_room(int n)
{
    const Context& c = ctx();
#if defined(SNAKEHEAD_COUNT_DEPTH)
    if (c.depth_left < n)
        return false;
#else
    (void)n;   // (they take no frame of their own, and what every entry keeps free is far more)
#endif
    return !below_stack_low(c);
}

class entered {
public:
    // the context kept, as recursion_guard keeps it: the destructor looks up no thread-local
    SNAKEHEAD_INLINE entered() : c_(ctx()) {}
    SNAKEHEAD_INLINE ~entered() { count_out(c_); }
    SNAKEHEAD_INLINE Context& context() const { return c_; }
    entered(const entered&) = delete;
    entered& operator=(const entered&) = delete;

private:
    Context& c_;
};
// The same, with a level of its own (call_level): a generator's resumption, and what C++ declares after enter()
class activation : public entered {
public:
    SNAKEHEAD_INLINE activation() { ++context().level; }
    SNAKEHEAD_INLINE ~activation() { --context().level; }
};

// CPython's report of the exception that left the last host entry (fault_exception()).
void fault_report(char* out, std::size_t size);

// What the collector reported as a status, as the program's end: running out of memory is the
// fatal error (SPEC.md 4.3, Fatal::memory); a finalizer's misuse, a header in the wrong place and a missed mark (test
// mode) are fatal errors.
[[noreturn]] SNAKEHEAD_COLD void gc_failed(snakehead::gc::Status status);
// make<T> found T's Object part elsewhere than detail::object_offset<T>: stops the program.
[[noreturn]] SNAKEHEAD_COLD void object_layout_fatal();
// A finalizer did what it may not (debug builds): stops the program.
[[noreturn]] SNAKEHEAD_COLD void finalizer_misuse(const char* what);

// The exception is pending; its first raise is remembered (not inlined: the return address
// is the raise statement in the generated code). Its __context__ becomes the exception being
// handled, as CPython's _PyErr_SetObject sets it: not to itself, and a cycle the link would
// close is cut. A raise with no host entry under way (the host itself called a raising
// operation), or inside a host function called through host_call, has no test after it to
// see it: a fatal error (COMPILER.md "Exceptions", question 5, "a raise where nothing can test").
SNAKEHEAD_NOINLINE void raise(BaseException* e);
inline bool raised() { return ctx().raised != nullptr; }

// One comparison's calls of methods that may decline: no() after each says whether it did (not where it
// raised). The mark is then as it was.
class Asking {
public:
    SNAKEHEAD_INLINE Asking() : outer_(declined) { declined = false; }
    SNAKEHEAD_INLINE ~Asking() { declined = outer_; }
    Asking(const Asking&) = delete;
    Asking& operator=(const Asking&) = delete;
    SNAKEHEAD_INLINE bool no()
    {
        const bool said = declined;
        declined = false;
        return said && !raised();
    }

private:
    const bool outer_;
};
// After a try, with or generator loop that the compiler found lets no exception out (Effects),
// where no code tests: one that is pending all the same (a class missing from Effects' tables) is a
// fatal error, instead of going on unseen.
SNAKEHEAD_INLINE void expect_none_left()
{
    if (raised()) [[unlikely]]
        detail::pending_where_none_may("after a statement that lets none out");
}
// After a statement that no test follows, in the code SNAKEHEAD_SHADOW_STACK=check makes (lower/shadow.ml, tested_checks): what
// the compiler took for an operation that cannot raise left an exception pending.
namespace detail {
SNAKEHEAD_COLD void untested(const char* function, int line);
}
SNAKEHEAD_INLINE void expect_tested(const char* function, int line)
{
    if (raised()) [[unlikely]]
        detail::untested(function, line);
}
SNAKEHEAD_COLD void expect_tested_but_exit_(const char* function, int line);
SNAKEHEAD_INLINE void expect_tested_but_exit(const char* function, int line)
{
    if (raised()) [[unlikely]]
        expect_tested_but_exit_(function, line);
}
// The same in a generator's body, where a GeneratorExit that close() delivered at a yield is
// pending by design (Effects does not count it): that one stays pending, for close().
SNAKEHEAD_COLD void expect_only_exit_left_();
SNAKEHEAD_INLINE void expect_only_exit_left()
{
    if (raised()) [[unlikely]]
        expect_only_exit_left_();
}

// The depth count at a generator's or coroutine's resumption (its next()): an exception may be
// pending there by design (close() and throw() resume it with the exception they deliver), so
// only the depth is tested, with no expect_clear. Past the limit, RecursionError replaces what
// was pending.
[[nodiscard]] SNAKEHEAD_INLINE bool resume(std::size_t room = 0)
{
    Context& c = ctx();
    if (room != 0 && !enter_room(room)) [[unlikely]]
        return false;
    if (!count_in(c)) [[unlikely]] {
        raise_recursion();
        return false;
    }
    return true;
}

// A frame that runs script code while it holds references in no root (SPEC.md 10, Snakehead
// 0.2): a frame of the runtime (a key function's caller, map()'s iterator, a generator resumed by
// next()), or one of compiled code the runtime calls by name (a method such as __eq__). Counted as an unrooted frame while it lives, so that the
// safe points of the script code it runs take no step (snakehead::shadow::safe_point); `on`
// false counts nothing. A fatal error past it puts the count back, as for a host entry.
class Unrooted {
public:
    SNAKEHEAD_INLINE explicit Unrooted(bool on = true) : on_(on)
    {
        if (on_)
            snakehead::gc::set_unrooted_frames(snakehead::gc::unrooted_frames() + 1);
    }
    SNAKEHEAD_INLINE ~Unrooted()
    {
        if (on_)
            snakehead::gc::set_unrooted_frames(snakehead::gc::unrooted_frames() - 1);
    }
    Unrooted(const Unrooted&) = delete;
    Unrooted& operator=(const Unrooted&) = delete;

private:
    bool on_;
};

namespace shadow {

// A frame's head on the shadow stack (gc/shadow.hpp): the next frame out, and how to trace this
// one. Here, before the guards, for the runtime's own frame below.
struct Frame {
    Frame* prev;
    void (*trace)(const Frame* f, gc::Tracer& t) noexcept;
};

// A frame of the runtime's own: the handled exception a guard sets aside (`handling` before it)
// while an except clause's body, a cleanup or an __exit__ runs, which nothing else holds then.
// Linked in from its declaration to its end; a fatal error past it puts the head back
// (Recovery::shadow_frames).
class HeldException : public Frame {
public:
    SNAKEHEAD_INLINE HeldException(Context& c, BaseException* e) noexcept
        : Frame{static_cast<Frame*>(c.shadow_frames), &trace_held}, c_(c), e_(e)
    {
        c.shadow_frames = static_cast<Frame*>(this);
    }
    SNAKEHEAD_INLINE ~HeldException() { c_.shadow_frames = prev; }
    HeldException(const HeldException&) = delete;
    HeldException& operator=(const HeldException&) = delete;

private:
    static void trace_held(const Frame* f, gc::Tracer& t) noexcept;   // errors.cpp
    Context& c_;
    BaseException* e_;
};

}  // namespace shadow

namespace detail {
// An exception a guard took out of `raised` while a cleanup ran, pending again: no new raise
// (CPython's RERAISE), so neither its __context__ nor where it was first raised changes.
SNAKEHEAD_INLINE void repend(BaseException* e) { ctx().raised = e; }
}  // namespace detail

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

// The exception being handled (sys.exception()), or null.
inline BaseException* handling() { return ctx().handling; }

// The guards below set `handling` while an except clause's body, a finally or an __exit__ runs
// with an exception in flight, and put the earlier value back after, as CPython's exc_info stack
// does.

// -- guards ------------------------------------------------------------------------------
//
// A statement's body and its clauses are lambdas of the generated function, which return early
// with an exception pending.

namespace detail {
// A cleanup run with `pending` in flight (null: none): handling is it while it runs.
template <class Cleanup>
SNAKEHEAD_INLINE void cleanup_with(BaseException* pending, Cleanup& cleanup)
{
    if (pending == nullptr) {
        cleanup();
        return;
    }
    Context& c = ctx();
    BaseException* const outer = c.handling;
    c.handling = pending;
    {
        const shadow::HeldException held(c, outer);   // (outer is in no other root while the cleanup runs)
        cleanup();
    }
    c.handling = outer;
}
}  // namespace detail

// try: body()  finally: cleanup()
// The cleanup runs after a normal exit and after an exception, which stays pending unless the
// cleanup raises its own.
template <class Body, class Cleanup>
SNAKEHEAD_INLINE void try_finally(Body&& body, Cleanup&& cleanup)
{
    body();
    BaseException* pending = take_raised();
    detail::cleanup_with(pending, cleanup);
    if (pending != nullptr && !raised())
        detail::repend(pending);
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

// except (A, B, ...) as e: the classes of a tuple clause (Except<OneOf<A, B>, F>)
template <class... Ts>
struct OneOf {};

// except T as e: handler(e)    (except BaseException catches every exception: a bare except)
template <class T, class F>
Except<T, std::decay_t<F>> except(F&& handler)
{
    return {std::forward<F>(handler)};
}
// except (A, B, ...) as e: handler(e), e a BaseException*
template <class A, class B, class... Rest, class F>
Except<OneOf<A, B, Rest...>, std::decay_t<F>> except(F&& handler)
{
    return {std::forward<F>(handler)};
}
// except (A, B, ...) as e: handler(e), e a C* (C: a class all of them derive from, the compiler's
// nearest one)
template <class C, class... Ts>
struct OneOfAs {};
template <class C, class A, class B, class... Rest, class F>
Except<OneOfAs<C, A, B, Rest...>, std::decay_t<F>> except_as(F&& handler)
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
// The clause's body runs with the exception it took as `handling`.
template <class T, class E, class F>
SNAKEHEAD_INLINE void run_handler(F& handler, BaseException* e)
{
    Context& c = ctx();
    BaseException* const outer = c.handling;
    c.handling = e;
    c.raised = nullptr;
    {
        const shadow::HeldException held(c, outer);
        handler(static_cast<E*>(e));
    }
    c.handling = outer;
}
template <class T, class F>
bool run_except(Except<T, F>& clause)
{
    if (!raised_is<T>())
        return false;
    run_handler<T, T>(clause.handler, ctx().raised);
    return true;
}
template <class... Ts, class F>
bool run_except(Except<OneOf<Ts...>, F>& clause)
{
    if (!(raised_is<Ts>() || ...))
        return false;
    run_handler<BaseException, BaseException>(clause.handler, ctx().raised);
    return true;
}
template <class C, class... Ts, class F>
bool run_except(Except<OneOfAs<C, Ts...>, F>& clause)
{
    if (!(raised_is<Ts>() || ...))
        return false;
    run_handler<C, C>(clause.handler, ctx().raised);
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
// The body returns early after a call that raised (`if (snakehead::raised()) return;`). The first
// except clause whose type matches takes the exception; one no clause matches stays pending and
// propagates, after the finally, which also runs after an exception of a clause or of else.
template <class Body, class... Clauses>
SNAKEHEAD_INLINE void try_(Body&& body, Clauses... clauses)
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

// After a generator's finally, which ran with the exception leaving its try taken into
// `held`: that exception is pending again, unless the finally raised its own. True when an
// exception is pending.
inline bool after_finally(BaseException*& held)
{
    if (held != nullptr && !raised())
        detail::repend(held);
    held = nullptr;
    return raised();
}

namespace detail {

// Whether what an __exit__ returned swallows e: a true bool, or an object that is true (its
// __bool__ runs, and may raise, while e is handled). With no exception nothing is tested, as in
// CPython.
inline bool exit_suppresses(BaseException*, bool result) { return result; }
SNAKEHEAD_RAISES bool exit_suppresses(BaseException* e, const Any& result);
template <class T>
bool exit_suppresses(BaseException* e, const T& result);   // an int, a str, a list... (builtins.hpp)

// The __exit__ of dynamic code, which takes and may return any object.
template <class Manager>
concept ExitTakesAnys = requires(Manager* m, const Any& a) { m->exit_(a, a, a); };

// It, given its three arguments as objects (any.hpp).
template <class Manager>
decltype(auto) run_exit_boxed(Manager* manager, const Descriptor* type, BaseException* e, Traceback* tb);

// __exit__ as the compiler wrote it, given the exception e leaving the block (null: none): with
// its class and its traceback, or alone where the method uses no more.
template <class Manager>
decltype(auto) run_exit(Manager* manager, BaseException* e)
{
    const Descriptor* type = exception_type(e);   // (null: null)
    if constexpr (ExitTakesAnys<Manager>)
        return run_exit_boxed(manager, type, e, e != nullptr ? exception_traceback_read(e) : nullptr);
    else if constexpr (requires { manager->exit_(type, e, static_cast<Traceback*>(nullptr)); })
        return manager->exit_(type, e, e != nullptr ? exception_traceback_read(e) : nullptr);
    else
        return manager->exit_(e);
}

// __exit__(type, value, traceback) for the exception e leaving the block (null: none), with
// `handling` e while it runs; true when it suppresses e.
template <class Manager>
bool call_exit(Manager* manager, BaseException* e)
{
    Context& c = ctx();
    BaseException* const outer = c.handling;
    if (e != nullptr)
        c.handling = e;
    const shadow::HeldException held(c, outer);
    bool suppress = false;
    if constexpr (std::is_void_v<decltype(run_exit(manager, e))>)
        run_exit(manager, e);
    else
        suppress = exit_suppresses(e, run_exit(manager, e));
    c.handling = outer;
    return e != nullptr && suppress;
}

}  // namespace detail

// The end of a generator's with block whose body has a yield: __exit__ gets the exception
// leaving the block (pending, or nullptr), and its true return suppresses it. True when an
// exception is pending.
template <class Manager>
bool exit_with(Manager* manager)
{
    BaseException* pending = take_raised();
    const bool suppress = detail::call_exit(manager, pending);
    if (pending != nullptr && !suppress && !raised())
        detail::repend(pending);
    return raised();
}

// The same, telling whether __exit__ suppressed an exception: a return, break or continue
// that a finally in the block cancelled by raising stays cancelled.
template <class Manager>
bool exit_with(Manager* manager, bool& suppressed)
{
    BaseException* pending = take_raised();
    const bool suppress = detail::call_exit(manager, pending);
    suppressed = suppress;
    if (pending != nullptr && !suppress && !raised())
        detail::repend(pending);
    return raised();
}

// with manager as value: body(value)
// __exit__ gets the exception leaving the block, or nullptr; its true return suppresses it.
namespace detail {

// with_ after __enter__: run(), then __exit__. fn and line: the
// frame and the line of the `with`, for the entry of an exception __enter__ or __exit__ raises
// (question 3); fn null: no entry.
template <class Manager, class Run>
SNAKEHEAD_INLINE bool with_entered(const Function* fn, std::int32_t line, Manager* manager, Run&& run)
{
    if (raised()) {   // __enter__ raised
        if (fn != nullptr)
            tb_here(fn, line);
        return false;
    }
    run();
    BaseException* pending = take_raised();
    const bool suppress = call_exit(manager, pending);
    if (raised()) {   // __exit__ raised its own
        if (fn != nullptr)
            tb_here(fn, line);
    } else if (pending != nullptr && !suppress) {
        repend(pending);
    }
    return suppress;
}

template <class Manager, class Body>
bool with_at(const Function* fn, std::int32_t line, Manager* manager, Body& body)
{
    if constexpr (std::is_void_v<decltype(manager->enter_())>) {
        manager->enter_();
        return with_entered(fn, line, manager, [&] { body(); });
    } else {
        auto value = manager->enter_();
        return with_entered(fn, line, manager, [&] {
            if constexpr (std::is_invocable_v<Body&, decltype(value)&>)
                body(value);
            else
                body();
        });
    }
}

}  // namespace detail

// __enter__ may return a value (bound by `as`) or nothing; the body takes the value when it
// binds one (`with m as v`), nothing otherwise (`with m:`). True when __exit__ suppressed an
// exception: a return, break or continue that a finally in the block cancelled by raising
// stays cancelled.
template <class Manager, class Body>
bool with_(Manager* manager, Body&& body)
{
    return detail::with_at(nullptr, 0, manager, body);
}
// The same in a frame with a traceback entry (fn, the line of the `with`).
template <class Manager, class Body>
bool with_(const Function* fn, std::int32_t line, Manager* manager, Body&& body)
{
    return detail::with_at(fn, line, manager, body);
}
// `with v:` of a value (a frozen dataclass held by value), a copy of which is entered and left.
template <class Manager, class Body>
    requires std::is_class_v<Manager>
bool with_(Manager manager, Body&& body)
{
    return detail::with_at(nullptr, 0, &manager, body);
}
template <class Manager, class Body>
    requires std::is_class_v<Manager>
bool with_(const Function* fn, std::int32_t line, Manager manager, Body&& body)
{
    return detail::with_at(fn, line, &manager, body);
}
// `with self.gate:`: a field, whose object is taken once, before the body can store another.
template <class Manager, class Body>
bool with_(const snakehead::gc::Ref<Manager>& manager, Body&& body)
{
    return detail::with_at(nullptr, 0, manager.get(), body);
}
template <class Manager, class Body>
bool with_(const Function* fn, std::int32_t line, const snakehead::gc::Ref<Manager>& manager, Body&& body)
{
    return detail::with_at(fn, line, manager.get(), body);
}

// -- host entries (COMPILER.md "Exceptions", question 5) ------------------------------------

// What a host entry returns: whether script code ended normally, left an exception (the object, no
// longer pending), or was stopped by a fatal error.
struct Outcome {
    BaseException* raised = nullptr;   // the exception that left the script code
    Fatal stopped = Fatal::none;       // a fatal error: rebuild the scene or exit, then restart()
    bool failed = false;               // an exception left the script code, or it was stopped
    inline explicit operator bool() const { return !failed; }
};

// The fatal error that stopped script code on this thread (Fatal::none: none). Until restart(),
// every host entry returns it at once without running script code (4.4).
inline Fatal stopped() { return ctx().stopped; }

// After a fatal error, at script depth 0, once the host dropped what it throws away: clears the
// stop, the pending and handled exceptions, the depth and the last entry's exception. Touches neither the
// heap nor any module's globals.
void restart();

namespace detail {

// The caller's exceptions and depth, kept aside while a job runs on the caller's thread (result() of
// a job still queued, or every job with no threads) and put back after: the pending and the handled
// exception, the last entry's, one a host function raised, and the depth. A job starts with none
// (they are of the caller's heap) at depth 0.
void save_outer();
void restore_outer();

// A fatal error's report written and the thread stopped (stopped()), without the jump: for a
// fatal error where a frame between here and the entry still has to end (jobs.cpp).
SNAKEHEAD_COLD void fatal_report(Fatal kind, const char* text);
// Prints an exception nothing can take (a callback's, with C's frames around it) as CPython prints
// an unraisable one, after [heading]; e is null when its object could not be made.
SNAKEHEAD_COLD void report_unraisable(const char* heading, BaseException* e);
// Stops again at the innermost host entry (or ends the process, as fatal()) for the fatal error
// already reported and stopped: a job run on the caller's thread stopped by one passes it on to
// the caller's entry once the job's own frames have ended.
[[noreturn]] SNAKEHEAD_COLD void stop_again(Fatal kind);

// An exception a host function raised and the caller has not taken yet, kept aside while a host
// entry runs inside it and put back after (H1): the code inside starts with none, and
// what it leaves (host code it ran raised, with no script caller to take it: the host's own
// implementation of a virtual, called by the host) is the entry's outcome, not the caller's.
// save_host gives the level to give restore_host (0: nothing was kept); kept in a per-thread
// stack in the runtime (a root of the collector), as save_outer's states are.
std::uint32_t save_host_();
void restore_host_(std::uint32_t level);
SNAKEHEAD_INLINE std::uint32_t save_host() { return ctx().host_fault ? save_host_() : 0; }
SNAKEHEAD_INLINE void clear_host()
{
    Context& c = ctx();
    c.host_fault = false;
    c.host_raised = nullptr;
}
SNAKEHEAD_INLINE void restore_host(std::uint32_t level)
{
    clear_host();
    if (level != 0) [[unlikely]]
        restore_host_(level);
}
// The exception a host function raised, made (from the class and message it named) or as it
// gave it, no longer staged.
BaseException* take_host_exception();
// After an entry's script code: what host code raised inside it and nothing took becomes the
// entry's exception object (fault_object; true), unless an exception is pending, which wins.
// Clears it either way.
SNAKEHEAD_COLD bool host_left_();
SNAKEHEAD_INLINE bool host_left() { return ctx().host_fault ? host_left_() : false; }

#if defined(SNAKEHEAD_THREADS)
// Whether the program's data is shared yet (SPEC.md 5.3 T7). Until a second thread is there nothing is: a module
// variable's objects are its one thread's own, as in a program without threads, and no store publishes any. The
// first start() publishes all that the module variables reach (begin_sharing), before the thread runs. For the
// thread that is there already it changes in a call it makes, between two operations and never in one.
// Never cleared.
#if defined(SNAKEHEAD_THREADS_MET)   // (a test's: shared from the beginning)
inline std::atomic<bool> threads_met{true}, all_shared{true};
#else
inline std::atomic<bool> threads_met{false}, all_shared{false};
#endif
#if defined(SNAKEHEAD_THREADS_ALONE)
SNAKEHEAD_INLINE constexpr bool one_thread_yet() noexcept { return true; }
#else
SNAKEHEAD_INLINE bool one_thread_yet() noexcept { return !threads_met.load(std::memory_order_relaxed); }
#endif
// On the thread that is there: every module variable's objects published. Called by the first start(), by
// Handle::share(), and by a host before a thread of its own enters script code (snakehead::begin_sharing).
// A fatal error from another thread, in a job, and in an interrupt poll's callback, which runs inside a loop that
// may have asked already.
// (all: also the variables that the compiler found no started thread's code to touch, which the first start() leaves
// to the main thread (stored_own_global): what a host asks for, whose threads may enter anywhere.)
void begin_sharing(bool all = false);
#if defined(SNAKEHEAD_NATIVE_MODULE)
extern constinit thread_local bool in_poll;
#else
inline constinit thread_local bool in_poll = false;   // (interrupt.cpp)
#endif
#if defined(SNAKEHEAD_SHARE_AT_CALL)
// A test's: the data is shared at the SNAKEHEAD_SHARE_AT'th (an environment variable) construction of an object of the
// program's or call of a function value: places where a start() may be, as no loop that asked once has one.
void share_sometimes();
#else
SNAKEHEAD_INLINE void share_sometimes() noexcept {}
#endif
// (another thread's entry before that: the fatal error. core.cpp)
SNAKEHEAD_COLD void other_thread_entered(const Context* c);
inline std::atomic<const Context*> first_entered{nullptr};
SNAKEHEAD_INLINE void note_entry(const Context* c)
{
    if (first_entered.load(std::memory_order_relaxed) != c) [[unlikely]]
        other_thread_entered(c);
}
// A host's thread between two entries of the outermost depth runs no script code and may not come back for long: no stop of the
// collector's waits for it then (threads.cpp; docs/design/threads-gc.md section 3).
void leave_outermost() noexcept;
void enter_outermost();
// (from the entry's begin to its end; no destructor: a fatal error jumps out of it)
SNAKEHEAD_INLINE void at_entry(std::uint32_t depth)
{
    if (depth == 0)
        enter_outermost();
}
SNAKEHEAD_INLINE void after_entry(std::uint32_t depth) noexcept
{
    if (depth == 0)
        leave_outermost();
}
#else
SNAKEHEAD_INLINE void at_entry(std::uint32_t) noexcept {}
SNAKEHEAD_INLINE void after_entry(std::uint32_t) noexcept {}
#endif

// A host entry (main: run_main's): f() under its record, at one more script depth. The exception it
// leaves pending is the outcome; a fatal error lands here (setjmp gives 2) unless the record is
// run_main's.
template <class F>
SNAKEHEAD_NOINLINE Outcome enter_as(bool main, F& f)
{
    Recovery r;
#if defined(SNAKEHEAD_DEBUG)
    if (snakehead::gc::in_finalizer()) [[unlikely]]
        finalizer_misuse("runs script code");
#endif
    if (ctx().stopped != Fatal::none) [[unlikely]]
        return Outcome{nullptr, ctx().stopped, true};
#if defined(SNAKEHEAD_THREADS)
    note_entry(&ctx());
#endif
    if (!main)
        at_entry(snakehead::gc::unrooted_frames());
    // (set before setjmp and not changed after: read after a longjmp)
    const std::uint32_t host = save_host();
    const std::uint32_t rooted = ctx().rooted_depth;
    const std::uintptr_t stack = enter_stack();
    ctx().fault_object = nullptr;
    Outcome out;
    if (setjmp(r.jump) == 0) {
        r.is_main = main;
        push_recovery(&r);
        snakehead::gc::set_unrooted_frames(snakehead::gc::unrooted_frames() + 1);
        // the program's main: its frames are compiled code, kept in the shadow stack
        if (main)
            ctx().rooted_depth = snakehead::gc::unrooted_frames();
        f();
        snakehead::gc::set_unrooted_frames(snakehead::gc::unrooted_frames() - 1);
        pop_recovery(&r);
        if (host_left() || entry_uncaught())
            out = Outcome{ctx().fault_object, Fatal::none, true};
    } else {   // a fatal error (fatal(): the record is popped, the depths put back)
        out = Outcome{nullptr, ctx().stopped, true};
    }
    restore_host(host);
    ctx().rooted_depth = rooted;
    detail::leave_stack(stack);
    if (!main)
        after_entry(r.script_depth);
    return out;
}

}  // namespace detail

// For the host: run f() as script code (guarded_call's successor). A host function that
// re-enters script code uses it, and an engine that calls update() node by node.
template <class F>
Outcome enter(F&& f)
{
    return detail::enter_as(false, f);
}

// For the host: body(i) for i in [0, n) under one record (guarded_loop's successor); after an
// exception left body(i), on_raised(i, e) runs (e the object; see Outcome) and the loop goes on
// with i + 1. Returns the fatal error that stopped it, or Fatal::none.
template <class B, class E>
SNAKEHEAD_NOINLINE Fatal enter_each(std::int64_t n, B&& body, E&& on_raised)
{
    Recovery r;
#if defined(SNAKEHEAD_DEBUG)
    if (snakehead::gc::in_finalizer()) [[unlikely]]
        finalizer_misuse("runs script code");
#endif
    if (ctx().stopped != Fatal::none) [[unlikely]]
        return ctx().stopped;
#if defined(SNAKEHEAD_THREADS)
    detail::note_entry(&ctx());
#endif
    detail::at_entry(snakehead::gc::unrooted_frames());
    const std::uint32_t host = detail::save_host();
    const std::uintptr_t stack = detail::enter_stack();
    ctx().fault_object = nullptr;
    if (setjmp(r.jump) != 0) {
        const Fatal kind = ctx().stopped;
        detail::leave_stack(stack);
        detail::restore_host(host);
        detail::after_entry(r.script_depth);
        return kind;
    }
    push_recovery(&r);
    snakehead::gc::set_unrooted_frames(r.script_depth + 1);
    for (std::int64_t i = 0; i < n; ++i) {
        body(i);
        if (detail::host_left() || entry_uncaught())
            on_raised(i, ctx().fault_object);
    }
    snakehead::gc::set_unrooted_frames(r.script_depth);
    pop_recovery(&r);
    detail::leave_stack(stack);
    detail::restore_host(host);
    detail::after_entry(r.script_depth);
    return Fatal::none;
}

// For the host: run f(); true if an exception left it (the host reports it: fault_name(),
// fault_exception()) or it was stopped (stopped()).
template <class F>
bool guarded_call(F&& f)
{
    return !detail::enter_as(false, f);
}

// For the host: body(i) for i in [0, count) under one record; after an exception left body(i),
// on_fault(i) runs and the loop goes on with i + 1.
template <class Body, class OnFault>
void guarded_loop(std::int64_t count, Body&& body, OnFault&& on_fault)
{
    enter_each(count, body, [&](std::int64_t i, BaseException*) { on_fault(i); });
}

// The entry of a stand-alone program: an uncaught exception ends it the way an uncaught exception ends a CPython program (exit status 1); a fatal error
// with status 1 too (the report says it is a fatal error).
int run_main(void (*body)(), int argc, char** argv);
// The same, for a program whose main guard (`if __name__ == "__main__": main()`) calls body: an
// exception body leaves gets the guard's <module> frame at [line] as its outermost (E3).
int run_main(void (*body)(), int argc, char** argv, const Function* top, std::int32_t line);
// What run_main runs once the program and its threads ended (stdlib/atexit.py): one function, a module's own
template <class>
class fn;
void at_exit(fn<void()> run) noexcept;

// The entry of a host's own program (a driver): sys.argv is set and body runs at script depth
// 0, so it may collect between the host entries it makes (guarded_call, guarded_loop).
int run_host(void (*body)(), int argc, char** argv);

}  // namespace snakehead
