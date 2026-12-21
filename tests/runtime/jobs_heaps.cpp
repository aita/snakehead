// A job's heap freed without a collection: once the job has ended and its result was taken,
// or once its Future was let go of (drop_job, as a submit whose value is not used; or its collection),
// whichever comes last, the job's state and heap are deleted at once. The main heap is never
// collected here until the end, as in a stand-alone program, and yet:
// - jobs whose results (lists of lists of strs) are taken leave no state behind;
// - 100k jobs whose sendable results are taken leave none either, and memory stays bounded (the
//   results are copied out and the heaps freed whole; the heap ids, 16k of them, never run out);
// - 100k jobs dropped at their submit leave none either, and the process's memory stays bounded;
// - a job that raises, or faults, raises the same object (and the fault its message) on every
//   result(), after its state is gone;
// - a job dropped while it runs keeps its state until it ends; a job that has not ended is never
//   freed; a Future collected after its result was taken lets go of nothing twice.
// Built and run by tests/runtime_test.py (also under ASan/UBSan and TSan).
// runtime_test: not gc-mini (worker threads and a heap a job: the mini collector has one heap and runs every job at its submit)
#include "snakehead/snakehead.hpp"

#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <string>
#include <thread>
#include <vector>
#if defined(__linux__)
#include <unistd.h>
#endif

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

#if defined(__SANITIZE_ADDRESS__) || defined(__SANITIZE_THREAD__)
#define JOBS_HEAPS_SANITIZED 1
#elif defined(__has_feature)
#if __has_feature(address_sanitizer) || __has_feature(thread_sanitizer)
#define JOBS_HEAPS_SANITIZED 1
#endif
#endif

// The process's resident memory in bytes (0 where it is not known, or not meaningful: a
// sanitizer's quarantine holds what is freed).
std::uint64_t resident()
{
#if defined(__linux__) && !defined(JOBS_HEAPS_SANITIZED)
    std::FILE* f = std::fopen("/proc/self/statm", "r");
    if (f == nullptr)
        return 0;
    unsigned long long size = 0, pages = 0;
    const int n = std::fscanf(f, "%llu %llu", &size, &pages);
    std::fclose(f);
    return n == 2 ? pages * static_cast<std::uint64_t>(sysconf(_SC_PAGESIZE)) : 0;
#else
    return 0;
#endif
}

// Waits until at most `n` jobs' states are alive (the job threads let go of theirs just after the
// jobs end); false after 20 seconds.
bool settle_to(std::int64_t n)
{
    for (int i = 0; i < 20000; ++i) {
        if (live_job_states() <= n)
            return true;
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
    return false;
}

std::string word(std::int64_t seed, std::int64_t k) { return "w" + std::to_string(seed * 7 + k); }

// a job: a list of lists of strs (nested objects of the job's heap), with garbage beside it
list<list<str>> nested(Int seed)
{
    list<list<str>> out;
    for (std::int64_t k = 0; k < 3; ++k) {
        list<str> garbage;
        garbage.append(str(std::string(static_cast<std::size_t>(16 + k), 'g')));
        list<str> inner;
        inner.append(str(word(seed.value(), k)));
        inner.append(str(word(seed.value(), k + 10)));
        out.append(inner);
    }
    return out;
}

// a job with a sendable result: a str and an int, with garbage beside them
std::tuple<str, Int> labelled(Int seed)
{
    list<str> garbage;
    for (std::int64_t k = 0; k < 4; ++k)
        garbage.append(str(word(seed.value(), k)));
    return {str(word(seed.value(), 99)), Int(seed.value() * 3)};
}

// a job whose value is not used: garbage, and an int
Int busy(Int seed)
{
    list<str> garbage;
    for (std::int64_t k = 0; k < 4; ++k)
        garbage.append(str(word(seed.value(), k)));
    return Int(garbage.size().value() + seed.value());
}

std::atomic<bool> release_slow{false};
// a job that runs until told to end
Int slow(Int n)
{
    list<str> held;
    held.append(str("held"));
    while (!release_slow.load(std::memory_order_acquire))
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    return n;
}

// a job that raises a ValueError (returning with it pending)
Int raises(Int)
{
    raise_text<ValueError>("from the job");
    return Int(0);
}

// a job whose KeyError fault leaves it
Int key_fault(Int)
{
    dict<str, Int> d;
    (void)d[str("missing key")];
    return Int(0);
}

bool nested_right(const list<list<str>>& l, std::int64_t seed)
{
    if (l.size().value() != 3)
        return false;
    for (std::int64_t k = 0; k < 3; ++k) {
        const list<str> inner = l.unchecked(k);
        if (inner.size().value() != 2 || std::string(inner.unchecked(0).view()) != word(seed, k) ||
            std::string(inner.unchecked(1).view()) != word(seed, k + 10))
            return false;
    }
    return true;
}

constexpr std::int64_t count = 100000;
constexpr std::int64_t batch = 512;
// (an adopted heap's pages stay the main heap's, which never collects here: fewer of these)
constexpr std::int64_t adopted_count = 1024;

// Fails when resident memory grew by more than 96 MiB from `early` (not known: no check).
void bounded(std::uint64_t early, const char* what)
{
    const std::uint64_t late = resident();
    if (early != 0 && late > early + 96ull * 1024 * 1024) {
        std::printf("FAIL %s: resident memory grew from %llu to %llu bytes\n", what,
                    static_cast<unsigned long long>(early), static_cast<unsigned long long>(late));
        ++failures;
    }
}

}  // namespace

