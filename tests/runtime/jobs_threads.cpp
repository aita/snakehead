// Jobs (runtime/include/snakehead/jobs.hpp; COMPILER.md, Jobs) under load: 48
// jobs, each on a thread and a heap of its own, build lists of strs (with garbage) from copied
// arguments, while the main thread allocates and runs collection slices, so that results are
// adopted while the main heap is idle, marking or sweeping. Every result taken must hold what the
// job built; a third of the jobs are dropped untaken (their heaps freed by the Future's finalizer, or
// adopted and collected); at the end the main heap holds exactly what is still reachable. Built
// and run by tests/runtime_test.py (with --sanitize under AddressSanitizer and UBSan).
// runtime_test: not gc-mini (a heap a job, and an exact count of live objects at the end: the mini collector has one heap and scans the stack conservatively)
#include "snakehead/snakehead.hpp"

#include <cstdio>
#include <string>
#include <vector>

using namespace snakehead;
using snakehead::gc::BoxReport;
using snakehead::gc::Status;

namespace {

std::int64_t ticks = 0;
std::int64_t tick_clock(void*) noexcept { return ticks++; }

using Strs = list<str>;

std::vector<Future<Strs>*> jobs;
std::vector<Strs> kept;
void trace_roots(snakehead::gc::Tracer& t, void*) noexcept
{
    for (Future<Strs>* j : jobs)
        t.mark(j);
    for (const Strs& l : kept)
        t.mark(l.object());
}

std::string expected(std::int64_t seed, std::int64_t i, const std::string& tag)
{
    return tag + ":" + std::to_string(seed) + ":" + std::to_string(i * seed % 9973);
}

// a job: n strs tagged with `tag`, and as many dropped along the way
Strs build(Int seed, Int n, str tag)
{
    Strs out;
    for (std::int64_t i = 0; i < n.value(); ++i) {
        Strs garbage;
        garbage.append(str(std::string(static_cast<std::size_t>(i % 50), 'x')));
        out.append(str(expected(seed.value(), i, std::string(tag.view()))));
    }
    return out;
}

int failures = 0;

void check(const Strs& l, std::int64_t seed, std::int64_t n, const std::string& tag)
{
    if (l.size().value() != n) {
        std::printf("FAIL job %lld: %lld strs, expected %lld\n", static_cast<long long>(seed),
                    static_cast<long long>(l.size().value()), static_cast<long long>(n));
        ++failures;
        return;
    }
    for (std::int64_t i = 0; i < n; ++i) {
        if (std::string(l.unchecked(i).view()) != expected(seed, i, tag)) {
            std::printf("FAIL job %lld: item %lld\n", static_cast<long long>(seed), static_cast<long long>(i));
            ++failures;
            return;
        }
    }
}

// the main thread's own work between results: garbage, and a few slices of collection
void churn(int slices)
{
    for (int k = 0; k < 200; ++k) {
        Strs g;
        g.append(str(std::string(static_cast<std::size_t>(k % 70), 'm')));
    }
    BoxReport rep;
    for (int k = 0; k < slices; ++k)
        (void)snakehead::gc::collect_until(snakehead::gc::now_ns() + 2, &rep);
}

}  // namespace

int main()
{
    snakehead::gc::set_test_mode(true);
    snakehead::gc::set_clock(&tick_clock, nullptr);
    snakehead::gc::Settings cfg = snakehead::gc::settings();
    cfg.slice_marks = 64;
    cfg.slice_objects = 256;
    snakehead::gc::set_settings(cfg);
    if (snakehead::gc::add_root_tracer(&trace_roots, nullptr) != Status::ok)
        return 2;

    (void)snakehead::gc::collect();
    const std::uint64_t before = snakehead::gc::stats().live_objects;
    const std::int64_t count = 48;
    const std::string tag = "tag";
    for (std::int64_t s = 1; s <= count; ++s) {
        jobs.push_back(submit_job(&build, Int(s), Int(200 + s * 10), str(tag)));
        churn(static_cast<int>(s % 4));
    }
    // take two thirds of the results, in an order unlike the submissions', collecting meanwhile
    for (std::int64_t k = 0; k < count; ++k) {
        const std::int64_t s = (k * 7) % count + 1;
        if (s % 3 == 0)
            continue;
        Future<Strs>* j = jobs[static_cast<std::size_t>(s - 1)];
        Strs l = j->result();
        check(l, s, 200 + s * 10, tag);
        kept.push_back(l);
        // taken again: the same list
        if (j->result().object() != l.object()) {
            std::printf("FAIL job %lld: a second result() gave another list\n", static_cast<long long>(s));
            ++failures;
        }
        churn(static_cast<int>(k % 5));
    }
    // drop every job: the untaken ones' heaps are freed (or adopted first if they had finished)
    jobs.clear();
    for (int k = 0; k < 3; ++k)
        (void)snakehead::gc::collect();
    for (std::size_t i = 0; i < kept.size(); ++i) {
        const std::int64_t n = kept[i].size().value();
        check(kept[i], (n - 200) / 10, n, tag);
    }
    kept.clear();
    for (int k = 0; k < 3; ++k)
        (void)snakehead::gc::collect();
    const auto stats = snakehead::gc::stats();
    if (stats.live_objects != before) {
        std::printf("FAIL %lld objects left after dropping everything\n", static_cast<long long>(stats.live_objects));
        ++failures;
    }
    std::printf("%s jobs_threads: %lld jobs\n", failures == 0 ? "ok" : "FAIL", static_cast<long long>(count));
    return failures == 0 ? 0 : 1;
}
