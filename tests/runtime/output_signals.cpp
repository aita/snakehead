// SPDX-License-Identifier: MIT
// The standard output of a process whose signals and exit are its own, as a host's (docs/design/output.md):
// every line arrives, whole and in order, where a timer's signal interrupts the writes and the reader is slow; what
// is left in the buffer goes out at exit(), and what an exit function prints after that too. Built and run by
// tests/runtime_test.py; exits 0 when every check holds.
#include "snakehead/snakehead.hpp"

#include <cstdio>
#include <cstdlib>
#include <string>

#if !defined(_WIN32)
#include <sys/time.h>
#include <sys/wait.h>

#include <csignal>
#include <unistd.h>

using namespace snakehead;

namespace {

int failures = 0;

// What a child writes to its standard output, read a little at a time.
template <class F>
std::string written(F child, bool slowly)
{
    int ends[2];
    if (pipe(ends) != 0)
        std::abort();
    const pid_t pid = fork();
    if (pid == 0) {
        dup2(ends[1], 1);
        close(ends[0]);
        close(ends[1]);
        child();
        std::exit(0);
    }
    close(ends[1]);
    std::string got;
    char some[3000];
    for (;;) {
        const ssize_t n = read(ends[0], some, sizeof some);
        if (n <= 0)
            break;
        got.append(some, static_cast<std::size_t>(n));
        if (slowly)
            usleep(300);
    }
    close(ends[0]);
    int status = 0;
    if (waitpid(pid, &status, 0) != pid || !WIFEXITED(status) || WEXITSTATUS(status) != 0) {
        std::fprintf(stderr, "FAIL a child's status %d\n", status);
        ++failures;
    }
    return got;
}

void check(const char* what, const std::string& got, const std::string& want)
{
    if (got == want)
        return;
    std::fprintf(stderr, "FAIL %s: %zu bytes, expected %zu\n", what, got.size(), want.size());
    ++failures;
}

void late() { print("late"); }

}  // namespace

int main()
{
    std::string want;
    const std::string text(90, 'x');
    for (int i = 0; i < 6000; ++i)
        want += "record " + std::to_string(i) + " " + text + "\n";
    check("lines under a timer's signal", written([&] {
        struct sigaction on = {};
        on.sa_handler = [](int) {};   // (no SA_RESTART)
        sigaction(SIGALRM, &on, nullptr);
        const itimerval every = {{0, 200}, {0, 200}};
        setitimer(ITIMER_REAL, &every, nullptr);
        for (int i = 0; i < 6000; ++i)
            print("record", Int(i), str(text));
        // (and one text that is larger than the buffer)
        write_text(Stream::out, want);
    }, true), want + want);
    check("what is left at exit()", written([] {
        std::atexit(late);   // (it runs after the outputs' own, which the first print() asks for: twice, so before it too)
        print("one");
        std::atexit(late);
        write_text(Stream::out, "two");
    }, false), "one\ntwolate\nlate\n");
    std::printf("output_signals: %d failures\n", failures);
    return failures == 0 ? 0 : 1;
}
#else
int main() { return 0; }
#endif
