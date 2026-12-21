// A job run on the caller's thread leaves the caller's fault as it was (runtime/src/jobs.cpp,
// run_job; review): a submit at threads=0, or a result() that runs a job no worker took,
// inside a cleanup (`try: xs[99] finally: j.result()`) runs while the caller's fault unwinds. The
// job faults too (caught inside it, or left to its result()), in the same per-thread buffers;
// refault() after the cleanup must still carry the caller's fault, its kind and its message, and
// a fault result() raises in the cleanup must have the caller's fault as its context. Built and run
// by tests/runtime_test.py (also under ASan/UBSan and TSan).
// runtime_test: not gc-mini (worker threads and a heap a job: the mini collector has one heap and runs every job at its submit)
#include "snakehead/snakehead.hpp"

#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <string>
#include <thread>
#include <vector>

using namespace snakehead;
using snakehead::gc::Status;

namespace {

int failures = 0;

void expect(bool ok, const char* what)
{
    if (!ok) {
        std::printf("FAIL %s\n", what);
        ++failures;
    }
}

// a job that faults and catches its own fault (a host entry inside it), then returns
Int caught_inside(Int n)
{
    const bool faulted = guarded_call([] { fault_message(FaultKind::ZeroDivisionError, "division by zero", 16); });
    return Int(faulted ? n.value() : -1);
}

// a job whose fault leaves it (result() gives it again)
Int faults(Int)
{
    fault_message(FaultKind::KeyError, "missing", 7);
    return Int(0);
}

std::atomic<bool> release{false};
Int blocker(Int n)
{
    while (!release.load())
        std::this_thread::sleep_for(std::chrono::microseconds(100));
    return n;
}

std::vector<Future<Int>*> jobs;
void trace_roots(snakehead::gc::Tracer& t, void*) noexcept
{
    for (Future<Int>* j : jobs)
        t.mark(j);
}

void caller_fault() { fault_message(FaultKind::IndexError, "list index out of range", 23); }

bool caller_fault_is_kept(const char* what)
{
    const Context& c = ctx();
    const bool ok = c.fault.kind == FaultKind::IndexError && c.fault.message != nullptr &&
                    std::strcmp(c.fault.message, "list index out of range") == 0 && !c.fault.has_context &&
                    c.raised == nullptr;
    if (!ok)
        std::printf("FAIL %s: the caller's fault became %s '%s'\n", what, fault_name(),
                    c.fault.message != nullptr ? c.fault.message : "");
    failures += ok ? 0 : 1;
    return ok;
}

}  // namespace

int main()
{
    if (snakehead::gc::add_root_tracer(&trace_roots, nullptr) != Status::ok)
        return 2;

    // threads=0: the job runs at its submit, inside the cleanup
    set_default_max_workers(0);
    Int got = Int(0);
    bool faulted = guarded_call([&] {
        try_finally(caller_fault, [&] {
            Future<Int>* j = submit_job(&caught_inside, Int(5));
            jobs.push_back(j);
            got = j->result();
        });
    });
    expect(faulted, "threads=0, submit in a cleanup: the caller's fault was lost");
    caller_fault_is_kept("threads=0, submit in a cleanup");
    expect(got.value() == 5, "threads=0: the job's own caught fault");

    // threads=0: result() in the cleanup raises the job's fault, whose context is the caller's
    faulted = guarded_call([&] {
        Future<Int>* j = nullptr;
        try_finally(caller_fault, [&] {
            j = submit_job(&faults, Int(1));
            jobs.push_back(j);
            (void)j->result();
        });
    });
    expect(faulted && ctx().fault.kind == FaultKind::KeyError, "threads=0: result() in a cleanup gives the job's fault");
    expect(ctx().fault.has_context && ctx().fault.context_kind == FaultKind::IndexError,
           "threads=0: the job's fault has the caller's as its context");

    // a pool of one, kept busy: result() in the cleanup runs the queued job here
    set_default_max_workers(1);
    jobs.push_back(submit_job(&blocker, Int(1)));
    std::this_thread::sleep_for(std::chrono::milliseconds(5));   // (the worker took the blocker)
    Future<Int>* queued = submit_job(&caught_inside, Int(9));
    jobs.push_back(queued);
    got = Int(0);
    faulted = guarded_call([&] { try_finally(caller_fault, [&] { got = queued->result(); }); });
    expect(faulted, "pool, result() of a queued job in a cleanup: the caller's fault was lost");
    caller_fault_is_kept("pool, result() of a queued job in a cleanup");
    expect(got.value() == 9, "pool: the queued job's own caught fault");
    release.store(true);
    expect(jobs[jobs.size() - 2]->result().value() == 1, "pool: the blocker's result");

    jobs.clear();
    (void)snakehead::gc::collect();
    std::printf("%s jobs_inline_fault\n", failures == 0 ? "ok" : "FAIL");
    return failures == 0 ? 0 : 1;
}
