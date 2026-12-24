// SPDX-License-Identifier: MIT
// Snakehead runtime, errors: faults, fatal errors, the recovery stack and the context's error
// state, the depth count, the guards that hide setjmp (try_finally, try_, with_) and the host
// entries (enter, enter_each, guarded_call, guarded_loop, run_main, run_host). Included by
// core.hpp (before int.hpp, which faults), not on its own: the macros and the standard headers
// are its. The exception classes are exceptions.hpp's.
//
// Where leaves it (COMPILER.md "Exceptions (planned)", step 2 of question 1, C1): every
// error of a runtime operation is an exception object of CPython's class. fault() and its
// family still jump (longjmp) to the innermost recovery record, after making that object; a
// try_'s record and a cleanup record (try_finally, with_) make it the pending exception there,
// which the except clauses, the finally and __exit__ see as any other, and the generated code
// tests after the guard; a host entry ends the jump and hands the object to the host (Outcome).
// A generator's region (region_step, generators.hpp) makes it pending too (C3), so a
// finally with a yield suspends with it held. A fault with no object (one raised while its object was being made) goes on
// outward everywhere. A fatal error
// (4.4) is apart: fatal() runs no cleanup.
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
    value = 4,           // a value the subset cannot represent (4.3, rows 17 and 18)
};

// Writes "fatal: <text>" (flushing stdout first) and stops as above.
[[noreturn]] SNAKEHEAD_COLD void fatal(Fatal kind, const char* text);
// Ends the process with status 1 (every kind), the report already written: where a
// fatal error cannot be handed to a host (a job's thread, for now).
[[noreturn]] SNAKEHEAD_COLD void fatal_exit(Fatal kind);

// -- faults ------------------------------------------------------------------------------
//
// A fault is reported where it happened by the return address of the fault
// function: the checks are inlined into the generated function, so that
// address is inside it, and debug information (and later the compiler's source
// map) turns it into a C++ and a Python line. No location is passed at the
// check, which keeps `a + b` and `xs[i]` plain.
//
// Each fault makes the exception object of its kind's class first (fault_class: IndexError's for
// FaultKind::IndexError, ...), with args = (message,), and a KeyError's args = (key,) (dict.hpp's
// fault_key); the report still prints the kind and the message (until E3).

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
    Uncaught,       // a user exception that reached a host entry (fault_name: its type)
};

[[noreturn]] SNAKEHEAD_COLD void fault(FaultKind kind, const char* message);
// A fault whose message is made at the fault (a KeyError's key); the text is copied.
[[noreturn]] SNAKEHEAD_COLD void fault_message(FaultKind kind, const char* text, std::size_t size);
// fault_built's two steps: the message is copied into the runtime (any length), then raised.
void fault_stage(const char* text, std::size_t size);
[[noreturn]] SNAKEHEAD_COLD void fault_staged(FaultKind kind);
// The same with the exception's args made by the caller (a ListObject<Any>, the tuple): the staged
// text is still the report's message. dict.hpp's fault_key passes (key,).
[[noreturn]] SNAKEHEAD_COLD void fault_staged_args(FaultKind kind, Object* args);
// ... left pending: an exception of the kind with these args, whose text is kept as text
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_with_args(FaultKind kind, const char* text, std::size_t size, Object* args);
// A TypedDict's key it does not have (core.hpp's key_check, del_key): KeyError(key), as CPython's,
// raised (pending).
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_missing_key(const char* key);
// The same fault again with its own object (null: one is made), as Job::result() passes on a
// job's fault: the object keeps its args, and its __context__ is set as a raise sets it.
[[noreturn]] SNAKEHEAD_COLD void fault_again(FaultKind kind, const char* text, std::size_t size, BaseException* e,
                                              bool uncatchable = false);

// The text of a message for the report, which make() writes into out from the value at from; what
// CPython's report says where making it raises ("<exception str() failed>"), as nothing is raised
// here.
SNAKEHEAD_COLD void report_text(void (*make)(const void* from, std::string& out), const void* from, std::string& out);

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
// OverflowError for a float result out of range (x ** y), CPython's errno form: (34, strerror(ERANGE))
[[noreturn]] SNAKEHEAD_COLD void fault_float_range();
[[noreturn]] SNAKEHEAD_COLD void fault_recursion();
// The returning raises int.hpp's operations use (exceptions.hpp declares them with the rest of
// the family; errors.cpp): ZeroDivisionError("division by zero"), E(text) of a kind, and a float
// result out of range (OverflowError, CPython's errno form, as fault_float_range's).
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_zero_division();
// The element reads and stores that say whether they failed (item(), put()): a list's index past either
// end, read and stored, and an int past 64 bits as an index.
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_index_error();
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_store_index();
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_index_size();
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_kind(FaultKind kind, const char* text);
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_kind(FaultKind kind, const char* text, std::size_t size);
SNAKEHEAD_RAISES SNAKEHEAD_COLD void raise_float_range();
[[noreturn]] void refault();   // go on outward after a cleanup
namespace detail {
// A fault landed on a try_'s record or a cleanup record: its object becomes the pending exception
// (CPython's: raised where the fault was; the report of it, if nothing catches it, is the fault's).
// False, changing nothing, when the fault stays a fault and goes on outward after the cleanup:
// one with no object (raised while its object was being made), and an int's overflow, which
// CPython's arbitrary precision never raises (uncatchable until C9).
bool fault_to_pending();
// The fault being unwound is an int's overflow, which no except clause catches (a job keeps it
// for its result(), which faults again with it).
bool fault_uncatchable();
// A raise in a finally or __exit__ run on the fault's way out ended it (cleanup_or_replace).
void fault_replaced();
std::uint32_t save_outer(bool for_job);   // (below, with the host entries)
void restore_outer(std::uint32_t level);
}  // namespace detail
const char* fault_name();      // "IndexError", or the type of an uncaught user exception
// After script code under a host entry returned: true when it left a user exception
// pending, which becomes the entry's fault (Uncaught) and is pending no longer, so it
// cannot surface in later script code. guarded_call and guarded_loop call it.
bool entry_uncaught();

