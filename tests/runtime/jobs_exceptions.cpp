// The caller's exception state around script code run inside it (E1 jobs; review):
// a job run on the caller's thread, and a host entry entered from a cleanup while a fault
// unwinds, keep the caller's fault, its object, the exception being handled and the depth aside
// and put them back (errors.hpp, save_outer); a job starts handling nothing at depth 0; result()
// raises the job's fault with its own object, so a KeyError keeps its key. Built and run by
// tests/runtime_test.py (also under ASan/UBSan and TSan).
#include "snakehead/snakehead.hpp"

#include <cstdio>
#include <cstring>
#include <string>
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

std::vector<Object*> kept;
void trace_roots(snakehead::gc::Tracer& t, void*) noexcept
{
    for (Object* o : kept)
        t.mark(o);
}

// e.args as a list (empty for ())
list<Any> args_of(const BaseException* e)
{
    if (e->args_ == nullptr)
        return list<Any>();
    return list<Any>::of_object(static_cast<ListObject<Any>*>(e->args_));
}

// a KeyError fault whose key is `key` (args = (key,))
void key_fault_of(const char* key)
{
    dict<str, Int> d;
    (void)d[str(key)];
}

void caller_fault() { fault_message(FaultKind::IndexError, "list index out of range", 23); }

// what a job saw when it began
BaseException* job_handling = reinterpret_cast<BaseException*>(1);
std::uint32_t job_depth = 12345;

// a job that faults and catches it inside (a host entry of its own), then returns
Int caught_inside(Int n)
{
    job_handling = handling();
    job_depth = depth_of(ctx());
    const bool faulted = guarded_call([] { fault_message(FaultKind::ZeroDivisionError, "division by zero", 16); });
    return Int(faulted ? n.value() : -1);
}

// a job whose KeyError fault (args = (key,)) leaves it
Int key_fault(Int)
{
    job_handling = handling();
    key_fault_of("k");
    return Int(0);
}

// a job that raises a ValueError and returns with it pending
Int raises(Int)
{
    job_handling = handling();
    raise_text<ValueError>("v");
    return Int(0);
}

// a job stopped by a fatal error
Int fatal_job(Int)
{
    fatal(Fatal::value, "a value the subset cannot represent (test)");
}

}  // namespace

int main()
{
    if (snakehead::gc::add_root_tracer(&trace_roots, nullptr) != Status::ok)
        return 2;
    set_default_max_workers(0);

    // 1. a job run in a cleanup while the caller's IndexError unwinds: the caller's fault object,
    //    handled exception and depth come back, and the job saw none of them
    {
        BaseException* in_cleanup = nullptr;
        BaseException* after_job = nullptr;
        std::uint32_t depth_in_cleanup = 0, depth_after = 0;
        Int got = Int(0);
        Outcome o = enter([&] {
            try_finally(caller_fault, [&] {
                in_cleanup = handling();
                depth_in_cleanup = depth_of(ctx());
                Future<Int>* j = submit_job(&caught_inside, Int(5));
                kept.push_back(j);
                got = j->result();
                after_job = handling();
                depth_after = depth_of(ctx());
            });
        });
        expect(!o && o.raised != nullptr && descriptor_of(o.raised) == &IndexError::descriptor,
               "1: the caller's IndexError is the outcome");
        expect(in_cleanup != nullptr && in_cleanup == o.raised, "1: the cleanup handles the caller's fault object");
        expect(after_job == in_cleanup, "1: the handled exception is put back after the job");
        expect(depth_after == depth_in_cleanup, "1: the depth is put back after the job");
        expect(job_handling == nullptr, "1: the job began handling nothing");
        expect(job_depth == 0, "1: the job began at depth 0");
        expect(got.value() == 5, "1: the job's own caught fault");
        (void)snakehead::gc::collect();
        expect(fault_exception() == o.raised, "1: the fault object is the caller's after a collection");
    }

    // 2. a job submitted inside `except KeyError`: its exceptions have no __context__ (the
    //    caller's KeyError is of the caller's heap), and result() gives the job's own objects
    {
        BaseException* job_raised = nullptr;
        BaseException* job_fault = nullptr;
        Outcome o = enter([&] {
            try_([] { raise_text<KeyError>("outer"); }, except<KeyError>([&](KeyError*) {
                     Future<Int>* j = submit_job(&raises, Int(1));
                     kept.push_back(j);
                     expect(job_handling == nullptr, "2: the job began handling nothing");
                     (void)j->result();
                     if (raised())
                         job_raised = take_raised();
                 }));
        });
        expect(static_cast<bool>(o), "2: the entry ended normally");
        expect(job_raised != nullptr && descriptor_of(job_raised) == &ValueError::descriptor,
               "2: result() raised the job's ValueError");
        expect(job_raised == nullptr || job_raised->context == nullptr || descriptor_of(job_raised->context) == &KeyError::descriptor,
               "2: the ValueError's context is none, or the handled KeyError (result()'s raise)");

        o = enter([&] {
            Future<Int>* j = submit_job(&key_fault, Int(1));
            kept.push_back(j);
            (void)j->result();
        });
        job_fault = o.raised;
        expect(!o && job_fault != nullptr && descriptor_of(job_fault) == &KeyError::descriptor,
               "2: result() faulted with the job's KeyError");
        expect(job_fault != nullptr && job_fault->context == nullptr, "2: the job's KeyError has no context");
        expect(job_fault != nullptr && args_of(job_fault).size().value() == 1 &&
                   std::string(unbox_str(args_of(job_fault).unchecked(0)).view()) == "k",
               "2: the job's KeyError keeps its key as args, not its repr");
    }

    // 3. a host function that re-enters script code from a cleanup while a fault unwinds: its own
    //    fault is caught there, and the caller's fault goes on unchanged
    {
        Outcome inner;
        Outcome o = enter([&] {
            try_finally(caller_fault, [&] {
                inner = enter([] { key_fault_of("inner"); });
            });
        });
        expect(!inner && inner.raised != nullptr && descriptor_of(inner.raised) == &KeyError::descriptor,
               "3: the re-entered code's KeyError is its outcome");
        expect(!o && o.raised != nullptr && descriptor_of(o.raised) == &IndexError::descriptor,
               "3: the caller's IndexError goes on after the cleanup");
        expect(ctx().fault.kind == FaultKind::IndexError && ctx().fault.message != nullptr &&
                   std::strcmp(ctx().fault.message, "list index out of range") == 0 && !ctx().fault.has_context,
               "3: the caller's fault, its kind and message, with no context");
        expect(o.raised != nullptr && o.raised->context == nullptr, "3: the IndexError took no context from inside");
    }

    // 4. a fatal error in a job run on the caller's thread: the caller's host entry returns
    //    "stopped" (no cleanup of the caller's runs), and restart() lets script code run again
    {
        bool cleanup_ran = false;
        Outcome o = enter([&] {
            try_finally([] { kept.push_back(submit_job(&fatal_job, Int(1))); }, [&] { cleanup_ran = true; });
        });
        expect(!o && o.stopped == Fatal::value && o.raised == nullptr, "4: the caller's entry returned stopped");
        expect(!cleanup_ran, "4: no cleanup of the caller's ran");
        expect(stopped() == Fatal::value, "4: the thread is stopped");
        restart();
        bool ran = false;
        o = enter([&] { ran = true; });
        expect(static_cast<bool>(o) && ran, "4: script code runs again after restart()");
    }

    kept.clear();
    (void)snakehead::gc::collect();
    std::printf("%s jobs_exceptions\n", failures == 0 ? "ok" : "FAIL");
    return failures == 0 ? 0 : 1;
}
