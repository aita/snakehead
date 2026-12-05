// The deterministic mode of jobs (set_job_threads(0); the engine's docs/design/jobs-0.2.md, slice 2,
// V5-7): each job runs at its submit, on the caller's thread, on a heap of its own. The same
// program twice gives the same output, line for line: the jobs' prints (some in pieces, beside the
// main thread's own unended line), their results, and a job that faults, whose fault result()
// gives again. done() is true as soon as submit returns, and no thread is started. Built and run by
// tests/runtime_test.py (also under ASan/UBSan and TSan).
#include "snakehead/snakehead.hpp"

#include <cstdio>
#include <string>
#include <thread>
#include <vector>

using namespace snakehead;
using snakehead::gc::Status;

namespace {

std::vector<std::string> out;   // what the sink received (only the main thread prints here)
void sink(std::FILE*, const std::string& line, void*) { out.push_back(line); }

std::thread::id main_id;
int failures = 0;

// a job that prints, partly in pieces, and returns a list
list<Int> chatter(Int job, Int n)
{
    if (std::this_thread::get_id() != main_id) {
        std::printf("FAIL job %lld ran on another thread\n", static_cast<long long>(job.value()));
        ++failures;
    }
    list<Int> l;
    for (std::int64_t i = 0; i < n.value(); ++i) {
        if (i % 3 == 0) {
            print_with(str(" "), str(""), str("job"), Int(job));
            print(str(" item"), Int(i));
        } else {
            print(str("job"), Int(job), str("item"), Int(i));
        }
        l.append(Int(job.value() * 100 + i));
    }
    return l;
}

// a job that faults half way
list<Int> faulty(Int job, Int n)
{
    print(str("faulty"), Int(job), str("starts"));
    if (n.value() > 2)
        fault_message(FaultKind::ValueError, "too many", 8);
    return list<Int>();
}

std::vector<Job<list<Int>>*> jobs;
void trace_roots(snakehead::gc::Tracer& t, void*) noexcept
{
    for (Job<list<Int>>* j : jobs)
        t.mark(j);
}

std::vector<std::string> scenario()
{
    out.clear();
    jobs.clear();
    print_with(str(" "), str(""), str("main begins a line;"));   // the first job's first piece joins it
    for (std::int64_t k = 1; k <= 12; ++k) {
        Job<list<Int>>* j = k % 5 == 0 ? submit_job(&faulty, Int(k), Int(k)) : submit_job(&chatter, Int(k), Int(k % 4 + 1));
        if (!j->done()) {
            std::printf("FAIL job %lld not done after its submit\n", static_cast<long long>(k));
            ++failures;
        }
        jobs.push_back(j);
        print(str("main submitted"), Int(k));
    }
    // results, in an order unlike the submissions'
    for (std::int64_t k = 12; k >= 1; --k) {
        Job<list<Int>>* j = jobs[static_cast<std::size_t>(k - 1)];
        list<Int> l;
        const bool faulted = guarded_call([&] { l = j->result(); });
        if (faulted) {
            print(str("job"), Int(k), str("faulted:"), str(fault_name()), str(ctx().fault.message));
            continue;
        }
        std::string line = "job " + std::to_string(k) + " gave";
        for (std::int64_t i = 0; i < l.size().value(); ++i)
            line += " " + std::to_string(l.unchecked(i).value());
        print(str(line));
    }
    jobs.clear();
    (void)snakehead::gc::collect();
    return out;
}

}  // namespace

int main()
{
    main_id = std::this_thread::get_id();
    set_job_threads(0);
    set_line_sink(&sink, nullptr);
    if (snakehead::gc::add_root_tracer(&trace_roots, nullptr) != Status::ok)
        return 2;
    const std::vector<std::string> first = scenario();
    const std::vector<std::string> second = scenario();
    set_line_sink(nullptr, nullptr);
    if (first != second) {
        std::printf("FAIL two runs differ (%zu and %zu lines)\n", first.size(), second.size());
        ++failures;
    }
    // what the first job printed began on the main thread's line, as on the stream
    if (first.empty() || first[0] != "main begins a line;job 1 item 0") {
        std::printf("FAIL first line: %s\n", first.empty() ? "(none)" : first[0].c_str());
        ++failures;
    }
    // each job's lines come right after its submit's, before the next submit's line
    std::size_t at = 0;
    for (std::int64_t k = 1; k <= 12; ++k) {
        const std::string mark = "main submitted " + std::to_string(k);
        while (at < first.size() && first[at] != mark)
            ++at;
        if (at == first.size()) {
            std::printf("FAIL no line '%s'\n", mark.c_str());
            ++failures;
            break;
        }
        const std::string last = k % 5 == 0 ? "faulty " + std::to_string(k) + " starts"
                                            : "job " + std::to_string(k) + " item " + std::to_string(k % 4);
        if (at == 0 || first[at - 1] != last) {
            std::printf("FAIL before '%s': '%s', not '%s'\n", mark.c_str(), at == 0 ? "" : first[at - 1].c_str(),
                        last.c_str());
            ++failures;
        }
    }
    bool saw_fault = false;
    for (const std::string& l : first)
        saw_fault = saw_fault || l == "job 10 faulted: ValueError too many";
    if (!saw_fault) {
        std::printf("FAIL the fault of job 10 not given by its result()\n");
        ++failures;
    }
    std::printf("%s jobs_deterministic: %zu lines, the same twice\n", failures == 0 ? "ok" : "FAIL", first.size());
    return failures == 0 ? 0 : 1;
}
