// SPDX-License-Identifier: MIT
// Jobs (SPEC.md 5.3, J1 and J2), as CPython's concurrent.futures names them:
// InterpreterPoolExecutor(max_workers).submit(f, *args) runs f(*args) on another thread, on a heap
// of its own, and gives a snakehead::Future<R>; future.result() waits for it and delivers what f
// returned to the caller's heap, which adopts the job's heap (snakehead::gc::adopt_heap: the
// objects stay where they are, nothing is copied), or, for a small sendable result, takes a copy
// (send()) so that the job's heap is freed whole.
//
// - The arguments are sendable values (the compiler checks it: numbers, bools, strs, None,
//   tuples (tuple[T, ...] too) and unions of them). They are copied into the job's heap when it is submitted
//   (send()), so the job never refers to the caller's heap and the caller may drop them.
// - The job runs under a host entry of its own, with the runtime context of its thread. Its heap
//   is not collected while it runs (nothing is idle under the entry); at its end the job's thread
//   collects it once and seals it (snakehead::gc::seal_heap), so what the job left unreached is
//   freed there and not on the caller's thread.
// - What leaves the job is raised again by every result(): a user exception (the same object,
//   adopted with the rest of the heap), or a fault (the same kind and message).
// - The job's heap is freed directly, with no collection to wait for, once the job has
//   ended and either its result was taken (the heap adopted, so what is freed is the emptied heap's
//   bookkeeping and its id; or a small sendable result copied, and the heap freed whole) or the Future
//   was let go of (collected, or a submit whose value is not used: drop_job), whichever comes
//   last. A Future dropped before its result is taken lets the job run to its end; its heap is then
//   destroyed with what it holds, on the thread that lets go last. A program waits for its jobs before it exits, as CPython waits for its threads.
// - Each executor has a pool of worker threads (jobs.cpp), started on its first submit and grown up
//   to its max_workers, which take queued jobs oldest first. result() of a job no worker has
//   taken yet runs it on the caller's thread instead of waiting. shutdown(wait) refuses later
//   submits (CPython's RuntimeError) and, with wait, waits for the executor's jobs and joins its
//   workers.
// - An executor of 0 workers (max_workers=None while default_max_workers() is 0: set by the host,
//   SNAKEHEAD_MAX_WORKERS=0, and always on WebAssembly) runs each job at its submit, on the
//   caller's thread, still on its own heap: jobs run one after another in the order they were
//   submitted, so a run's output is the same each time.
#pragma once

#ifndef SNAKEHEAD_IN_MODULE   // as the module snakehead, these are in its global module fragment
#include <atomic>
#include <cstdint>
#include <optional>
#include <string>
#include <tuple>
#include <utility>
#include <variant>
#endif

#include "core.hpp"
#include "list.hpp"
#include "str.hpp"
#include "threads.hpp"

