// Delivery held by the host (hold_job_delivery, deliver_jobs): a job submitted while delivery is
// held is done() only once the host has delivered it, or once its result() was taken, whatever the
// number of threads. Without wait, deliver_jobs() delivers the ended jobs in submission order up to
// the first that has not ended; with wait it delivers every held job. Jobs dropped before their
// delivery, and jobs submitted after the hold is let go, are checked too. Built and run by
// tests/runtime_test.py (also under ASan/UBSan and TSan).
#include "snakehead/snakehead.hpp"

#include <atomic>
#include <cstdio>
#include <string>
#include <thread>
#include <vector>

using namespace snakehead;
using snakehead::gc::Status;

namespace {

int failures = 0;

void check(bool ok, const std::string& what)
{
    if (!ok) {
        std::printf("FAIL %s\n", what.c_str());
        ++failures;
    }
}

std::atomic<bool> gate_open{false};

// sums 0..n-1
Int sum_to(Int n)
{
    std::int64_t s = 0;
    for (std::int64_t i = 0; i < n.value(); ++i)
        s += i;
    return Int(s);
}

// waits until the gate opens, then gives n
Int gated(Int n)
{
    while (!gate_open.load(std::memory_order_acquire))
        std::this_thread::yield();
    return n;
}

std::vector<Job<Int>*> jobs;
void trace_roots(snakehead::gc::Tracer& t, void*) noexcept
{
    for (Job<Int>* j : jobs)
        t.mark(j);
}

bool all_done()
{
    for (Job<Int>* j : jobs)
        if (!j->done())
            return false;
    return true;
}

bool none_done()
{
    for (Job<Int>* j : jobs)
        if (j->done())
            return false;
    return true;
}

// Frames as an engine runs them: jobs submitted in frame N, delivered (waited for) at the start of
// frame N + 1. Returns what the results summed to.
std::int64_t frames(const char* mode)
{
    std::int64_t total = 0;
    hold_job_delivery(true);
    for (int frame = 0; frame < 6; ++frame) {
        deliver_jobs(true);   // the frame's delivery point
        check(all_done(), std::string(mode) + ": the jobs of the last frame are done at the delivery");
        for (Job<Int>* j : jobs)
            total += j->result().value();
        jobs.clear();
        for (int k = 0; k < 8; ++k)
            jobs.push_back(submit_job(&sum_to, Int(frame * 100 + k)));
        // the jobs of this frame are not done before the next delivery, even if they ended
        check(none_done(), std::string(mode) + ": a held job is not done before its delivery");
    }
    deliver_jobs(true);
    for (Job<Int>* j : jobs)
        total += j->result().value();
    jobs.clear();
    hold_job_delivery(false);
    return total;
}

}  // namespace

int main()
{
    if (snakehead::gc::add_root_tracer(&trace_roots, nullptr) != Status::ok)
        return 2;

    // the same results with no threads (each job runs at its submit) and with a pool
    set_job_threads(0);
    const std::int64_t at_zero = frames("threads=0");
    set_job_threads(3);
    const std::int64_t at_three = frames("threads=3");
    check(at_zero == at_three, "the results differ between threads=0 and threads=3");

    // without wait: delivered in submission order, up to the first job that has not ended
    hold_job_delivery(true);
    gate_open.store(false);
    jobs.push_back(submit_job(&gated, Int(1)));
    jobs.push_back(submit_job(&sum_to, Int(10)));
    jobs.push_back(submit_job(&sum_to, Int(20)));
    while (!jobs[2]->state->finished.load(std::memory_order_acquire) ||
           !jobs[1]->state->finished.load(std::memory_order_acquire))
        std::this_thread::yield();
    deliver_jobs(false);
    check(none_done(), "a job after one that has not ended is not delivered without wait");
    gate_open.store(true);
    while (!jobs[0]->state->finished.load(std::memory_order_acquire))
        std::this_thread::yield();
    deliver_jobs(false);
    check(all_done(), "the ended jobs are delivered without wait");

    // result() before the delivery: the job is done after it, and the delivery still lets go of it
    jobs.clear();
    jobs.push_back(submit_job(&sum_to, Int(5)));
    check(jobs[0]->result().value() == 10, "result() before the delivery gives the job's value");
    check(jobs[0]->done(), "a held job whose result was taken is done");
    deliver_jobs(true);

    // jobs dropped before their delivery: collected, then delivered (and let go) without a fault
    jobs.clear();
    for (int k = 0; k < 20; ++k)
        (void)submit_job(&sum_to, Int(k));
    (void)snakehead::gc::collect();
    deliver_jobs(true);

    // after the hold is let go, a job is done when it ends, with no delivery
    hold_job_delivery(false);
    jobs.push_back(submit_job(&sum_to, Int(3)));
    while (!jobs[0]->state->finished.load(std::memory_order_acquire))
        std::this_thread::yield();
    check(jobs[0]->done(), "a job submitted without the hold is done when it ends");
    jobs.clear();
    (void)snakehead::gc::collect();

    std::printf("%s jobs_delivery\n", failures == 0 ? "ok" : "FAIL");
    return failures == 0 ? 0 : 1;
}