// The parts of an exception the guards read, for code that comes before the class
// (exceptions.hpp): type(e) and e.__traceback__, null for a null e.
const Descriptor* exception_type(const BaseException* e);
Traceback* exception_traceback(const BaseException* e);
// e.__traceback__ as a script reads it (SPEC.md 4.2), and the traceback an __exit__ gets: one
// entry per frame of user code, the native entries of a jump resolved into them here, in place
// (report.cpp, materialize). Null for none.
Traceback* exception_traceback_read(BaseException* e);
// The traceback entry of a frame the pending exception passes (exceptions.hpp).
SNAKEHEAD_COLD void tb_here(const Function* f, std::int32_t line);

// -- recovery points ---------------------------------------------------------------------

// A record on the runtime's recovery stack. A fault jumps to the innermost
// record, popping it: a try_'s record, a cleanup record and a generator region's make it the
// pending exception (detail::fault_to_pending); a host-entry record returns "faulted" to the host. A fatal error passes the handler and cleanup
// records and lands on the innermost entry (setjmp returns 2 there). Generated code does not use
// these directly; the guards below do.
enum class RecoveryRole : std::uint8_t {
    cleanup,   // try_finally, with_: its cleanup runs
    entry,     // a host entry (enter, enter_each, guarded_call, guarded_loop)
    main,      // run_main's entry: a fatal error there ends the program
    handler,   // a try_ with except clauses, a generator's region: the fault becomes the pending exception
};
// A record a fatal error passes, and that a raise does not count as a place that tests.
inline bool passes_fatal(RecoveryRole role) { return role == RecoveryRole::cleanup || role == RecoveryRole::handler; }
struct Recovery {
    std::jmp_buf jump;
    Recovery* outer = nullptr;
    std::uint32_t depth = 0;          // the recursion depth to go back to
    std::uint32_t script_depth = 0;   // the host entries under way, to go back to
    std::uint64_t host_calls = 0;     // the host calls under way when it was pushed
    BaseException* handling = nullptr;   // the exception being handled, to go back to
    std::uint32_t outer_level = 0;       // the states kept aside (save_outer) when it was pushed
    RunningLink* running = nullptr;      // the innermost generator running when it was pushed
    std::uint32_t repr_level = 0;        // the reprs under way (repr_guard) when it was pushed
    void* shadow_frames = nullptr;       // the shadow stack's innermost frame, to go back to
    RecoveryRole role = RecoveryRole::cleanup;
    // A try's record: whether the clause that takes e cannot show its traceback (no `as` name,
    // a body that cannot raise or read the exception: the compiler's snakehead::quiet); then the
    // jump records no frames (null: it always does)
    bool (*quiet)(const BaseException* e) = nullptr;
#if defined(__EMSCRIPTEN__)
    // The frames of record holders alive when it was pushed, its own included (Context::holders):
    // the walk of the JavaScript stack finds the frame holding it by this count (report.cpp)
    std::uint32_t holders = 0;
#endif
};

// FaultInfo and Context have no default member initializers: the one Context of each thread
// (below) spells out its first values, since MSVC constant-initializes a thread_local only of a
// type without them (otherwise every access checks an on-demand initialization).
struct FaultInfo {
    FaultKind kind;
    const char* message;
    std::size_t message_size;   // the message's length: a str may hold a NUL
    void* address;   // the return address of the fault function
    // Set from a fault until a host entry catches it: a fault while it is set (in a cleanup
    // on the way out) replaces it, and the first becomes the report's context, as CPython's
    // "During handling of the above exception".
    bool pending;
    bool has_context;
    FaultKind context_kind;
    void* context_address;
};

