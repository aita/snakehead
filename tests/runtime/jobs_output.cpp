// Jobs and the process's output and its reports (COMPILER.md, Jobs): print
// from any thread goes to the one line sink the host set (set_line_sink), each line whole, even
// a line one thread writes in pieces (print(end=...)) while others print theirs, and the start
// of a line a job never ended, given as a line when the job ends; and exceptions
// raised and reported on several threads at once keep to their own thread's state. Built and run by tests/runtime_test.py; the race checks are TSan's
// (-fsanitize=thread), which runs it too.
// runtime_test: not gc-mini (worker threads and a heap a job: the mini collector has one heap and runs every job at its submit)
#include "snakehead/snakehead.hpp"

#include <chrono>
#include <cstdio>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

using namespace snakehead;

namespace {

constexpr std::int64_t lines_per_job = 60;

// the sink: called outside the runtime's lock, from several threads at once
std::mutex sink_lock;
std::vector<std::string> sunk;
std::vector<std::string> tails;
int sunk_stderr = 0;
void sink(std::FILE* stream, const std::string& line, void*)
{
    std::lock_guard<std::mutex> hold(sink_lock);
    if (line.rfind("tail ", 0) == 0) {
        tails.push_back(line);
        return;
    }
    if (stream == stderr)
        ++sunk_stderr;
    sunk.push_back(line);
}

std::string line_of(std::int64_t job, std::int64_t i) { return "job " + std::to_string(job) + " line " + std::to_string(i); }

// a job that prints: every other line in three pieces (print(..., end="") twice, then print)
Int chatter(Int job)
{
    for (std::int64_t i = 0; i < lines_per_job; ++i) {
        const std::string whole = line_of(job.value(), i);
        if (i % 2 == 0) {
            print(str(whole));
        } else {
            print_with(str(" "), str(""), str(whole.substr(0, 3)));
            print_with(str(" "), str(""), str(whole.substr(3, 4)));
            print(str(whole.substr(7)));
        }
    }
    print_with(str(" "), str(""), str("tail"), str(std::to_string(job.value())));   // never ended
    return job;
}

// a job that raises: an attribute read before it is set, and its report
Int unset_read(Int job)
{
    list<Int> l;
    detail::raise_no_attribute(l.object(), "field");
    (void)format_exception(ctx().raised);
    return job;
}

std::vector<Future<Int>*> printing, raising;
void trace_roots(snakehead::gc::Tracer& t, void*) noexcept
{
    for (Future<Int>* j : printing)
        t.mark(j);
    for (Future<Int>* j : raising)
        t.mark(j);
}

}  // namespace

int main()
{
    int failures = 0;
    if (snakehead::gc::add_root_tracer(&trace_roots, nullptr) != snakehead::gc::Status::ok)
        return 2;
    set_line_sink(&sink, nullptr);
    const std::int64_t count = 12;
    for (std::int64_t j = 1; j <= count; ++j) {
        printing.push_back(submit_job(&chatter, Int(j)));
        raising.push_back(submit_job(&unset_read, Int(j)));
    }
    // the main thread raises too, meanwhile
    for (int k = 0; k < 20; ++k) {
        const bool faulted = guarded_call([] {
            list<Int> l;
            detail::raise_no_attribute(l.object(), "other");
        });
        char report[200];
        fault_report(report, sizeof report);
        if (!faulted || std::string(report).find("has no attribute 'other'") == std::string::npos)
            ++failures;
    }
    // (the workers', every one: result() would run a job still queued on this thread, whose unended line
    // is this thread's)
    for (Future<Int>* j : printing) {
        while (!j->done())
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
        (void)j->result();
    }
    for (Future<Int>* j : raising) {
        const Outcome o = enter([j] { (void)j->result(); });
        if (o.raised == nullptr || descriptor_of(o.raised) != &AttributeError::descriptor ||
            exception_str(o.raised).view().find("'field'") == std::string_view::npos) {
            std::printf("FAIL a job's exception\n");
            ++failures;
        }
    }
    set_line_sink(nullptr, nullptr);
    // every line whole, in each job's order
    std::vector<std::int64_t> next(static_cast<std::size_t>(count) + 1, 0);
    for (const std::string& l : sunk) {
        long long job = 0, i = 0;
        if (std::sscanf(l.c_str(), "job %lld line %lld", &job, &i) != 2 || job < 1 || job > count ||
            l != line_of(job, i) || i != next[static_cast<std::size_t>(job)]) {
            std::printf("FAIL a line mixed or out of order: \"%s\"\n", l.c_str());
            ++failures;
            break;
        }
        next[static_cast<std::size_t>(job)] += 1;
    }
    if (tails.size() != static_cast<std::size_t>(count)) {
        std::printf("FAIL %zu unended lines given at the jobs' ends, expected %lld\n", tails.size(),
                    static_cast<long long>(count));
        ++failures;
    }
    if (sunk.size() != static_cast<std::size_t>(count * lines_per_job) || sunk_stderr != 0) {
        std::printf("FAIL %zu lines sunk (%d to stderr), expected %lld\n", sunk.size(), sunk_stderr,
                    static_cast<long long>(count * lines_per_job));
        ++failures;
    }
    std::printf("%s jobs_output: %zu lines from %lld jobs\n", failures == 0 ? "ok" : "FAIL", sunk.size(),
                static_cast<long long>(count));
    return failures == 0 ? 0 : 1;
}
