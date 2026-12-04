// Jobs (jobs.hpp): a thread per job, its heap, and the wait for jobs at exit.
#ifndef SNAKEHEAD_IN_MODULE
#include <atomic>
#include <cstdlib>
#include <mutex>
#include <string>
#if !defined(__EMSCRIPTEN__)
#include <thread>
#endif

#include "snakehead/jobs.hpp"
#endif

namespace snakehead::detail {

namespace {

// Jobs whose thread has not finished: a program waits for them before it exits.
std::atomic<std::uint32_t> running_jobs{0};
std::once_flag exit_wait_once;

void wait_for_jobs()
{
    for (std::uint32_t n = running_jobs.load(std::memory_order_acquire); n != 0;
         n = running_jobs.load(std::memory_order_acquire))
        running_jobs.wait(n, std::memory_order_acquire);
}

void trace_job_roots(Tracer& t, void* data) noexcept
{
    const auto* s = static_cast<const JobState*>(data);
    s->trace_roots(t);
    trace(t, s->raised);
}

// The job, on its thread (or at once, without threads): its call under a host entry of its own,
// with its heap current; then its heap collected and sealed for the adoption.
void run_job(JobState* s)
{
    {
        snakehead::gc::Heap::Scope in_job(s->heap);
        if (snakehead::gc::add_root_tracer(&trace_job_roots, s) != snakehead::gc::Status::ok) [[unlikely]]
            std::abort();
        const bool faulted = guarded_call([s] {
            s->call();
            if (raised())
                s->raised = take_raised();
        });
        flush_partial_lines();   // (a line print(end=...) began and the job never ended)
        if (faulted) {
            s->faulted = true;
            s->fault_kind = ctx().fault.kind;
            s->fault_message = ctx().fault.message != nullptr ? ctx().fault.message : "";
        }
        const snakehead::gc::Status st = snakehead::gc::seal_heap();
        snakehead::gc::remove_root_tracer(&trace_job_roots, s);
        if (st != snakehead::gc::Status::ok) [[unlikely]]
            gc_failed(st);
    }
    s->finished.store(1, std::memory_order_release);
    s->finished.notify_all();
}

}  // namespace

void start_job(JobState* s)
{
#if defined(__EMSCRIPTEN__)
    run_job(s);
    release_job(s);
#else
    std::call_once(exit_wait_once, [] { std::atexit(&wait_for_jobs); });
    running_jobs.fetch_add(1, std::memory_order_acq_rel);
    std::thread([s] {
        run_job(s);
        release_job(s);
        running_jobs.fetch_sub(1, std::memory_order_acq_rel);
        running_jobs.notify_all();
    }).detach();
#endif
}

void wait_job(JobState* s)
{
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

}  // namespace snakehead::detail