int main()
{
    if (snakehead::gc::add_root_tracer(&trace_roots, nullptr) != Status::ok)
        return 2;
    set_default_max_workers(3);
    const std::int64_t base = live_job_states();
    expect(base == 0, "no job state before the first submit");

    // 1. results taken: each batch's states are gone once its results are taken and the job
    //    threads let go; the results (adopted) stay right after their heaps are freed
    {
        std::vector<Future<list<list<str>>>*> js;
        std::vector<list<list<str>>> firsts;   // a result of each batch, checked again at the end
        std::int64_t most = 0;
        bool right = true;
        for (std::int64_t s = 0; s < adopted_count; s += batch) {
            js.clear();
            for (std::int64_t i = s; i < s + batch && i < adopted_count; ++i)
                js.push_back(submit_job(&nested, Int(i)));
            for (std::size_t k = 0; k < js.size(); ++k) {
                const list<list<str>> l = js[k]->result();
                right = right && nested_right(l, s + static_cast<std::int64_t>(k));
                right = right && js[k]->done() && js[k]->state == nullptr;
                if (k == 0)
                    firsts.push_back(l);
            }
            const std::int64_t live = live_job_states();
            most = live > most ? live : most;
            expect(settle_to(base), "1: a batch's states let go of once its results are taken");
        }
        expect(right, "1: every result right, its Future done and its state let go of");
        expect(most <= batch, "1: at most a batch of states alive");
        bool again = true;
        for (std::size_t k = 0; k < firsts.size(); ++k)
            again = again && nested_right(firsts[k], static_cast<std::int64_t>(k) * batch);
        expect(again, "1: the results kept stay right after their jobs' heaps are freed");
        // a result taken twice: the same object
        Future<list<list<str>>>* j = submit_job(&nested, Int(5));
        kept.push_back(j);
        expect(j->result().object() == j->result().object(), "1: result() gives the same object again");
    }

    // 1b. sendable results (a str and an int) taken: copied out, each job's heap freed whole, so
    //     100k of them (heap ids reused many times over) keep memory bounded
    {
        std::vector<Future<std::tuple<str, Int>>*> js;
        std::uint64_t rss_early = 0;
        bool right = true;
        for (std::int64_t s = 0; s < count; s += batch) {
            js.clear();
            for (std::int64_t i = s; i < s + batch; ++i)
                js.push_back(submit_job(&labelled, Int(i)));
            for (std::size_t k = 0; k < js.size(); ++k) {
                const std::int64_t i = s + static_cast<std::int64_t>(k);
                const std::tuple<str, Int> got = js[k]->result();
                right = right && std::string(std::get<0>(got).view()) == word(i, 99) && std::get<1>(got).value() == i * 3;
                right = right && std::get<0>(js[k]->result()).object() == std::get<0>(got).object();
            }
            expect(settle_to(base), "1b: a batch's states let go of once its results are taken");
            if (s == batch * 20)
                rss_early = resident();
        }
        expect(right, "1b: every sendable result right, the same str each time");
        bounded(rss_early, "1b: 100k sendable results taken");
    }

    // 2. dropped at the submit (a submit whose value is not used): the states go when the jobs end,
    //    and memory stays bounded (no collection of the main heap meanwhile)
    {
        std::uint64_t rss_early = 0;
        for (std::int64_t s = 0; s < count; s += batch) {
            for (std::int64_t i = s; i < s + batch; ++i)
                drop_job(submit_job(&busy, Int(i)));
            expect(settle_to(base), "2: dropped jobs' states let go of when they end");
            if (s == batch * 20)
                rss_early = resident();
        }
        // (each Future object stays in the main heap, about a hundred bytes, as nothing collects it)
        bounded(rss_early, "2: 100k jobs dropped at their submit");
    }

    // 3. a job that raises, one that faults: the same object on every result(), after the state is gone
    {
        Future<Int>* j = submit_job(&raises, Int(1));
        kept.push_back(j);
        BaseException* first = nullptr;
        BaseException* second = nullptr;
        (void)enter([&] {
            (void)j->result();
            if (raised())
                first = take_raised();
        });
        expect(j->state == nullptr && settle_to(base), "3: a raising job's state let go of");
        (void)snakehead::gc::collect();   // (the exception is the Future's, of the main heap now)
        (void)enter([&] {
            (void)j->result();
            if (raised())
                second = take_raised();
        });
        expect(first != nullptr && descriptor_of(first) == &ValueError::descriptor, "3: result() raised the ValueError");
        expect(first == second, "3: the same ValueError the second time");

        Future<Int>* f = submit_job(&key_fault, Int(1));
        kept.push_back(f);
        Outcome o1 = enter([&] { (void)f->result(); });
        expect(f->state == nullptr && settle_to(base), "3: a faulting job's state let go of");
        (void)snakehead::gc::collect();
        Outcome o2 = enter([&] { (void)f->result(); });
        expect(!o1 && o1.raised != nullptr && descriptor_of(o1.raised) == &KeyError::descriptor,
               "3: result() faulted with the KeyError");
        expect(o1.raised == o2.raised, "3: the same KeyError the second time");
        expect(!o2 && ctx().fault.kind == FaultKind::KeyError && ctx().fault.message != nullptr &&
                   std::strstr(ctx().fault.message, "missing key") != nullptr,
               "3: the fault's kind and message the second time");
    }

    // 4. a job that has not ended is not freed, dropped or not; dropped, it goes when it ends
    {
        release_slow.store(false);
        Future<Int>* kept_one = submit_job(&slow, Int(7));
        kept.push_back(kept_one);
        Future<Int>* dropped = submit_job(&slow, Int(8));
        drop_job(dropped);
        std::this_thread::sleep_for(std::chrono::milliseconds(30));
        expect(live_job_states() == base + 2, "4: running jobs keep their states, dropped or not");
        expect(!kept_one->done(), "4: the running job is not done");
        release_slow.store(true, std::memory_order_release);
        expect(settle_to(base + 1), "4: the dropped job's state let go of when it ends");
        expect(live_job_states() == base + 1, "4: the kept job's state stays until its result is taken");
        expect(kept_one->result().value() == 7 && settle_to(base), "4: its result, then its state let go of");
    }

    // 5. Futures collected after their results were taken, or untaken: nothing let go of twice
    kept.clear();
    for (int k = 0; k < 3; ++k)
        (void)snakehead::gc::collect();
    {
        Future<list<list<str>>>* untaken = submit_job(&nested, Int(3));
        (void)untaken;
        expect(settle_to(base + 1), "5: an untaken job's state kept by its Future");
        for (int k = 0; k < 3; ++k)
            (void)snakehead::gc::collect();
        expect(settle_to(base), "5: an untaken Future collected lets go of its state");
    }

    // 6. no threads (each job runs at its submit): the same
    set_default_max_workers(0);
    for (std::int64_t i = 0; i < 20000; ++i) {
        Future<list<list<str>>>* j = submit_job(&nested, Int(i));
        if (i % 2 == 0)
            drop_job(j);
        else if (!nested_right(j->result(), i))
            expect(false, "6: a result run at its submit");
    }
    expect(live_job_states() == base, "6: no state left with no threads");

    std::printf("%s jobs_heaps\n", failures == 0 ? "ok" : "FAIL");
    return failures == 0 ? 0 : 1;
}