SNAKEHEAD_EXPORT namespace snakehead {

// An Int is sendable: a small word is copied bit for bit, a big integer (SNAKEHEAD_BIGINT, which
// lives on the heap that made it) by its digits into the current heap (bigint::copy), as a str
// is, so a job's result does not point into the job's heap once that heap is freed.

// -- send(x): a sendable value copied into the current heap ------------------------------------

template <class T>
    requires(std::is_arithmetic_v<T> || std::is_enum_v<T>)
T send(const T& x)
{
    return x;
}
inline Int send(const Int& x)
{
#if SNAKEHEAD_BIGINT
    if (bigint::is_big(x.word())) [[unlikely]]
        return Int::of_word(bigint::copy(x.word()));
#endif
    return x;
}
inline NoneType send(const NoneType& x) { return x; }
inline std::monostate send(const std::monostate& x) { return x; }
inline str send(const str& s) { return s.object() == nullptr ? str() : str(s.view()); }
template <class A, class B>
std::pair<A, B> send(const std::pair<A, B>& p)
{
    return std::pair<A, B>{send(p.first), send(p.second)};
}
template <class... Ts>
std::tuple<Ts...> send(const std::tuple<Ts...>& t)
{
    return std::apply([](const auto&... x) { return std::tuple<Ts...>{send(x)...}; }, t);
}
// (by index, not std::visit: see trace_alternatives)
template <class... Ts, std::size_t... I>
std::variant<Ts...> send_alternatives(const std::variant<Ts...>& v, std::index_sequence<I...>)
{
    std::variant<Ts...> out;
    ((v.index() == I ? void(out.template emplace<I>(send(*std::get_if<I>(&v)))) : void()), ...);
    return out;
}
template <class... Ts>
std::variant<Ts...> send(const std::variant<Ts...>& v)
{
    return send_alternatives(v, std::index_sequence_for<Ts...>{});
}

// tuple[T, ...] (a *args value): a new tuple of the items, each sent
template <class T>
tuple_of<T> send(const tuple_of<T>& xs)
{
    tuple_of<T> out;
    const std::int64_t n = xs.size().value();
    for (std::int64_t i = 0; i < n; ++i)
        out.append(send(xs.unchecked(i)));
    return out;
}

// Whether every value of T is sendable (send() copies it whole: no list, dict, set or instance
// anywhere in it).
namespace detail {
template <class T>
struct is_sendable : std::bool_constant<std::is_arithmetic_v<T> || std::is_enum_v<T>> {};
template <>
struct is_sendable<Int> : std::true_type {};
template <>
struct is_sendable<NoneType> : std::true_type {};
template <>
struct is_sendable<std::monostate> : std::true_type {};
template <>
struct is_sendable<str> : std::true_type {};
template <class A, class B>
struct is_sendable<std::pair<A, B>> : std::bool_constant<is_sendable<A>::value && is_sendable<B>::value> {};
template <class... Ts>
struct is_sendable<std::tuple<Ts...>> : std::bool_constant<(is_sendable<Ts>::value && ...)> {};
template <class... Ts>
struct is_sendable<std::variant<Ts...>> : std::bool_constant<(is_sendable<Ts>::value && ...)> {};
template <class T>
struct is_sendable<tuple_of<T>> : is_sendable<T> {};
}  // namespace detail

// -- the pools' size ---------------------------------------------------------------------------

// The number of worker threads an executor made with max_workers=None runs its jobs on. 0 is the
// deterministic mode: each job runs at its submit, on the caller's thread. Unless the host chose it
// (set_default_max_workers): SNAKEHEAD_MAX_WORKERS (a number >= 0) where the environment has it,
// or else the machine's cores minus one (at least 1). Always 0 on WebAssembly. A program cannot
// ask for 0 itself (max_workers=0 is CPython's ValueError): only the host and the environment can.
std::int32_t default_max_workers();
// The host chooses the number (n < 0: back to the default above). It applies to the executors made
// after it, and to the jobs submitted after it through submit_job without an executor.
void set_default_max_workers(std::int32_t n);
// Whether the calling thread is one of a pool's workers (an exit from one does not wait for the
// pools: that worker's own job cannot end).
bool on_job_worker();

namespace detail {

// An executor's pool of worker threads and its queue (jobs.cpp).
struct Pool;

// What a job's thread and its Future object share (made with new; the last of the two to let go of
// it deletes it): the job's heap, how it ended, and the call.
struct JobState {
    snakehead::gc::Heap heap;
    std::atomic<std::uint32_t> finished{0};
    std::atomic<std::uint32_t> refs{2};   // the Future object and the job's thread
    Pool* pool = nullptr;                 // the pool it was queued on (jobs.cpp; null: run at once)
    JobState* prev = nullptr;             // the pool's queue (jobs.cpp), under its lock
    JobState* next = nullptr;
    bool queued = false;
    BaseException* raised = nullptr;      // in the job's heap: the user exception that left the job
    bool faulted = false;                 // a fault left the job: its kind, message and object
    FaultKind fault_kind = FaultKind::RuntimeError;
    std::string fault_message;
    bool fault_uncatchable = false;       // an int's overflow: uncaught in the caller too
    BaseException* fault_object = nullptr;   // in the job's heap (null: it has none)
    // The shadow stack's head when the job began (snakehead/gc/shadow.hpp): the frames above it
    // are the job's, roots of its heap; those below, of the caller's heap when the job runs on
    // the caller's thread, are not.
    void* shadow_base = nullptr;

    JobState();   // (jobs.cpp: counted, live_job_states())
    JobState(const JobState&) = delete;
    JobState& operator=(const JobState&) = delete;
    virtual ~JobState();
    // f(args...) into the result, on the job's heap (a user exception left pending)
    virtual void call() = 0;
    // the arguments and the result, roots of the job's heap
    virtual void trace_roots(Tracer& t) const = 0;
};

// (optional: a list or a dict made by default would be an object of the heap current then)
template <class R>
struct JobOutcome : JobState {
    std::optional<R> result;
};

template <class R, class... A>
struct JobCall final : JobOutcome<R> {
    R (*fn)(A...);
    std::tuple<A...> args;
    explicit JobCall(R (*f)(A...)) : fn(f) {}
    void call() override { this->result = std::apply(fn, args); }
    void trace_roots(Tracer& t) const override
    {
        trace(t, args);
        if (this->result)
            trace(t, *this->result);
    }
};

// The job queued on the pool (null, or a pool of no workers: the job run at once).
void start_job(Pool* p, JobState* s);
// Waits until the job ended (a job still queued is run here, on the caller's thread).
void wait_job(JobState* s);
// The job's heap adopted into the current heap (the job ended).
void adopt_job(JobState* s);
// One of the two holders lets go: the last deletes the state (and the heap, if not adopted).
void release_job(JobState* s);
// Whether what the ended job's heap holds is small enough for result() to copy a sendable result
// out of it rather than adopt the heap (copy_limit bytes live at most).
bool copy_out(JobState* s);

}  // namespace detail

// How many jobs' states (each with its heap) are alive: submitted and not yet let go of by both the
// job's thread and its Future (tests: a program's jobs do not pile up).
std::int64_t live_job_states();

// What InterpreterPoolExecutor.submit() gives (concurrent.futures.Future): a heap object of the
// caller's heap. future.result() waits and gives what the job returned (or raises what left it);
// future.done() tells whether it has ended.
//
// The first result() takes everything it needs out of the state into the Future (the value and the
// exceptions, now objects of the caller's heap, which adopted the job's; a fault's kind and message)
// and lets go of the state at once: the job's thread has ended with it too, so the state and
// its emptied heap are deleted there and then, or by the job's thread if it has not let go yet.
// After that `state` is null and the Future answers from its own fields. In a program with threads
// several may ask at once: one claims the taking, the others wait for it as for a Lock, and what it
// took is written under the object's lock (T7), which done() and the collector take too.
template <class R>
struct Future final : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    detail::JobOutcome<R>* state = nullptr;   // null once the result was taken, or the Future dropped
    std::optional<R> value;
    BaseException* error = nullptr;
    BaseException* fault_error = nullptr;   // the job's fault's object, adopted
    str fault_message;                      // the job's fault's message (faulted)
    FaultKind fault_kind = FaultKind::RuntimeError;
    bool faulted = false;
    bool fault_uncatchable = false;
#if defined(SNAKEHEAD_THREADS)
    std::atomic<bool> taken{false};
    threading::Word claim{0};               // 1: a thread is taking the result, 2: others wait for it
#else
    bool taken = false;
#endif

    void trace_fields(Tracer& t) const
    {
        if (value)
            trace(t, *value);
        trace(t, error);
        trace(t, fault_error);
        trace(t, fault_message);
    }
    static void finalize(Object* o) noexcept
    {
        auto* job = static_cast<Future*>(o);
        if (job->state != nullptr)
            detail::release_job(job->state);
        job->state = nullptr;
    }

    bool done() const
    {
        const Locked hold(this);   // (the state is let go of only after `taken` was set under it)
        return taken || state->finished.load(std::memory_order_acquire) != 0;
    }

    R result()
    {
        if (!taken) {
#if defined(SNAKEHEAD_THREADS)
            // (in a frame while it waits, as what a thread waits on is: threads.hpp, WaitedOn)
            const shadow::Kept<Future*> kept(this);
            if (!threading::detail::claim(claim))
                return R();   // (KeyboardInterrupt pending)
            if (!taken)
                take();
            threading::detail::unclaim(claim);
#else
            take();
#endif
        }
        if (faulted) [[unlikely]] {   // the same object again (a KeyError keeps its key)
            const std::string_view m = fault_message.view();
            fault_again(fault_kind, m.empty() ? "" : m.data(), m.size(), fault_error, fault_uncatchable);
        }
        if (error != nullptr) [[unlikely]]
            raise(error);   // (what the job's function returned with it pending, as generated code does)
        return *value;
    }

private:
    // What the ended job left, into this object.
    void take()
    {
        detail::JobOutcome<R>* s = state;
        detail::wait_job(s);
        bool copied = false;
        std::optional<R> made;
        if constexpr (detail::is_sendable<R>::value) {
            // a small sendable result (a number, a str, a tuple of them) copied into the caller's
            // heap: the job's heap is then freed whole with its pages, rather than adopted (an
            // adopted heap's pages stay the caller's heap's, a page per size class in use
            // however little of it the result holds). Nobody else could see the job's objects,
            // and the copy is made once, so result() still gives the same value every time.
            if (s->raised == nullptr && !s->faulted && s->result && detail::copy_out(s)) {
                made = send(*s->result);
                copied = true;
            }
        }
        if (!copied) {
            detail::adopt_job(s);
            made = s->result;
        }
        if (made)
            (void)stored(this, *made);
        if (!copied) {
            (void)stored(this, s->raised);
            (void)stored(this, s->fault_object);
        }
        str message;
        if (s->faulted) [[unlikely]]
            message = stored(this, str(std::string_view(s->fault_message)));
        {
            const Locked hold(this);
            value = made;
            if (!copied) {
                error = s->raised;
                fault_error = s->fault_object;
            }
            if (s->faulted) [[unlikely]] {
                faulted = true;
                fault_kind = s->fault_kind;
                fault_uncatchable = s->fault_uncatchable;
                fault_message = message;
            }
            taken = true;
            state = nullptr;
        }
        detail::release_job(s);
    }
};

