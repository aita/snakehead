// Jobs (execution model v5, docs/design/jobs-0.2.md): snakehead.jobs.submit(f, *args) runs
// f(*args) on another thread, on a heap of its own, and gives a snakehead::Job<R>; job.result()
// waits for it and delivers what f returned to the caller's heap, which adopts the job's heap
// (snakehead::gc::adopt_heap: the objects stay where they are, nothing is copied).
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
// - A Job dropped before its result is taken lets the job run to its end; its heap is then
//   destroyed. A program waits for its jobs before it exits, as CPython waits for its threads.
// - Jobs run on a pool of worker threads (jobs.cpp), started on the first submit and grown up to
//   job_threads() workers, which take queued jobs oldest first. result() of a job no worker has
//   taken yet runs it on the caller's thread instead of waiting.
// - With job_threads() == 0 (set_job_threads(0), SNAKEHEAD_JOB_THREADS=0, and always on
//   WebAssembly) submit() runs the job at once, on the caller's thread, still on its own heap: jobs
//   run one after another in the order they were submitted, so a run's output is the same each time.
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

SNAKEHEAD_EXPORT namespace snakehead {

// -- send(x): a sendable value copied into the current heap ------------------------------------

template <class T>
    requires(std::is_arithmetic_v<T> || std::is_enum_v<T>)
T send(const T& x)
{
    return x;
}
inline Int send(const Int& x) { return x; }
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

// -- the pool's size --------------------------------------------------------------------------

// The number of worker threads jobs may run on. 0 is the deterministic mode: each job runs at its
// submit, on the caller's thread. Unless set_job_threads chose it: SNAKEHEAD_JOB_THREADS (a number
// >= 0) where the environment has it, or else the machine's cores minus one (at least 1). Always 0
// on WebAssembly.
std::int32_t job_threads();
// The host chooses the number (n < 0: back to the default above). It applies to the jobs submitted
// after it: with 0 they run at their submit, and jobs already queued still run on the pool; with
// more threads the pool grows on later submits; workers already started stay until exit.
void set_job_threads(std::int32_t n);
// Whether the calling thread is one of the pool's workers (an exit from one does not wait for the
// pool: that worker's own job cannot end).
bool on_job_worker();

namespace detail {

// What a job's thread and its Job object share (made with new; the last of the two to let go of
// it deletes it): the job's heap, how it ended, and the call.
struct JobState {
    snakehead::gc::Heap heap;
    std::atomic<std::uint32_t> finished{0};
    std::atomic<std::uint32_t> refs{2};   // the Job object and the job's thread
    JobState* prev = nullptr;             // the pool's queue (jobs.cpp), under its lock
    JobState* next = nullptr;
    bool queued = false;
    BaseException* raised = nullptr;      // in the job's heap: the user exception that left the job
    bool faulted = false;                 // a fault left the job: its kind, message and object
    FaultKind fault_kind = FaultKind::RuntimeError;
    std::string fault_message;
    bool fault_uncatchable = false;       // an int's overflow: uncaught in the caller too
    BaseException* fault_object = nullptr;   // in the job's heap (null: it has none)

    JobState() = default;
    JobState(const JobState&) = delete;
    JobState& operator=(const JobState&) = delete;
    virtual ~JobState() = default;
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

// The job queued for the pool (with no threads: the job run at once).
void start_job(JobState* s);
// Waits until the job ended (a job still queued is run here, on the caller's thread).
void wait_job(JobState* s);
// The job's heap adopted into the current heap (the job ended).
void adopt_job(JobState* s);
// One of the two holders lets go: the last deletes the state (and the heap, if not adopted).
void release_job(JobState* s);

}  // namespace detail

// What snakehead.jobs.submit() gives: a heap object of the caller's heap. job.result() waits and
// gives what the job returned (or raises what left it); job.done() tells whether it has ended.
template <class R>
struct Job final : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    detail::JobOutcome<R>* state = nullptr;
    std::optional<R> value;
    BaseException* error = nullptr;
    BaseException* fault_error = nullptr;   // the job's fault's object, adopted
    bool taken = false;

    void trace_fields(Tracer& t) const
    {
        if (value)
            trace(t, *value);
        trace(t, error);
        trace(t, fault_error);
    }
    static void finalize(Object* o) noexcept
    {
        auto* job = static_cast<Job*>(o);
        if (job->state != nullptr)
            detail::release_job(job->state);
        job->state = nullptr;
    }

    bool done() const { return state->finished.load(std::memory_order_acquire) != 0; }

    R result()
    {
        if (!taken) {
            detail::wait_job(state);
            detail::adopt_job(state);
            value = state->result;
            if (value)
                shaded(*value);
            error = shaded(state->raised);
            fault_error = shaded(state->fault_object);
            taken = true;
        }
        if (state->faulted) [[unlikely]]   // the same object again (a KeyError keeps its key)
            fault_again(state->fault_kind, state->fault_message.data(), state->fault_message.size(), fault_error,
                        state->fault_uncatchable);
        if (error != nullptr) [[unlikely]]
            raise(error);   // (what the job's function returned with it pending, as generated code does)
        return *value;
    }
};

template <class R>
const GcType Job<R>::gc_type = heap_type<Job<R>, &Job<R>::finalize>();
template <class R>
const Descriptor Job<R>::descriptor = detail::runtime_descriptor<Job<R>>("Job");

// snakehead.jobs.submit(f, *args): f(*args) on another thread, on a heap of its own (the
// compiler passes f as a function of the arguments' C++ types, and R as None's NoneType when f
// returns None). The arguments are copied into the job's heap here.
template <class R, class... A, class... V>
Job<R>* submit_job(R (*fn)(A...), V&&... values)
{
    Job<R>* job = make<Job<R>>();
    auto* state = new detail::JobCall<R, A...>(fn);
    job->state = state;
    {
        snakehead::gc::Heap::Scope in_job(state->heap);
        state->args = std::tuple<A...>{send(A(std::forward<V>(values)))...};
    }
    detail::start_job(state);
    return job;
}

}  // namespace snakehead