struct Context {
    Recovery* recovery;    // innermost record
    BaseException* raised; // the pending exception (a root of the collector)
    // The exception being handled (a root): what an except clause took, or what was in flight
    // when a finally or __exit__ began; what sys.exception() and a bare raise read, and what a
    // new raise takes as its __context__ (COMPILER.md "Exceptions", question 2).
    BaseException* handling;
    // The object of the fault being unwound, then of the last fault a host entry caught (a root,
    // until the next entry starts): its Outcome.
    BaseException* fault_object;
    FaultInfo fault;       // the fault being unwound
    // The activations that may still begin under `limit` (count_in()): it counts down, so that one
    // instruction counts and tests. Negative only after a limit set below the depth under way.
    std::int32_t depth_left;
    std::uint32_t limit;   // the recursion limit this thread counts from (follow_limit())
    // The lowest address the native stack may reach at a counted activation (stack_short()), set
    // at each host entry (detail::enter_stack()); 0: not known, only the depth is tested.
    // The thread's own, but that sys.setrecursionlimit() on another thread writes the highest
    // address here: every count then looks at the limit (detail::count_slow()).
    std::atomic<std::uintptr_t> stack_low;
    Fatal stopped;         // a fatal error stopped script code (until restart())
    std::uint64_t allocations;   // objects allocated so far (host_call compares it)
    // Host functions under way, called from script code (host_call): a fault must not unwind
    // past one, since the host's frames would be jumped over (4.3); unwind() checks.
    std::uint64_t host_calls;
    // An exception a host function raised (snakehead_host_fault or snakehead_host_raise,
    // snakehead/host.h): its caller raises it when the host function returns, so no frame of the
    // host is jumped over (specification 5.2 B4). host_raised is the object the host gave (a root
    // until it is raised); without one, host_fault_make makes one of the class the host named,
    // with the message the host gave.
    bool host_fault;
    BaseException* (*host_fault_make)();
    BaseException* host_raised;
    // The states kept aside by save_outer under way (errors.cpp): a fault landing on a record
    // drops those kept inside it, whose code it jumped past (unwind()).
    std::uint32_t outer_level;
    // The innermost generator or coroutine running (its next() under way), each linked to the one
    // running when it was resumed (a RunningLink in its next()'s frame, generators.hpp): a jump to
    // a record finishes those it leaves, which "already executing" would otherwise see running.
    RunningLink* running;
    // The objects whose generated __repr__ is under way on this thread (repr_guard), counted:
    // a fault's jump puts the count back to its record's, dropping the entries it jumped past.
    std::uint32_t repr_level;
#if defined(__EMSCRIPTEN__)
    // The frames alive of the functions that hold a recovery record (HolderFrame), whether or not
    // their record is still pushed (a finally or __exit__ runs in its holder's frame after the pop).
    // A jump puts it back to its record's.
    std::uint32_t holders;
#endif
    // The innermost frame of the shadow stack (snakehead/gc/shadow.hpp: measured only, under
    // SNAKEHEAD_SHADOW_STACK=ctx). A jump to a record puts back the record's, as it puts back
    // the depth: the frames it jumps past run no destructor that would unlink them.
    void* shadow_frames;
    // The unrooted frames (script_depth()) at which every frame under way is rooted, so that a
    // safe point of compiled code may collect (snakehead::shadow::safe_point): the depth inside
    // the program's main entry (run_main), whose frames are all compiled code; ~0 when none.
    std::uint32_t rooted_depth;
#if defined(SNAKEHEAD_THREADS)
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
#if defined(__EMSCRIPTEN__)
inline constexpr std::uint32_t default_depth_limit = 200;
#else
inline constexpr std::uint32_t default_depth_limit = 1000;
#endif
// The limit under way, the process's as CPython's is: every thread's depth is compared with this
// one value (sys::setrecursionlimit(), which on WebAssembly never raises it past the default).
// Each thread counts its own depth, down from the limit it last saw (Context::limit).
inline constinit std::atomic<std::uint32_t> depth_limit{default_depth_limit};

// The limit bounds the depth, and the native stack may hold less (SPEC.md 4.3): beside the depth,
// each place that counts it compares the stack's address with Context::stack_low, and the runtime's
// own recursions over nested values test it alone. The frame's address, not a local's, which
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
inline constinit thread_local Context context = {
    .recovery = nullptr,
    .raised = nullptr,
    .handling = nullptr,
    .fault_object = nullptr,
    .fault = {FaultKind::IndexError, nullptr, 0, nullptr, false, false, FaultKind::IndexError, nullptr},
    .depth_left = static_cast<std::int32_t>(default_depth_limit),
    .limit = default_depth_limit,
    .stack_low = 0,
    .stopped = Fatal::none,
    .allocations = 0,
    .host_calls = 0,
    .host_fault = false,
    .host_fault_make = nullptr,
    .host_raised = nullptr,
    .outer_level = 0,
    .running = nullptr,
    .repr_level = 0,
#if defined(__EMSCRIPTEN__)
    .holders = 0,
#endif
    .shadow_frames = nullptr,
    .rooted_depth = ~std::uint32_t{0},
#if defined(SNAKEHEAD_THREADS)
    .outer_kept = nullptr,
    .host_kept = nullptr,
#endif
};
SNAKEHEAD_INLINE Context& ctx() { return context; }

// `return NotImplemented` of a method whose result is a bool (__eq__, __lt__): false, and this mark, which
// the comparison clears before it calls the method and reads after it (Asking).
inline constinit thread_local bool declined = false;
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
SNAKEHEAD_INLINE const Context& roots_context() { return ctx(); }
#endif
// The activations under way (enter(), recursion_guard).
SNAKEHEAD_INLINE std::uint32_t depth_of(const Context& c) { return c.limit - static_cast<std::uint32_t>(c.depth_left); }
SNAKEHEAD_INLINE void set_depth(Context& c, std::uint32_t depth) { c.depth_left = static_cast<std::int32_t>(c.limit - depth); }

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
// Counts an activation: false, with nothing counted, where it is one too many, past the limit or
// past the stack.
[[nodiscard]] SNAKEHEAD_INLINE bool count_in(Context& c)
{
#if defined(__x86_64__) && defined(__GNUC__) && !defined(_MSC_VER)
    // Each function of a program does this. In C++ it is nine instructions, and __builtin_frame_address()
    // keeps a frame pointer in the function; these are four, and none.
    __asm__ goto("decl %c[left](%[c])\n\tjs %l[slow]\n\tcmpq %%rsp, %c[low](%[c])\n\tja %l[slow]"
                 : : [c] "r"(&c), [left] "i"(__builtin_offsetof(Context, depth_left)), [low] "i"(__builtin_offsetof(Context, stack_low))
                 : "cc", "memory" : slow);
    return true;
slow:
    return detail::count_slow(c);
#else
    if (--c.depth_left < 0) [[unlikely]]   // (tested alone, so that it is the decrement's own flag)
        return detail::count_slow(c);
    if (below_stack_low(c)) [[unlikely]]
        return detail::count_slow(c);
    return true;
#endif
}
SNAKEHEAD_INLINE void count_out(Context& c) { ++c.depth_left; }
// The limit's test for an activation that begins no other (enter_leaf()): nothing reads the depth
// before its end, so it writes no count. Two functions of a program that call each other in a
// loop's body otherwise add to one word again and again, each waiting for the last. The stack is
// its caller's to test, which leaves far more room than such a function takes. In a program with
// threads, the mark that another one's sys.setrecursionlimit leaves in stack_low is looked for:
// what that thread tells this one next must find the new limit here.
[[nodiscard]] SNAKEHEAD_INLINE bool may_count_in(Context& c)
{
#if defined(SNAKEHEAD_THREADS)
    const bool changed = c.stack_low.load(std::memory_order_relaxed) == UINTPTR_MAX;
#else
    constexpr bool changed = false;
#endif
    if (c.depth_left > 0 && !changed) [[likely]]
        return true;
    if (!count_in(c))   // (the limit may have been changed since the thread last looked)
        return false;
    count_out(c);
    return true;
}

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
// new stack; low null: the thread's own again. Without it such a stack is guarded by the depth
// alone. (C: snakehead_set_stack.)
void set_stack(void* low, std::size_t size);

inline void push_recovery(Recovery* r)
{
    Context& c = ctx();
    r->outer = c.recovery;
    r->depth = depth_of(c);
    r->script_depth = snakehead::gc::unrooted_frames();
    r->host_calls = c.host_calls;
    r->handling = c.handling;
    r->outer_level = c.outer_level;
    r->running = c.running;
    r->repr_level = c.repr_level;
#if defined(__EMSCRIPTEN__)
    r->holders = c.holders;
#endif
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
// B19): an exception the host handed on (host_raise) is pending, and the caller's test after the
// call takes it outward; otherwise the fault the host reported goes on outward as before.
SNAKEHEAD_RAISES void reentry_failed();

namespace detail {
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

// Generated code calls a host function through these: while it runs, a fault in script code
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

template <class F, class... A>
SNAKEHEAD_INLINE decltype(auto) host_call(F&& f, A&&... a)
{
    Context& c = ctx();
    const std::uint64_t allocations = c.allocations;
    ++c.host_calls;
    if constexpr (std::is_void_v<std::invoke_result_t<F, A...>>) {
        if (!c.host_fault) [[likely]]
            f(std::forward<A>(a)...);
        if (c.allocations != allocations && !c.host_fault) [[unlikely]]
            detail::host_allocated();
        detail::host_returned(c);
    } else if constexpr (!std::is_reference_v<std::invoke_result_t<F, A...>>) {
        if (c.host_fault) [[unlikely]] {
            detail::host_returned(c);
            return std::invoke_result_t<F, A...>{};
        }
        auto result = f(std::forward<A>(a)...);
        if (c.allocations != allocations && !c.host_fault) [[unlikely]]
            detail::host_allocated();
        detail::host_returned(c);
        return result;
    } else {
        decltype(auto) result = f(std::forward<A>(a)...);
        if (c.allocations != allocations && !c.host_fault) [[unlikely]]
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

// The frame of a function that holds a recovery record (try_finally, catching_faults,
// with_entered, enter_as, enter_each, region_step), counted while it is alive: on WebAssembly the
// walk of the JavaScript stack, which has no stack addresses to compare with the record's, tells
// the frame holding the record a jump goes to by this count (report.cpp, walk_stack). Declared
// before the setjmp; a jump out of the frame skips the destructor, and the record it lands on puts
// the count back.
#if defined(__EMSCRIPTEN__)
struct HolderFrame {
    HolderFrame() { ++ctx().holders; }
    ~HolderFrame() { --ctx().holders; }
    HolderFrame(const HolderFrame&) = delete;
    HolderFrame& operator=(const HolderFrame&) = delete;
};
#define SNAKEHEAD_HOLDER_FRAME() ::snakehead::HolderFrame snk_holder_frame_
#else
#define SNAKEHEAD_HOLDER_FRAME() static_cast<void>(0)
#endif

// The compiler declares one at the entry of each function on a recursive cycle
// (`snakehead::recursion_guard depth;`): past depth_limit nested calls, or
// where the native stack is nearly used up, it
// faults with RecursionError. A fault does not run the destructor; the recovery
// point it lands on puts the depth back instead.
class recursion_guard {
public:
    SNAKEHEAD_INLINE recursion_guard() : c_(ctx())
    {
        if (!count_in(c_)) [[unlikely]]
            fault_recursion();
    }
    SNAKEHEAD_INLINE ~recursion_guard() { count_out(c_); }
    recursion_guard(const recursion_guard&) = delete;
    recursion_guard& operator=(const recursion_guard&) = delete;

private:
    Context& c_;
};

// The guard of a generated __repr__ that may reach its own object again (a dataclass's on a
// cycle), as reprlib.recursive_repr wraps CPython's: an object whose repr is already under way
// on this thread gives "..." (`if (guard.running()) return snakehead::str("...");`). The entries
// are the objects' addresses, compared only, never traced: an entry is the `this` of a frame
// still under way, and leaves with it. The destructor drops it on a return, a pending exception's
// included; a fault's jump drops those it jumps past (Context::repr_level, unwind()).
std::int64_t repr_enter(const void* self);   // self's place on the stack; -1: its repr is under way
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

// -- the depth count (specification 4.3; COMPILER.md "Exceptions", question 4) ------------------
//
// One count per activation of a user function and per resumption of a generator or coroutine,
// in the same counter as recursion_guard (which the compiler still writes on call-graph cycles
// until C1 writes these instead):
//
//     if (!snakehead::enter()) [[unlikely]]   // count_in(): nothing is counted and
//         return {};                         // RecursionError is pending; the caller's test adds
//     snakehead::activation depth_;          // its line. The destructor is count_out().
//
// Nothing jumps over an activation's destructor but a fatal error, whose host entry puts the
// depth back from its record. Each thread counts its own (a job's starts at 0).

namespace detail {
// Debug builds: something was left pending where nothing may be (a test left out, question 1
// rule 2): a fatal error naming where. Not inlined.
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

// The same for a function that begins no other activation: the test alone.
[[nodiscard]] SNAKEHEAD_INLINE bool enter_leaf()
{
    Context& c = ctx();
    expect_clear("at a function's entry");
    if (!may_count_in(c)) [[unlikely]] {
        raise_recursion();
        return false;
    }
    return true;
}

// What `depth_` is in such a function: nothing to count out.
class leaf_activation {
public:
    SNAKEHEAD_INLINE leaf_activation() : c_(ctx()) {}
    SNAKEHEAD_INLINE Context& context() const { return c_; }
    leaf_activation(const leaf_activation&) = delete;
    leaf_activation& operator=(const leaf_activation&) = delete;

private:
    Context& c_;
};

class activation {
public:
    // the context kept, as recursion_guard keeps it: the destructor looks up no thread-local
    SNAKEHEAD_INLINE activation() : c_(ctx()) {}
    SNAKEHEAD_INLINE ~activation() { count_out(c_); }
    SNAKEHEAD_INLINE Context& context() const { return c_; }
    activation(const activation&) = delete;
    activation& operator=(const activation&) = delete;

private:
    Context& c_;
};

// A traceback of the fault being unwound, in CPython's form: the Python file,
// line and source from the source map (<program>.snkmap beside the executable)
// and the generated C++ line from debug information; less without them.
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
// The safety net after a try, with or generator loop that the compiler found lets no exception
// out (Effects): a fault that the statement turned into the pending exception and that no clause
// caught, which happens only when Effects' tables miss a class a runtime function faults with, goes
// on outward as the fault it was, instead of staying pending where no code checks for it.
[[noreturn]] SNAKEHEAD_COLD void raise_onward();
SNAKEHEAD_INLINE void onward_if_raised()
{
    if (raised()) [[unlikely]]
        raise_onward();
}
// The same in a generator's body, where a GeneratorExit that close() delivered at a yield is
// pending by design (Effects does not count it): that one stays pending, for close().
SNAKEHEAD_COLD void onward_unless_closing_();
SNAKEHEAD_INLINE void onward_unless_closing()
{
    if (raised()) [[unlikely]]
        onward_unless_closing_();
}

// The depth count at a generator's or coroutine's resumption (its next()): an exception may be
// pending there by design (close() and throw() resume it with the exception they deliver), so
// only the depth is tested, with no expect_clear. Past the limit, RecursionError replaces what
// was pending.
[[nodiscard]] SNAKEHEAD_INLINE bool resume()
{
    Context& c = ctx();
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
// false counts nothing. A jump past it puts the count back, as for a host entry.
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
// Linked in from its declaration to its end; a fault's jump past it puts the head back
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

// Until Q1 the runtime calls some of the program's methods without a test after them:
// a class's __eq__, __hash__, __repr__, __str__, __format__, __lt__ and arithmetic operators (dict
// keys, printing, comparing containers). An exception pending where such a method returns (a
// RecursionError from SNK_ENTER, or a raise) goes on as the fault it would
// be, past the runtime's frames to the innermost guard, as an error of a runtime operation does
// (transitional: the jump skips the destructors of those frames' locals, a std::string of a
// container's repr, until Q1 makes those loops test). Such a method declares
// `snakehead::runtime_called snk_onward_;` right under its frame, before SNK_ENTER (so that a
// RecursionError at its entry goes on too). A key function needs none: sort, sorted, min and
// max test after each call (list.hpp).
class runtime_called {
public:
    runtime_called() = default;
    SNAKEHEAD_INLINE ~runtime_called() { onward_if_raised(); }
    runtime_called(const runtime_called&) = delete;
    runtime_called& operator=(const runtime_called&) = delete;
};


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
// does: by hand, not by a destructor, since a fault may jump out of the body (5.2 I1); the
// recovery record the fault lands on puts `handling` back instead.

// -- guards: the setjmp is here, not in generated code -----------------------------------
//
// A function that calls setjmp must still be running when longjmp comes back,
// which holds for these: the body runs inside them. Locals of the generated
// function are captured by reference, so they are in memory and current after
// a longjmp (C leaves only non-volatile locals of the setjmp caller itself
// indeterminate).

// try: body()  finally: cleanup()
// The cleanup runs after a normal exit and after an exception, a fault's too (which becomes
// the pending exception here); the exception stays pending unless the cleanup raises its own.
namespace detail {
// A cleanup run on a fault's way out: `handling` is the fault's object while it runs (a raise in
// it takes that as its __context__), then the fault goes on outward.
template <class Cleanup>
[[noreturn]] void cleanup_on_the_way(Cleanup& cleanup)
{
    Context& c = ctx();
    BaseException* const outer = c.handling;
    c.handling = c.fault_object;
    {
        const shadow::HeldException held(c, outer);   // (outer is in no other root while the cleanup runs)
        cleanup();
    }
    c.handling = outer;
    refault();
}
// As cleanup_on_the_way, for a finally or __exit__ (not a generator's region, C3): a raise in the
// cleanup replaces the fault as CPython's does, the fault's object its __context__ (raise() set
// it from `handling`), and this returns with it pending; otherwise the fault goes on outward.
template <class Cleanup>
SNAKEHEAD_NOINLINE void cleanup_or_replace(Cleanup& cleanup)
{
    Context& c = ctx();
    BaseException* const outer = c.handling;
    c.handling = c.fault_object;
    {
        const shadow::HeldException held(c, outer);
        cleanup();
    }
    c.handling = outer;
    if (c.raised == nullptr)
        refault();
    fault_replaced();
}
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
        const shadow::HeldException held(c, outer);
        cleanup();
    }
    c.handling = outer;
}
}  // namespace detail

template <class Body, class Cleanup>
SNAKEHEAD_NOINLINE void try_finally(Body&& body, Cleanup&& cleanup)
{
    SNAKEHEAD_HOLDER_FRAME();
    Recovery r;
    if (setjmp(r.jump) == 0) {
        push_recovery(&r);
        body();
        pop_recovery(&r);
    } else if (!detail::fault_to_pending()) {
        detail::cleanup_or_replace(cleanup);
        return;   // (the cleanup raised: that exception is pending)
    }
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

// An except clause that cannot show the exception it takes (the compiler's judgement: no `as`
// name, and a body that cannot raise, so no __context__ links to it, and reads no exception):
// a jump to its try records no frames (Recovery::quiet), since nothing will read them.
template <class C>
struct Quiet {
    C clause;
};
template <class C>
Quiet<C> quiet(C clause)
{
    return {std::move(clause)};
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
bool run_except(Quiet<C>& q) { return run_except(q.clause); }

// Whether a clause takes e (Recovery::quiet), and whether it is a quiet one.
template <class C>
struct ClauseOf {
    static bool takes(const BaseException*) { return false; }
    static constexpr bool quiet = false;
};
template <class T, class F>
struct ClauseOf<Except<T, F>> {
    static bool takes(const BaseException* e) { return is_instance(e, &T::descriptor); }
    static constexpr bool quiet = false;
};
template <class... Ts, class F>
struct ClauseOf<Except<OneOf<Ts...>, F>> {
    static bool takes(const BaseException* e) { return (is_instance(e, &Ts::descriptor) || ...); }
    static constexpr bool quiet = false;
};
template <class C, class... Ts, class F>
struct ClauseOf<Except<OneOfAs<C, Ts...>, F>> {
    static bool takes(const BaseException* e) { return (is_instance(e, &Ts::descriptor) || ...); }
    static constexpr bool quiet = false;
};
template <class C>
struct ClauseOf<Quiet<C>> {
    static bool takes(const BaseException* e) { return ClauseOf<C>::takes(e); }
    static constexpr bool quiet = true;
};
// The first clause that takes e decides: e's frames are not recorded when it is a quiet one.
template <class... Clauses>
bool quiet_for(const BaseException* e)
{
    int decided = -1;
    ((decided < 0 && ClauseOf<Clauses>::takes(e) ? (decided = ClauseOf<Clauses>::quiet ? 1 : 0) : 0), ...);
    return decided == 1;
}
template <class... Clauses>
inline constexpr bool any_quiet = (ClauseOf<Clauses>::quiet || ...);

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

namespace detail {
// The body of a try_ with except clauses, under a record where a fault becomes the pending
// exception, which the clauses then see (step 2 of question 1: the record is the transition's
// cost, until no operation jumps).
template <class Body>
SNAKEHEAD_NOINLINE void catching_faults(Body& body, bool (*quiet)(const BaseException*))
{
    SNAKEHEAD_HOLDER_FRAME();
    Recovery r;
    if (setjmp(r.jump) == 0) {
        r.role = RecoveryRole::handler;
        r.quiet = quiet;
        push_recovery(&r);
        body();
        pop_recovery(&r);
    } else if (!fault_to_pending()) {
        refault();
    }
}
template <class C>
inline constexpr bool is_except = false;
template <class T, class F>
inline constexpr bool is_except<Except<T, F>> = true;
template <class C>
inline constexpr bool is_except<Quiet<C>> = is_except<C>;
}  // namespace detail

// try: body()  except ...: ...  else: ...  finally: ...
// The body returns early after a call that raised (`if (snakehead::raised()) return;`), and a
// fault in it lands on the statement's record and is pending there too. The first except clause
// whose type matches takes the exception; one no clause matches stays pending and propagates,
// after the finally. With a finally the whole statement is a cleanup region, so the cleanup also
// runs after a fault in a clause or in else.
template <class Body, class... Clauses>
void try_(Body&& body, Clauses... clauses)
{
    // In a cleanup on a fault's way out (a fault that stays one, a generator's region), the
    // fault is kept aside while the statement runs: the faults it catches are its own, and the
    // fault goes on outward after the cleanup (as a host entry's save_outer).
    std::uint32_t outer = 0;
    if constexpr ((detail::is_except<Clauses> || ...))
        outer = ctx().fault.pending ? detail::save_outer(false) : 0;
    auto statement = [&] {
        if constexpr ((detail::is_except<Clauses> || ...))
            detail::catching_faults(body, detail::any_quiet<Clauses...> ? &detail::quiet_for<Clauses...> : nullptr);
        else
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
    if (outer != 0) [[unlikely]]
        detail::restore_outer(outer);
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
// __exit__ gets the exception leaving the block (a fault's too), or nullptr; its true return
// suppresses it.
namespace detail {

// with_ after __enter__: run() under a cleanup region that calls __exit__. fn and line: the
// frame and the line of the `with`, for the entry of an exception __enter__ or __exit__ raises
// (question 3); fn null: no entry.
template <class Manager, class Run>
SNAKEHEAD_NOINLINE bool with_entered(const Function* fn, std::int32_t line, Manager* manager, Run&& run)
{
    SNAKEHEAD_HOLDER_FRAME();
    if (raised()) {   // __enter__ raised
        if (fn != nullptr)
            tb_here(fn, line);
        return false;
    }
    Recovery r;
    if (setjmp(r.jump) == 0) {
        push_recovery(&r);
        run();
        pop_recovery(&r);
    } else if (!fault_to_pending()) {   // else __exit__ gets the fault's exception, and may suppress it
        auto exit_no_exception = [manager] { run_exit(manager, nullptr); };
        cleanup_or_replace(exit_no_exception);
        if (fn != nullptr)   // (__exit__ raised its own)
            tb_here(fn, line);
        return false;
    }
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

// What a host entry returns: whether script code ended normally, left an exception (the object,
// no longer pending: a fault's, or the script's own uncaught one), or was stopped by a fatal error.
struct Outcome {
    BaseException* raised = nullptr;   // the exception that left the script code (null for a
                                       // fault raised while its object was being made)
    Fatal stopped = Fatal::none;       // a fatal error: rebuild the scene or exit, then restart()
    bool failed = false;               // an exception left the script code, or it was stopped
    inline explicit operator bool() const { return !failed; }
};

// The fatal error that stopped script code on this thread (Fatal::none: none). Until restart(),
// every host entry returns it at once without running script code (4.4).
inline Fatal stopped() { return ctx().stopped; }

// After a fatal error, at script depth 0, once the host dropped what it throws away: clears the
// stop, the pending and handled exceptions, the depth and the fault's object. Touches neither the
// heap nor any module's globals.
void restart();

namespace detail {

// The caller's fault state, kept aside while script code runs inside it and put back after: a
// host entry entered while a fault is unwinding (a cleanup on the fault's way out that calls a
// host function, which re-enters script code), and a job run on the caller's thread (result() of
// a job still queued, or every job with no threads). Kept: the fault (its message and its
// context's copied), its object, the pending and the handled exceptions, the host function's
// fault, and for a job the depth. Cleared for the code inside: the fault and its object, the
// pending exception and the host function's fault; for a job also the handled exception (a job
// starts with none: it is of the caller's heap) and the depth (a job starts at 0). Kept in a
// per-thread stack in the runtime, not in the frame that saves, so no destructor is skipped when
// a fatal error jumps past it; restore_outer(level) drops what such a jump left above it.
// Returns the level to give restore_outer.
std::uint32_t save_outer(bool for_job);
void restore_outer(std::uint32_t level);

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
inline std::atomic<bool> threads_met{true};
#else
inline std::atomic<bool> threads_met{false};
#endif
SNAKEHEAD_INLINE bool one_thread_yet() noexcept { return !threads_met.load(std::memory_order_relaxed); }
// On the thread that is there: every module variable's objects published. Called by the first start(), by
// Handle::share(), and by a host before a thread of its own enters script code (snakehead::begin_sharing).
// A fatal error from another thread, in a job, and in an interrupt poll's callback, which runs inside a loop that
// may have asked already.
void begin_sharing();
inline constinit thread_local bool in_poll = false;   // (interrupt.cpp)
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
#endif

// A host entry's record (role entry, or main for run_main's): f() under it, at one more script
// depth. A fault in f lands here and its object is the outcome; a fatal error lands here too
// (setjmp gives 2) unless the record is run_main's. Entered while a fault is unwinding (from a
// cleanup), the outer fault is kept aside and put back before the entry returns (save_outer):
// the outcome's object is then rooted only until the next collection, and fault_name() and the
// report read the outer fault again.
template <class F>
SNAKEHEAD_NOINLINE Outcome enter_as(RecoveryRole role, F& f)
{
    SNAKEHEAD_HOLDER_FRAME();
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
    // (set before setjmp and not changed after: read after a longjmp)
    const std::uint32_t outer = ctx().fault.pending ? save_outer(false) : 0;
    const std::uint32_t host = save_host();
    const std::uint32_t rooted = ctx().rooted_depth;   // (as outer and host)
    const std::uintptr_t stack = enter_stack();
    ctx().fault_object = nullptr;
    Outcome out;
    switch (setjmp(r.jump)) {
    case 0:
        r.role = role;
        push_recovery(&r);
        snakehead::gc::set_unrooted_frames(snakehead::gc::unrooted_frames() + 1);
        // the program's main: its frames are compiled code, kept in the shadow stack
        if (role == RecoveryRole::main)
            ctx().rooted_depth = snakehead::gc::unrooted_frames();
        f();
        snakehead::gc::set_unrooted_frames(snakehead::gc::unrooted_frames() - 1);
        pop_recovery(&r);
        if (host_left() || entry_uncaught())
            out = Outcome{ctx().fault_object, Fatal::none, true};
        break;
    case 2:   // a fatal error (fatal(): the record is popped, the depths put back)
        out = Outcome{nullptr, ctx().stopped, true};
        break;
    default:   // a fault: its object
        ctx().fault.pending = false;
        out = Outcome{ctx().fault_object, Fatal::none, true};
    }
    restore_host(host);
    ctx().rooted_depth = rooted;
    detail::leave_stack(stack);
    if (outer != 0) [[unlikely]]
        restore_outer(outer);
    return out;
}

}  // namespace detail

// For the host: run f() as script code (guarded_call's successor). A host function that
// re-enters script code uses it, and an engine that calls update() node by node.
template <class F>
Outcome enter(F&& f)
{
    return detail::enter_as(RecoveryRole::entry, f);
}

// For the host: body(i) for i in [0, n) under one record (guarded_loop's successor); after an
// exception left body(i), on_raised(i, e) runs (e the object; see Outcome) and the loop goes on
// with i + 1. Returns the fatal error that stopped it, or Fatal::none.
template <class B, class E>
SNAKEHEAD_NOINLINE Fatal enter_each(std::int64_t n, B&& body, E&& on_raised)
{
    volatile std::int64_t i = 0;   // a local of the setjmp caller, read after longjmp
    SNAKEHEAD_HOLDER_FRAME();
    Recovery r;
#if defined(SNAKEHEAD_DEBUG)
    if (snakehead::gc::in_finalizer()) [[unlikely]]
        finalizer_misuse("runs script code");
#endif
    if (ctx().stopped != Fatal::none) [[unlikely]]
        return ctx().stopped;
    const std::uint32_t outer = ctx().fault.pending ? detail::save_outer(false) : 0;   // (as enter_as)
    const std::uint32_t host = detail::save_host();
    const std::uintptr_t stack = detail::enter_stack();
    ctx().fault_object = nullptr;
    switch (setjmp(r.jump)) {
    case 0:
        break;
    case 2: {
        const Fatal kind = ctx().stopped;
        detail::leave_stack(stack);
        detail::restore_host(host);
        if (outer != 0) [[unlikely]]
            detail::restore_outer(outer);
        return kind;
    }
    default:
        ctx().fault.pending = false;
        detail::clear_host();   // (what host code raised before the fault: the fault replaced it)
        on_raised(static_cast<std::int64_t>(i), ctx().fault_object);
        i = i + 1;
    }
    r.role = RecoveryRole::entry;
    push_recovery(&r);
    snakehead::gc::set_unrooted_frames(r.script_depth + 1);   // again after a fault, which restored it
    while (i < n) {
        body(static_cast<std::int64_t>(i));
        if (detail::host_left() || entry_uncaught())
            on_raised(static_cast<std::int64_t>(i), ctx().fault_object);
        i = i + 1;
    }
    snakehead::gc::set_unrooted_frames(r.script_depth);
    pop_recovery(&r);
    detail::leave_stack(stack);
    detail::restore_host(host);
    if (outer != 0) [[unlikely]]
        detail::restore_outer(outer);
    return Fatal::none;
}

// For the host: run f(); true if it faulted (the fault was caught here, the
// host reports it: fault_name(), fault_exception()) or was stopped (stopped()).
template <class F>
bool guarded_call(F&& f)
{
    return !detail::enter_as(RecoveryRole::entry, f);
}

// For the host: body(i) for i in [0, count) under one recovery point; after a
// fault in body(i), on_fault(i) runs and the loop goes on with i + 1.
template <class Body, class OnFault>
void guarded_loop(std::int64_t count, Body&& body, OnFault&& on_fault)
{
    enter_each(count, body, [&](std::int64_t i, BaseException*) { on_fault(i); });
}

// The entry of a stand-alone program: a fault or an uncaught user exception
// ends it the way an uncaught exception ends a CPython program (exit status 1); a fatal error
// with status 1 too (the report says it is a fatal error).
int run_main(void (*body)(), int argc, char** argv);
// The same, for a program whose main guard (`if __name__ == "__main__": main()`) calls body: an
// exception body leaves gets the guard's <module> frame at [line] as its outermost (E3).
int run_main(void (*body)(), int argc, char** argv, const Function* top, std::int32_t line);

// The entry of a host's own program (a driver): sys.argv is set and body runs at script depth
// 0, so it may collect between the host entries it makes (guarded_call, guarded_loop).
int run_host(void (*body)(), int argc, char** argv);

}  // namespace snakehead