// A submit whose Future is not used (an expression statement): the Future lets go of the job's
// state at once, as its collection would, so the job's heap is freed when the job ends, with no
// collection (a stand-alone program never collects).
template <class R>
void drop_job(Future<R>* job)
{
    if (job->state != nullptr)
        detail::release_job(job->state);
    job->state = nullptr;
}

template <class R>
const GcType Future<R>::gc_type = heap_type<Future<R>, &Future<R>::finalize>();
template <class R>
const Descriptor Future<R>::descriptor = detail::runtime_descriptor<Future<R>>("Future");

// concurrent.futures.InterpreterPoolExecutor: a heap object of the caller's heap that owns a pool
// of worker threads (jobs.cpp). The pool is not freed with it: an executor collected before its
// shutdown() lets its workers stop once its queue is empty, and they are joined at exit.
struct Executor final : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    detail::Pool* pool = nullptr;   // null: 0 workers, each job run at its submit
#if defined(SNAKEHEAD_THREADS)
    std::atomic<bool> shut{false};  // shutdown() was called: no more submits
#else
    bool shut = false;              // shutdown() was called: no more submits
#endif

    inline void trace_fields(Tracer&) const {}
    static void finalize(Object* o) noexcept;
    // shutdown(wait=True): later submits raise RuntimeError; with wait, the executor's jobs (the
    // queued ones too) are waited for and its workers joined.
    void shutdown(bool wait = true);
};

