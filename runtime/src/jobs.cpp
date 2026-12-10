// Jobs (jobs.hpp): the pool of worker threads, its queue, the deterministic mode (no threads), and
// the wait for jobs at exit. The design is in docs/design/jobs-0.2.md (slice 2).
//
// - The pool starts with the first job submitted and grows by one worker each time a job is queued
//   while no worker waits, up to job_threads(). A program that submits one job starts one thread.
// - The queue is a list threaded through the jobs' own states (JobState::prev/next): a submit
//   allocates nothing beyond the job's state. Workers take the oldest job first (FIFO). The lock
//   guards the queue alone and is held for a few instructions: never while a job runs, and never
//   by the collector, so it is not a global lock on the program's code.
// - result() of a job still queued takes it out of the queue and runs it on the caller's thread,
//   rather than waiting behind the jobs before it.
// - At exit the program waits until every job submitted has ended, the queued ones included (as
//   CPython waits for its threads and concurrent.futures for its pending work); then the workers
//   are told to stop and are joined.
// - Delivery held by the host (hold_job_delivery): a job submitted then joins the held list, oldest
//   first, which keeps a hold on its state until deliver_jobs() marks it delivered. Its own lock
//   guards the list alone (never held while a job runs or is waited for).
#ifndef SNAKEHEAD_IN_MODULE
#include <atomic>
#include <cstdlib>
#include <mutex>
#include <string>
#if !defined(__EMSCRIPTEN__)
#include <condition_variable>
#include <thread>
#include <vector>
#endif

#include "snakehead/jobs.hpp"
#endif

#include "fault_state.hpp"

