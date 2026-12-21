// Executors (concurrent.futures.InterpreterPoolExecutor; runtime/include/snakehead/jobs.hpp,
// COMPILER.md, Jobs): an executor of 2 workers runs 40 jobs on at most 2 threads, and shutdown(wait)
// returns once every one of them ended (the queued ones too); a submit after shutdown is CPython's
// RuntimeError, max_workers <= 0 its ValueError; with default_max_workers() at 0 an executor made
// with max_workers=None runs each job at its submit, on the caller's thread; an executor collected
// before its shutdown lets its workers end, and the program still runs its queued jobs. Built and
// run by tests/runtime_test.py (also under ASan/UBSan and TSan).
// runtime_test: not gc-mini (worker threads and a heap a job: the mini collector has one heap and runs every job at its submit)
#include "snakehead/snakehead.hpp"

#include <atomic>
#include <chrono>
#include <cstdio>
#include <mutex>
#include <set>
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

std::vector<Object*> kept;
void trace_roots(snakehead::gc::Tracer& t, void*) noexcept
{
    for (Object* o : kept)
        t.mark(o);
}

std::atomic<int> ran{0};
std::atomic<int> running{0};
std::atomic<int> most{0};
std::mutex threads_lock;
std::set<std::thread::id> threads;

Int slow(Int k)
{
    const int now = running.fetch_add(1) + 1;
    int seen = most.load();
    while (now > seen && !most.compare_exchange_weak(seen, now)) {
    }
    {
        std::lock_guard<std::mutex> hold(threads_lock);
        threads.insert(std::this_thread::get_id());
    }
    std::this_thread::sleep_for(std::chrono::microseconds(300));
    list<Int> l;
    for (std::int64_t i = 0; i < 50; ++i)
        l.append(Int(i * k.value()));
    running.fetch_sub(1);
    ran.fetch_add(1);
    return Int(l.size().value() + k.value());
}

std::thread::id main_thread;

Int on_caller(Int k)
{
    return Int(std::this_thread::get_id() == main_thread ? k.value() : -1);
}

bool message_is(const char* m)
{
    return ctx().fault.message != nullptr && std::string(ctx().fault.message, ctx().fault.message_size) == m;
}

}  // namespace

int main()
{
    if (snakehead::gc::add_root_tracer(&trace_roots, nullptr) != Status::ok)
        return 2;
    main_thread = std::this_thread::get_id();

    // 1. two workers: 40 jobs, at most two at a time on at most two threads; shutdown(wait)
    //    returns once all have ended, and the results are right
    {
        Outcome o = enter([&] {
            Executor* ex = make_executor(Int(2));
            kept.push_back(ex);
            std::vector<Future<Int>*> fs;
            for (int k = 0; k < 40; ++k) {
                fs.push_back(submit_job(ex, &slow, Int(k)));
                kept.push_back(fs.back());
            }
            ex->shutdown(true);
            expect(ran.load() == 40, "1: shutdown(wait=True) waited for every job, the queued ones too");
            bool all_done = true, right = true;
            for (int k = 0; k < 40; ++k) {
                all_done = all_done && fs[static_cast<std::size_t>(k)]->done();
                right = right && fs[static_cast<std::size_t>(k)]->result().value() == 50 + k;
            }
            expect(all_done, "1: every job done after shutdown");
            expect(right, "1: every result right");
        });
        expect(static_cast<bool>(o), "1: no fault");
        expect(most.load() <= 2, "1: at most two jobs ran at once");
        expect(threads.size() <= 2 && threads.count(main_thread) == 0, "1: the jobs ran on at most two workers");
    }

    // 2. a submit after shutdown: RuntimeError, CPython's message
    {
        Outcome o = enter([&] {
            Executor* ex = make_executor(Int(1));
            kept.push_back(ex);
            ex->shutdown(false);
            (void)submit_job(ex, &slow, Int(1));
        });
        expect(!o && o.raised != nullptr && descriptor_of(o.raised) == &RuntimeError::descriptor,
               "2: a submit after shutdown faults with a RuntimeError");
        expect(!o && message_is("cannot schedule new futures after shutdown"), "2: CPython's message");
    }

    // 3. max_workers <= 0: ValueError, CPython's message
    {
        Outcome o = enter([&] { (void)make_executor(Int(0)); });
        expect(!o && o.raised != nullptr && descriptor_of(o.raised) == &ValueError::descriptor,
               "3: InterpreterPoolExecutor(0) faults with a ValueError");
        expect(!o && message_is("max_workers must be greater than 0"), "3: CPython's message");
    }

    // 4. default_max_workers() 0: max_workers=None runs each job at its submit, on this thread
    {
        set_default_max_workers(0);
        Outcome o = enter([&] {
            Executor* ex = make_executor();
            kept.push_back(ex);
            Future<Int>* f = submit_job(ex, &on_caller, Int(7));
            kept.push_back(f);
            expect(f->done(), "4: done() at once after the submit");
            expect(f->result().value() == 7, "4: the job ran on the caller's thread");
            ex->shutdown(true);
        });
        expect(static_cast<bool>(o), "4: no fault");
        set_default_max_workers(-1);
    }

    // 5. an executor dropped (and collected) with jobs still queued: they all run before the
    //    program goes on to exit (checked by the counter after the pools are joined: the exit
    //    handler of the runtime runs after main returns, so here the results are taken instead)
    {
        const int before = ran.load();
        std::vector<Future<Int>*> fs;
        Outcome o = enter([&] {
            Executor* ex = make_executor(Int(1));
            for (int k = 0; k < 10; ++k) {
                fs.push_back(submit_job(ex, &slow, Int(k)));
                kept.push_back(fs.back());
            }
        });
        expect(static_cast<bool>(o), "5: no fault");
        (void)snakehead::gc::collect();   // (the executor is unreachable: collected)
        o = enter([&] {
            for (Future<Int>* f : fs)
                (void)f->result();
        });
        expect(static_cast<bool>(o), "5: no fault taking the results");
        expect(ran.load() == before + 10, "5: the dropped executor's jobs all ran");
    }

    kept.clear();
    (void)snakehead::gc::collect();
    std::printf("%s jobs_executor\n", failures == 0 ? "ok" : "FAIL");
    return failures == 0 ? 0 : 1;
}
