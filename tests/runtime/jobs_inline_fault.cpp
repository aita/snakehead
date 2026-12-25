// A job run on the caller's thread leaves the caller's exception as it was (runtime/src/jobs.cpp,
// run_job): a submit at threads=0, or a result() that runs a job no worker took, inside a cleanup
// (`try: xs[99] finally: j.result()`) runs while the caller's exception is held. The job raises too
// (caught inside it, or left to its result()); after the cleanup the caller's is pending again, and
// one result() raises in the cleanup has the caller's as its context. Built and run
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

// a job that raises and catches it (a host entry inside it), then returns
Int caught_inside(Int n)
{
    const bool faulted = guarded_call([] { raise_zero_division(); });
    return Int(faulted ? n.value() : -1);
}

// a job that an exception leaves (result() gives it again)
Int raises(Int)
{
    raise_kind(FaultKind::KeyError, "missing");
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

void caller_fault() { raise_index_error(); }

bool caller_fault_is_kept(const char* what)
{
    const BaseException* e = fault_exception();
    const bool ok = e != nullptr && descriptor_of(e) == &IndexError::descriptor && exception_str(e).view() == "list index out of range" &&
                    e->context == nullptr && !raised();
    if (!ok)
        std::printf("FAIL %s: the caller's exception became %s\n", what, fault_name());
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
    expect(faulted, "threads=0, submit in a cleanup: the caller's exception was lost");
    caller_fault_is_kept("threads=0, submit in a cleanup");
    expect(got.value() == 5, "threads=0: the job's own caught exception");

    // threads=0: result() in the cleanup raises the job's exception, whose context is the caller's
    faulted = guarded_call([&] {
        Future<Int>* j = nullptr;
        try_finally(caller_fault, [&] {
            j = submit_job(&raises, Int(1));
            jobs.push_back(j);
            (void)j->result();
        });
    });
    const BaseException* const e = fault_exception();
    expect(faulted && descriptor_of(e) == &KeyError::descriptor, "threads=0: result() in a cleanup gives the job's exception");
    expect(faulted && e->context != nullptr && descriptor_of(e->context) == &IndexError::descriptor,
           "threads=0: the job's exception has the caller's as its context");

    // a pool of one, kept busy: result() in the cleanup runs the queued job here
    set_default_max_workers(1);
    jobs.push_back(submit_job(&blocker, Int(1)));
    std::this_thread::sleep_for(std::chrono::milliseconds(5));   // (the worker took the blocker)
    Future<Int>* queued = submit_job(&caught_inside, Int(9));
    jobs.push_back(queued);
    got = Int(0);
    faulted = guarded_call([&] { try_finally(caller_fault, [&] { got = queued->result(); }); });
    expect(faulted, "pool, result() of a queued job in a cleanup: the caller's exception was lost");
    caller_fault_is_kept("pool, result() of a queued job in a cleanup");
    expect(got.value() == 9, "pool: the queued job's own caught exception");
    release.store(true);
    expect(jobs[jobs.size() - 2]->result().value() == 1, "pool: the blocker's result");

    jobs.clear();
    (void)snakehead::gc::collect();
    std::printf("%s jobs_inline_fault\n", failures == 0 ? "ok" : "FAIL");
    return failures == 0 ? 0 : 1;
}
