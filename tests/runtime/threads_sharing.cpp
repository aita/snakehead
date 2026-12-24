// SPDX-License-Identifier: MIT
// runtime_test: threads
// begin_sharing(), what a host calls before a second thread of its own enters script code (SPEC.md 5.3 T7): each
// wrong use is the fatal error, named, and the right one lets the other thread in. (POSIX: a
// child process each, as the program's data is shared once and for good.)
#include <cstdio>
#include <cstdlib>
#include <string>
#include <thread>
#if !defined(_WIN32)
#include <sys/wait.h>
#include <unistd.h>
#endif

#include "snakehead/snakehead.hpp"
#include "snakehead/check.hpp"

using namespace snakehead;

namespace {

#define CHECK(x)                                                              \
    do {                                                                      \
        if (!(x)) {                                                           \
            std::fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #x);         \
            std::exit(1);                                                     \
        }                                                                     \
    } while (0)

#if !defined(_WIN32)
// What the child writes to stderr, and its status after.
std::string child(int (*run)())
{
    int ends[2];
    CHECK(pipe(ends) == 0);
    std::fflush(stdout);
    const pid_t pid = fork();
    CHECK(pid >= 0);
    if (pid == 0) {
        dup2(ends[1], 2);
        close(ends[0]);
        close(ends[1]);
        std::_Exit(run());
    }
    close(ends[1]);
    std::string out;
    char part[512];
    for (ssize_t n; (n = read(ends[0], part, sizeof part)) > 0;)
        out.append(part, static_cast<std::size_t>(n));
    close(ends[0]);
    int st = 0;
    CHECK(waitpid(pid, &st, 0) == pid && WIFEXITED(st));
    return out + "[" + std::to_string(WEXITSTATUS(st)) + "]";
}
bool has(const std::string& out, const char* what)
{
    if (out.find(what) != std::string::npos)
        return true;
    std::fprintf(stderr, "%s\nis not in:\n%s\n", what, out.c_str());
    return false;
}

int entered()
{
    int n = 0;
    const Outcome o = enter([&] { ++n; });
    return o ? n : o.stopped == Fatal::host_contract ? 7 : 9;
}
int on_another(int (*run)())
{
    int status = 0;
    std::thread([&] { status = run(); }).join();
    return status;
}

int in_a_poll()
{
    set_interrupt_poll([](void*) { snakehead::begin_sharing(); return false; }, nullptr, 1);
    const Outcome o = enter([] { (void)safepoint(); });
    return o.stopped == Fatal::host_contract ? 7 : 9;
}
struct Shares : Object {
    static const GcType gc_type;
    static const Descriptor descriptor;
    void trace_fields(Tracer&) const {}
};
const GcType Shares::gc_type = heap_type<Shares, [](Object*) noexcept { snakehead::begin_sharing(); }>();
const Descriptor Shares::descriptor = detail::runtime_descriptor<Shares>("Shares");
int in_a_finalizer()
{
    for (int i = 0; i < 1000; ++i)
        (void)make<Shares>();
    return snakehead::collect() ? 9 : 8;
}
int after_a_poll()
{
    set_interrupt_poll([](void*) { return false; }, nullptr, 1);
    CHECK(enter([] { CHECK(safepoint()); }));
    snakehead::begin_sharing();
    return on_another(&entered);
}
int by_another_thread()
{
    CHECK(entered() == 1);
    return on_another([] { snakehead::begin_sharing(); return 0; });
}
int not_called()
{
    CHECK(entered() == 1);
    return on_another(&entered);
}
int called()
{
    CHECK(entered() == 1);
    snakehead::begin_sharing();
    snakehead::begin_sharing();   // (again: nothing)
    CHECK(on_another(&entered) == 1);
    return entered();
}
int called_first()   // (before any thread entered: the first to come may be another)
{
    snakehead::begin_sharing();
    CHECK(on_another(&entered) == 1);
    return entered();
}
#endif

}  // namespace

int main()
{
#if !defined(_WIN32)
    const std::string poll = child(&in_a_poll), other = child(&by_another_thread), none = child(&not_called);
    CHECK(has(poll, "begin_sharing() in an interrupt poll's callback") && has(poll, "[7]"));
    CHECK(has(child(&in_a_finalizer), "begin_sharing() in a finalizer"));
    CHECK(has(other, "begin_sharing() on another thread than the one that has run the program") && has(other, "[1]"));
    CHECK(has(none, "a second thread enters script code: call snakehead::begin_sharing()") && has(none, "[1]"));   // (before its entry has a record)
    CHECK(has(child(&after_a_poll), "[1]"));
    CHECK(has(child(&called), "[1]"));
    CHECK(has(child(&called_first), "[1]"));
#endif
    std::printf("threads_sharing: ok\n");
    return 0;
}
