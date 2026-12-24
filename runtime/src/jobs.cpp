// SPDX-License-Identifier: MIT
#if !defined(SNAKEHEAD_MCU)   // jobs need threads and heaps of their own: not on a microcontroller
// Jobs (jobs.hpp): the executors' pools of worker threads, their queues, the deterministic mode
// (no threads), and the wait for jobs at exit. SPEC.md 5.3 J1 and J2; COMPILER.md, Jobs.
//
// - A pool starts with the first job submitted to it and grows by one worker each time a job is
//   queued while no worker waits, up to its limit (an executor's max_workers, or, for the
//   process-wide pool of submit_job without an executor, default_max_workers() at each submit).
//   A program that submits one job starts one thread.
// - The queue is a list threaded through the jobs' own states (JobState::prev/next): a submit
//   allocates nothing beyond the job's state. Workers take the oldest job first (FIFO). The lock
//   guards the pool alone and is held for a few instructions: never while a job runs, and never
//   by the collector, so it is not a global lock on the program's code.
// - result() of a job still queued takes it out of the queue and runs it on the caller's thread,
//   rather than waiting behind the jobs before it.
// - A worker the system refuses to start (a process's or a container's limit on threads) is no
//   error: std::thread would throw, which the runtime (built without exceptions) cannot catch, so
//   workers are started with the system's own call (WorkerThread), which says whether it started.
//   The job stays queued for the pool's running workers, or, with none running, runs at once on
//   the caller's thread, as in the 0-worker mode. (CPython raises RuntimeError("can't start new
//   thread") from the submit; Snakehead's runtime has no catchable error there, and a job run on
//   the caller's thread gives the same result.)
// - A submit that finds more than max_queued jobs waiting in the queues runs the oldest of its own
//   pool's on the caller's thread before it returns (as result() of a queued job would): a
//   fan-out of many more jobs than workers (60000 submits in a loop) then never holds more than
//   about max_queued queued jobs' heaps, each with a heap id of its own once its arguments
//   allocate (SPEC.md 5.3 J2: about 16k ids).
// - shutdown(wait=True) waits until every job of the executor has ended, then stops and joins its
//   workers; shutdown(wait=False) lets the workers stop once the queue is empty.
// - At exit the program waits until every job submitted has ended, the queued ones included (as
//   CPython waits for its threads and concurrent.futures for its pending work); then every pool's
//   workers are told to stop and are joined. Pools are never freed (a worker may still wait on
//   one while statics are destroyed): an executor's pool stays, without threads, once it is shut
//   down.
// With the mini collector (SNAKEHEAD_GC_MINI: one heap, no per-thread heaps to hand over) every
// job runs at once on the caller's thread, as on Emscripten: SNAKEHEAD_JOBS_INLINE.
#if defined(__EMSCRIPTEN__) || defined(SNAKEHEAD_GC_MINI)
#define SNAKEHEAD_JOBS_INLINE 1
#endif
#ifndef SNAKEHEAD_IN_MODULE
#include <atomic>
#include <cstdlib>
#include <mutex>
#include <string>
#if !defined(SNAKEHEAD_JOBS_INLINE)
#include <condition_variable>
#include <thread>
#include <vector>
#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#else
#include <pthread.h>
#endif
#endif

#include "snakehead/jobs.hpp"
#include "snakehead/log.hpp"
#include "snakehead/threads.hpp"
#endif

#include "fault_state.hpp"

