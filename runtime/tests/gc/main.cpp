// SPDX-License-Identifier: MIT
/*
 * Runs the collector's C++ tests: all of them, or those named as arguments. Prints a
 * line per test and exits with 1 if any check failed. A test whose name starts
 * with "selfcheck_" runs only when named (it checks that the runner fails).
 */
#include "check.hpp"

#include <cstdio>
#include <cstring>

namespace check {

namespace {
int failures_in_test = 0;
}

std::vector<Test> &tests() noexcept
{
    static std::vector<Test> all;
    return all;
}

void fail(const char *file, int line, const char *what) noexcept
{
    ++failures_in_test;
    std::printf("  %s:%d: CHECK(%s) failed\n", file, line, what);
}

void fail_eq(const char *file, int line, const char *what, long long a, long long b) noexcept
{
    ++failures_in_test;
    std::printf("  %s:%d: CHECK_EQ(%s) failed: %lld != %lld\n", file, line, what, a, b);
}

}  // namespace check

int main(int argc, char **argv)
{
    int failed = 0, ran = 0;
    for (const check::Test &t : check::tests()) {
        if (argc == 1 && std::strncmp(t.name, "selfcheck_", 10) == 0)
            continue;
        if (argc > 1) {
            bool named = false;
            for (int i = 1; i < argc; ++i)
                named = named || std::strcmp(argv[i], t.name) == 0;
            if (!named)
                continue;
        }
        check::failures_in_test = 0;
        t.fn();
        ++ran;
        std::printf("%s %s\n", check::failures_in_test ? "FAIL" : "ok  ", t.name);
        std::fflush(stdout);
        if (check::failures_in_test)
            ++failed;
    }
    std::printf("%d tests, %d failed\n", ran, failed);
    return failed || ran == 0 ? 1 : 0;
}