namespace snakehead {

namespace detail {

namespace {

void trace_job_roots(Tracer& t, void* data) noexcept
{
    const auto* s = static_cast<const JobState*>(data);
    s->trace_roots(t);
    trace(t, s->raised);
    trace(t, s->fault_object);
}

// Set on the pool's workers (on_job_worker()).
thread_local bool job_worker = false;

// The jobs' states alive (live_job_states()).
std::atomic<std::int64_t> live_states{0};

// How a job run on the caller's thread ended, for what the caller does once its own bookkeeping
// of the job is done (finish_here): a fatal error that stopped the job, or the collector's
// failure to seal its heap.
struct RunEnd {
    Fatal stop = Fatal::none;
    snakehead::gc::Status seal = snakehead::gc::Status::ok;
};

// The job, on a worker (own_thread) or on the caller's thread: its call under a host entry of its
// own, with its heap current; then its heap collected and sealed for the adoption. Nothing jumps
// out of here on the caller's thread (a fatal error or a fault would skip the heap's scope): what
// stops the job is returned. On a worker a fatal error ends the process (with no threads to hand
// it to: the report written).
RunEnd run_job_here(JobState* s, bool own_thread)
{
    RunEnd end;
    {
        snakehead::gc::Heap::Scope in_job(s->heap);
        if (snakehead::gc::add_root_tracer(&trace_job_roots, s) != snakehead::gc::Status::ok) [[unlikely]] {
            detail::fatal_report(Fatal::memory, "no memory for a job heap's root record");
            end.stop = Fatal::memory;
        } else {
            const bool faulted = guarded_call([s] {
                s->call();
                if (raised())
                    s->raised = take_raised();
            });
            // (a line print(end=...) began and the job never ended, given to the sink at the job's
            // end; on the caller's thread the line is the caller's, and goes on as it would on the
            // stream)
            if (own_thread)
                flush_partial_lines();
            end.stop = stopped();
            if (faulted && end.stop == Fatal::none) {
                s->faulted = true;
                s->fault_kind = ctx().fault.kind;
                s->fault_uncatchable = detail::fault_uncatchable();
                if (ctx().fault.message != nullptr)
                    s->fault_message.assign(ctx().fault.message, ctx().fault.message_size);
                else
                    s->fault_message.clear();
                s->fault_object = ctx().fault_object;   // (of the job's heap: adopted with it)
            }
            ctx().fault_object = nullptr;
            if (end.stop == Fatal::none)
                end.seal = snakehead::gc::seal_heap();
            snakehead::gc::remove_root_tracer(&trace_job_roots, s);
        }
    }
    if (end.stop != Fatal::none) {
        // the job's waiter, if it gets to result() (after restart()), sees a RuntimeError
        s->faulted = true;
        s->fault_kind = FaultKind::RuntimeError;
        s->fault_message = "the job was stopped by a fatal error";
        s->fault_object = nullptr;
    }
    s->finished.store(1, std::memory_order_release);
    s->finished.notify_all();
    if (own_thread) {
        if (end.stop != Fatal::none) [[unlikely]]
            fatal_exit(end.stop);
        if (end.seal != snakehead::gc::Status::ok) [[unlikely]]
            gc_failed(end.seal);   // (no entry on a worker: it ends the process)
    }
    return end;
}

// A job on the caller's thread: the caller's fault, pending and handled exceptions and depth are
// kept aside while it runs (save_outer): a result() in a cleanup (`try: xs[99] finally:
// j.result()`) runs while the caller's fault is unwinding, and refault() after it must carry that
// fault, not the job's; and nothing of the job's heap may stay in the caller's state.
RunEnd run_job(JobState* s)
{
    const std::uint32_t outer = save_outer(true);
    const RunEnd end = run_job_here(s, false);
    restore_outer(outer);
    return end;
}

// After a job run on the caller's thread and the caller's bookkeeping of it: a fatal error that
// stopped the job stops the caller's code too (its innermost host entry returns "stopped"), and a
// heap the collector could not seal fails here.
void finish_here(const RunEnd& end)
{
    if (end.stop != Fatal::none) [[unlikely]]
        stop_again(end.stop);
    if (end.seal != snakehead::gc::Status::ok) [[unlikely]]
        gc_failed(end.seal);
}

// -- the pool's size ------------------------------------------------------------------------

constexpr std::int32_t max_threads = 256;
// -1 until chosen (set_job_threads, or the default read at the first job_threads())
std::atomic<std::int32_t> thread_limit{-1};

#if !defined(__EMSCRIPTEN__)
std::int32_t default_threads()
{
    // SNAKEHEAD_JOB_THREADS, where it is a number >= 0 (anything else is not looked at)
#if defined(_MSC_VER)
    char* env = nullptr;
    std::size_t len = 0;
    std::string text;
    if (_dupenv_s(&env, &len, "SNAKEHEAD_JOB_THREADS") == 0 && env != nullptr) {
        text = env;
        std::free(env);
    }
#else
    const char* env = std::getenv("SNAKEHEAD_JOB_THREADS");
    const std::string text = env != nullptr ? env : "";
#endif
    if (!text.empty() && text.size() <= 4 && text.find_first_not_of("0123456789") == std::string::npos) {
        const int n = std::atoi(text.c_str());
        return n < max_threads ? n : max_threads;
    }
    const unsigned cores = std::thread::hardware_concurrency();
    return cores > 2 ? static_cast<std::int32_t>(cores < max_threads ? cores - 1 : max_threads) : 1;
}
#endif

// -- delivery held by the host ------------------------------------------------------------------

std::atomic<bool> delivery_held{false};

struct HeldList {
    std::mutex lock;
    JobState* head = nullptr;   // oldest first
    JobState* tail = nullptr;
};

// (made once and never destroyed, as the pool)
HeldList& held_list()
{
    static HeldList* list = new HeldList;
    return *list;
}

// A job submitted while delivery is held joins the held list (before it can start: done() reads
// `held` without the lock).
void hold_if_held(JobState* s)
{
    if (!delivery_held.load(std::memory_order_acquire))
        return;
    s->held = true;
    s->refs.fetch_add(1, std::memory_order_relaxed);
    HeldList& h = held_list();
    std::lock_guard<std::mutex> hold(h.lock);
    (h.tail != nullptr ? h.tail->held_next : h.head) = s;
    h.tail = s;
}

// The oldest held job, taken off the list (null: none, or, unless wait, it has not ended).
JobState* take_held(bool wait)
{
    HeldList& h = held_list();
    std::lock_guard<std::mutex> hold(h.lock);
    JobState* s = h.head;
    if (s == nullptr || (!wait && s->finished.load(std::memory_order_acquire) == 0))
        return nullptr;
    h.head = s->held_next;
    if (h.head == nullptr)
        h.tail = nullptr;
    s->held_next = nullptr;
    return s;
}

// -- the pool ----------------------------------------------------------------------------------

#if !defined(__EMSCRIPTEN__)
struct Pool {
    std::mutex lock;
    std::condition_variable work;      // a job was queued, or the pool stops
    std::condition_variable drained;   // the last unfinished job ended
    JobState* head = nullptr;          // the queue, oldest first
    JobState* tail = nullptr;
    std::vector<std::thread> workers;
    std::uint32_t idle = 0;            // workers waiting for a job
    std::uint32_t wakeups = 0;         // of those, the ones notified that have not woken yet
    std::uint32_t unfinished = 0;      // jobs given to the pool that have not ended
    bool stopping = false;             // the program exits: no more jobs to the pool
};

// (made once and never destroyed: a worker may still wait on it while statics are destroyed)
Pool& the_pool()
{
    static Pool* pool = new Pool;
    return *pool;
}

void unlink(Pool& p, JobState* s)
{
    (s->prev != nullptr ? s->prev->next : p.head) = s->next;
    (s->next != nullptr ? s->next->prev : p.tail) = s->prev;
    s->prev = s->next = nullptr;
    s->queued = false;
}

// A job of the pool's ended on the thread that took it from the queue.
void job_ended(Pool& p, JobState* s)
{
    release_job(s);
    std::lock_guard<std::mutex> hold(p.lock);
    if (--p.unfinished == 0)
        p.drained.notify_all();
}

void worker(Pool* p)
{
    job_worker = true;
    set_takes_interrupts(false);   // as CPython, the main thread takes Ctrl+C (interrupt.hpp)
    std::unique_lock<std::mutex> hold(p->lock);
    for (;;) {
        while (p->head == nullptr && !p->stopping) {
            ++p->idle;
            p->work.wait(hold);
            --p->idle;
            if (p->wakeups != 0)
                --p->wakeups;
        }
        if (p->head == nullptr)
            return;   // stopping, and nothing left
        JobState* s = p->head;
        unlink(*p, s);
        hold.unlock();
        run_job_here(s, true);
        release_job(s);
        hold.lock();
        if (--p->unfinished == 0)
            p->drained.notify_all();
    }
}

// At exit: every job given to the pool ended, then the workers stopped and joined. Unless the
// program exits from a worker (std::exit in a job's thread): that worker's own job cannot end and
// it cannot join itself, so the exit goes on at once.
void stop_pool()
{
    if (job_worker)
        return;
    Pool& p = the_pool();
    std::vector<std::thread> workers;
    {
        std::unique_lock<std::mutex> hold(p.lock);
        p.drained.wait(hold, [&p] { return p.unfinished == 0; });
        p.stopping = true;
        workers.swap(p.workers);
    }
    p.work.notify_all();
    for (std::thread& t : workers)
        t.join();
}
#endif

}  // namespace

void start_job(JobState* s)
{
    hold_if_held(s);
#if defined(__EMSCRIPTEN__)
    const RunEnd end = run_job(s);
    release_job(s);
    finish_here(end);
#else
    if (job_threads() == 0) {
        const RunEnd end = run_job(s);
        release_job(s);
        finish_here(end);
        return;
    }
    Pool& p = the_pool();
    {
        std::lock_guard<std::mutex> hold(p.lock);
        if (!p.stopping) {
            s->queued = true;
            s->prev = p.tail;
            (p.tail != nullptr ? p.tail->next : p.head) = s;
            p.tail = s;
            ++p.unfinished;
            // a waiting worker not notified yet takes it; else a new worker, up to the limit
            // (else the busy workers come to it)
            if (p.idle > p.wakeups) {
                ++p.wakeups;
                p.work.notify_one();
            } else if (p.workers.size() < static_cast<std::size_t>(job_threads())) {
                if (p.workers.empty())
                    std::atexit(&stop_pool);
                p.workers.emplace_back(&worker, &p);
            }
            return;
        }
    }
    // (submitted after the program began to exit, from an exit handler: run here)
    const RunEnd end = run_job(s);
    release_job(s);
    finish_here(end);
#endif
}

void wait_job(JobState* s)
{
    if (s->finished.load(std::memory_order_acquire) != 0)
        return;
#if !defined(__EMSCRIPTEN__)
    Pool& p = the_pool();
    bool mine = false;
    {
        std::lock_guard<std::mutex> hold(p.lock);
        if (s->queued) {
            unlink(p, s);
            mine = true;
        }
    }
    if (mine) {   // no worker took it yet: it runs here
        const RunEnd end = run_job(s);
        job_ended(p, s);
        finish_here(end);
        return;
    }
#endif
    while (s->finished.load(std::memory_order_acquire) == 0)
        s->finished.wait(0, std::memory_order_acquire);
}

void adopt_job(JobState* s)
{
    const snakehead::gc::Status st = snakehead::gc::adopt_heap(s->heap);
    if (st != snakehead::gc::Status::ok) [[unlikely]]
        gc_failed(st);
}

void release_job(JobState* s)
{
    if (s->refs.fetch_sub(1, std::memory_order_acq_rel) == 1)
        delete s;
}

// (a mebibyte: past it a copy costs more than the pages an adoption keeps)
constexpr std::uint64_t copy_limit = std::uint64_t{1} << 20;

bool copy_out(JobState* s)
{
    if (s->heap.records == nullptr)
        return true;   // nothing was ever allocated in it
    snakehead::gc::Heap::Scope in_job(s->heap);
    return snakehead::gc::stats().live_bytes <= copy_limit;
}

JobState::JobState() { live_states.fetch_add(1, std::memory_order_relaxed); }
JobState::~JobState() { live_states.fetch_sub(1, std::memory_order_relaxed); }

}  // namespace detail

std::int64_t live_job_states() { return detail::live_states.load(std::memory_order_relaxed); }

bool on_job_worker() { return detail::job_worker; }

void hold_job_delivery(bool held) { detail::delivery_held.store(held, std::memory_order_release); }

void deliver_jobs(bool wait)
{
    while (detail::JobState* s = detail::take_held(wait)) {
        if (wait)
            detail::wait_job(s);
        s->delivered.store(1, std::memory_order_release);
        detail::release_job(s);
    }
}

std::int32_t job_threads()
{
#if defined(__EMSCRIPTEN__)
    return 0;
#else
    std::int32_t n = detail::thread_limit.load(std::memory_order_acquire);
    if (n >= 0)
        return n;
    std::int32_t chosen = detail::default_threads();
    // (set_job_threads may have chosen meanwhile: its choice stays)
    if (!detail::thread_limit.compare_exchange_strong(n, chosen, std::memory_order_acq_rel))
        chosen = n;
    return chosen;
#endif
}

void set_job_threads(std::int32_t n)
{
    detail::thread_limit.store(n < 0 ? -1 : (n < detail::max_threads ? n : detail::max_threads),
                               std::memory_order_release);
}

}  // namespace snakehead