namespace snakehead {

namespace detail {

namespace {

void trace_job_roots(Tracer& t, void* data) noexcept
{
    const auto* s = static_cast<const JobState*>(data);
    s->trace_roots(t);
    snakehead::shadow::trace_frames_until(t, s->shadow_base);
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
        const snakehead::log::InJob records;
        const JobCollections collections;
        s->shadow_base = ctx().shadow_frames;
        if (snakehead::gc::add_root_tracer(&trace_job_roots, s) != snakehead::gc::Status::ok) [[unlikely]] {
            detail::fatal_report(Fatal::memory, "no memory for a job heap's root record");
            end.stop = Fatal::memory;
        } else {
            const bool faulted = guarded_call([s] {
                // the job's frames are compiled code, kept in the shadow stack above shadow_base,
                // which the job heap's roots trace: its safe points collect the job's heap while it
                // runs, as the program's main entry's do (Context::rooted_depth, put back by the
                // entry)
                ctx().rooted_depth = snakehead::gc::unrooted_frames();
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
    // what the job let go of (a file): its destructor, before the job counts as done
    detail::run_cleanups(false);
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
    const threading::Aside caller;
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
// -1 until chosen (set_default_max_workers, or the default read at the first default_max_workers())
std::atomic<std::int32_t> thread_limit{-1};

#if !defined(SNAKEHEAD_JOBS_INLINE)
std::int32_t default_threads()
{
    // SNAKEHEAD_MAX_WORKERS, where it is a number >= 0 (anything else is not looked at)
#if defined(_MSC_VER)
    char* env = nullptr;
    std::size_t len = 0;
    std::string text;
    if (_dupenv_s(&env, &len, "SNAKEHEAD_MAX_WORKERS") == 0 && env != nullptr) {
        text = env;
        std::free(env);
    }
#else
    const char* env = std::getenv("SNAKEHEAD_MAX_WORKERS");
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

// -- the pools --------------------------------------------------------------------------------

#if !defined(SNAKEHEAD_JOBS_INLINE)
// The jobs waiting in every pool's queue, past which a submit runs one of them itself (above).
constexpr std::int64_t max_queued = 4096;
std::atomic<std::int64_t> queued_jobs{0};
#endif

}  // namespace

#if !defined(SNAKEHEAD_JOBS_INLINE)
// A worker thread, started with the system's own call (see the top of the file): start() says
// whether the system started it.
struct WorkerThread {
#if defined(_WIN32)
    HANDLE handle = nullptr;
    static DWORD WINAPI entry(LPVOID data);
    bool start(Pool* p)
    {
        handle = CreateThread(nullptr, 0, &entry, p, 0, nullptr);
        return handle != nullptr;
    }
    void join()
    {
        WaitForSingleObject(handle, INFINITE);
        CloseHandle(handle);
        handle = nullptr;
    }
#else
    pthread_t handle{};
    static void* entry(void* data);
    bool start(Pool* p) { return pthread_create(&handle, nullptr, &entry, p) == 0; }
    void join() { pthread_join(handle, nullptr); }
#endif
};
#endif

struct Pool {
#if !defined(SNAKEHEAD_JOBS_INLINE)
    std::mutex lock;
    std::condition_variable work;      // a job was queued, or the pool stops
    std::condition_variable drained;   // the last unfinished job ended
    JobState* head = nullptr;          // the queue, oldest first
    JobState* tail = nullptr;
    std::vector<WorkerThread> workers;
    std::uint32_t idle = 0;            // workers waiting for a job
    std::uint32_t wakeups = 0;         // of those, the ones notified that have not woken yet
    std::uint32_t unfinished = 0;      // jobs given to the pool that have not ended
    bool stopping = false;             // no more jobs to the pool: its workers end once it is empty
#endif
    std::int32_t limit = -1;           // its workers at most (-1: default_max_workers() at each submit)
};

namespace {

#if !defined(SNAKEHEAD_JOBS_INLINE)
// Every pool made (never freed), for the wait at exit.
struct Pools {
    std::mutex lock;
    std::vector<Pool*> all;
    bool exit_registered = false;
};

Pools& pools()
{
    static Pools* p = new Pools;
    return *p;
}

std::int32_t limit_of(const Pool& p) { return p.limit >= 0 ? p.limit : default_max_workers(); }

void unlink(Pool& p, JobState* s)
{
    (s->prev != nullptr ? s->prev->next : p.head) = s->next;
    (s->next != nullptr ? s->next->prev : p.tail) = s->prev;
    s->prev = s->next = nullptr;
    s->queued = false;
    queued_jobs.fetch_sub(1, std::memory_order_relaxed);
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
        snakehead::detail::run_cleanups(false);   // (of a heap nobody took)
        hold.lock();
        if (--p->unfinished == 0)
            p->drained.notify_all();
    }
}

}  // namespace

#if defined(_WIN32)
DWORD WINAPI WorkerThread::entry(LPVOID data)
{
    worker(static_cast<Pool*>(data));
    return 0;
}
#else
void* WorkerThread::entry(void* data)
{
    worker(static_cast<Pool*>(data));
    return nullptr;
}
#endif

namespace {

// Every job given to the pool ended, then its workers stopped and joined.
void stop_and_join(Pool& p)
{
    const threading::Blocked waiting;
    std::vector<WorkerThread> workers;
    {
        std::unique_lock<std::mutex> hold(p.lock);
        p.drained.wait(hold, [&p] { return p.unfinished == 0; });
        p.stopping = true;
        workers.swap(p.workers);
    }
    p.work.notify_all();
    for (WorkerThread& t : workers)
        t.join();
}

// At exit: every pool stopped and joined. Unless the program exits from a worker (std::exit in a
// job's thread): that worker's own job cannot end and it cannot join itself, so the exit goes on
// at once.
void stop_pools()
{
    if (job_worker)
        return;
    Pools& ps = pools();
    std::vector<Pool*> all;
    {
        std::lock_guard<std::mutex> hold(ps.lock);
        all = ps.all;
    }
    for (Pool* p : all)
        stop_and_join(*p);
}

Pool* new_pool(std::int32_t limit)
{
    auto* p = new Pool;
    p->limit = limit;
    Pools& ps = pools();
    std::lock_guard<std::mutex> hold(ps.lock);
    ps.all.push_back(p);
    return p;
}
#else
Pool* new_pool(std::int32_t limit)
{
    static Pool none;
    (void)limit;
    return &none;
}
#endif

// A job run at once on the caller's thread.
void run_now(JobState* s)
{
    const RunEnd end = run_job(s);
    release_job(s);
    finish_here(end);
}

}  // namespace

void start_job(Pool* pool, JobState* s)
{
#if defined(SNAKEHEAD_JOBS_INLINE)
    (void)pool;
    run_now(s);
#else
    if (pool == nullptr) {
        run_now(s);
        return;
    }
    Pool& p = *pool;
    JobState* help = nullptr;   // a job this submit runs itself: its own (no worker), or the oldest queued
    bool queued = false;
    {
        std::lock_guard<std::mutex> hold(p.lock);
        const std::int32_t limit = limit_of(p);
        if (!p.stopping && limit > 0) {
            queued = true;
            s->pool = pool;
            s->queued = true;
            s->prev = p.tail;
            (p.tail != nullptr ? p.tail->next : p.head) = s;
            p.tail = s;
            ++p.unfinished;
            const std::int64_t waiting = queued_jobs.fetch_add(1, std::memory_order_relaxed) + 1;
            // a waiting worker not notified yet takes it; else a new worker, up to the limit
            // (else the busy workers come to it)
            if (p.idle > p.wakeups) {
                ++p.wakeups;
                p.work.notify_one();
            } else if (p.workers.size() < static_cast<std::size_t>(limit)) {
                {
                    Pools& ps = pools();
                    std::lock_guard<std::mutex> hold_all(ps.lock);
                    if (!ps.exit_registered) {
                        ps.exit_registered = true;
                        std::atexit(&stop_pools);
                    }
                }
                WorkerThread t;
                if (t.start(&p)) {
                    p.workers.push_back(t);
                } else if (p.workers.empty()) {
                    // the system refused the thread and no worker runs: the job runs here
                    unlink(p, s);
                    s->pool = nullptr;
                    --p.unfinished;
                    queued = false;
                }
            }
            if (queued && waiting > max_queued && p.head != nullptr) {
                help = p.head;   // the oldest first, as a worker would take it
                unlink(p, help);
            }
        }
    }
    if (queued) {
        if (help != nullptr) {   // (as wait_job runs a queued job)
            const RunEnd end = run_job(help);
            job_ended(p, help);
            finish_here(end);
        }
        return;
    }
    // (no threads (the default pool at 0), or submitted after the program began to exit, from an
    // exit handler: run here)
    run_now(s);
#endif
}

void wait_job(JobState* s)
{
    if (s->finished.load(std::memory_order_acquire) != 0)
        return;
#if !defined(SNAKEHEAD_JOBS_INLINE)
    if (s->pool != nullptr) {
        Pool& p = *s->pool;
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
    }
#endif
    const threading::Blocked waiting;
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

JobState::JobState()
{
    live_states.fetch_add(1, std::memory_order_relaxed);
#if defined(SNAKEHEAD_THREADS)
    snakehead::gc::set_apart(heap);   // (a job reaches nothing of the program but its constants)
#endif
}
JobState::~JobState() { live_states.fetch_sub(1, std::memory_order_relaxed); }

Pool* default_pool()
{
    static Pool* p = new_pool(-1);
    return p;
}

Executor* executor_of(std::int64_t workers)
{
    Executor* e = make<Executor>();
#if !defined(SNAKEHEAD_JOBS_INLINE)
    if (workers > 0)
        e->pool = new_pool(static_cast<std::int32_t>(workers < max_threads ? workers : max_threads));
#else
    (void)workers;
#endif
    return e;
}

}  // namespace detail

std::int64_t live_job_states() { return detail::live_states.load(std::memory_order_relaxed); }

bool on_job_worker() { return detail::job_worker; }

std::int32_t default_max_workers()
{
#if defined(SNAKEHEAD_JOBS_INLINE)
    return 0;
#else
    std::int32_t n = detail::thread_limit.load(std::memory_order_acquire);
    if (n >= 0)
        return n;
    std::int32_t chosen = detail::default_threads();
    // (set_default_max_workers may have chosen meanwhile: its choice stays)
    if (!detail::thread_limit.compare_exchange_strong(n, chosen, std::memory_order_acq_rel))
        chosen = n;
    return chosen;
#endif
}

void set_default_max_workers(std::int32_t n)
{
    detail::thread_limit.store(n < 0 ? -1 : (n < detail::max_threads ? n : detail::max_threads),
                               std::memory_order_release);
}

// -- executors ---------------------------------------------------------------------------------

const GcType Executor::gc_type = heap_type<Executor, &Executor::finalize>();
const Descriptor Executor::descriptor = detail::runtime_descriptor<Executor>("InterpreterPoolExecutor");

void Executor::finalize(Object* o) noexcept
{
#if !defined(SNAKEHEAD_JOBS_INLINE)
    auto* e = static_cast<Executor*>(o);
    if (e->pool != nullptr) {
        {
            std::lock_guard<std::mutex> hold(e->pool->lock);
            e->pool->stopping = true;
        }
        e->pool->work.notify_all();
    }
#else
    (void)o;
#endif
}

void Executor::shutdown(bool wait)
{
    shut = true;
#if !defined(SNAKEHEAD_JOBS_INLINE)
    if (pool == nullptr || on_job_worker())
        return;
    if (wait) {
        // (this object may be collected meanwhile; the pool is never freed)
        detail::stop_and_join(*pool);
        return;
    }
    {
        std::lock_guard<std::mutex> hold(pool->lock);
        pool->stopping = true;
    }
    pool->work.notify_all();
#else
    (void)wait;
#endif
}

}  // namespace snakehead
#endif