namespace detail {
// An executor of `workers` workers (0: each job run at its submit; at most 256 threads)
Executor* executor_of(std::int64_t workers);
// The process-wide pool of submit_job without an executor (its size: default_max_workers(), read
// at each submit).
Pool* default_pool();
}  // namespace detail

// InterpreterPoolExecutor() (max_workers=None: default_max_workers() workers)
inline Executor* make_executor() { return detail::executor_of(default_max_workers()); }
// InterpreterPoolExecutor(n): CPython's ValueError for n <= 0 (inline: the fault at the caller's
// line)
SNAKEHEAD_INLINE Executor* make_executor(Int max_workers)
{
    if (max_workers.value() <= 0) [[unlikely]]
        fault(FaultKind::ValueError, "max_workers must be greater than 0");
    return detail::executor_of(max_workers.value());
}

// f(*args) on another thread, on a heap of its own, through the pool (the compiler passes f as a
// function of the arguments' C++ types, and R as None's NoneType when f returns None). The
// arguments are copied into the job's heap here.
template <class R, class... A, class... V>
Future<R>* submit_on(detail::Pool* pool, R (*fn)(A...), V&&... values)
{
    Future<R>* job = make<Future<R>>();
    auto* state = new detail::JobCall<R, A...>(fn);
    job->state = state;
    {
        snakehead::gc::Heap::Scope in_job(state->heap);
        state->args = std::tuple<A...>{send(A(std::forward<V>(values)))...};
    }
    detail::start_job(pool, state);
    return job;
}

// executor.submit(f, *args) (what the compiler emits)
template <class R, class... A, class... V>
Future<R>* submit_job(Executor* executor, R (*fn)(A...), V&&... values)
{
    if (executor->shut) [[unlikely]]
        fault(FaultKind::RuntimeError, "cannot schedule new futures after shutdown");
    return submit_on(executor->pool, fn, std::forward<V>(values)...);
}

// A job on the process-wide pool, with no executor (the runtime's tests and C++ hosts).
template <class R, class... A, class... V>
Future<R>* submit_job(R (*fn)(A...), V&&... values)
{
    return submit_on(detail::default_pool(), fn, std::forward<V>(values)...);
}

}  // namespace snakehead
