// SPDX-License-Identifier: MIT
// What `snakehead build -X assert-ranges` puts where a relation between values removed a check (an index, a
// divisor, a shift's count, a pop()): a proof that is true is not noticed, and one that is wrong ends the
// program there with its line.
#include "snakehead/snakehead.hpp"
#include "snakehead/check.hpp"

#include <cstdio>

#if !defined(_WIN32) && !defined(__EMSCRIPTEN__)
#include <string>
#include <sys/wait.h>
#include <unistd.h>
#endif

using namespace snakehead;

namespace {

int failures = 0;

void expect(bool ok, const char* what)
{
    if (!ok) {
        std::printf("FAIL: %s\n", what);
        failures++;
    }
}

list<Int> three()
{
    list<Int> xs;
    for (int k = 1; k <= 3; ++k)
        xs.append(k);
    return xs;
}

#if !defined(_WIN32) && !defined(__EMSCRIPTEN__)
// Whether [f] ends its process with the message of a proof that does not hold, at line 7
template <class F>
bool stops(F f)
{
    int ends[2];
    if (pipe(ends) != 0)
        return false;
    std::fflush(stdout);
    const pid_t child = fork();
    if (child == 0) {
        dup2(ends[1], 2);
        close(ends[0]);
        f();
        _exit(0);
    }
    close(ends[1]);
    std::string text;
    char part[256];
    for (ssize_t n; (n = read(ends[0], part, sizeof part)) > 0;)
        text.append(part, static_cast<std::size_t>(n));
    close(ends[0]);
    int status = 0;
    waitpid(child, &status, 0);
    return !(WIFEXITED(status) && WEXITSTATUS(status) == 0)
        && text.find("a range the compiler proved does not hold (-X assert-ranges): line 7,") != std::string::npos;
}
#endif

}   // namespace

int main()
{
    list<Int> xs = three();
    expect(proven_at(xs, Int(2), 7) == Int(3), "an index inside");
    expect(proven_wrap(xs, Int(-3), 7) == Int(1), "an index from the end");
    proven_set(xs, Int(0), Int(5), 7);
    expect(xs[Int(0)] == Int(5), "a store inside");
    expect(proven_nonzero(Int(-1), 7) == Int(-1), "a divisor");
    expect(proven_count(Int(0), 7) == Int(0), "a shift's count");
    expect(proven_filled(xs, 7).pop() == Int(3), "a pop()");
    xs = three();
    const list<Int> none;
#if !defined(_WIN32) && !defined(__EMSCRIPTEN__)
    expect(stops([&] { (void)proven_at(xs, Int(3), 7); }), "an index past the end stops");
    expect(stops([&] { (void)proven_at(xs, Int(-1), 7); }), "a negative index said to be inside stops");
    expect(stops([&] { (void)proven_wrap(xs, Int(-4), 7); }), "an index before the start stops");
    expect(stops([&] { proven_set(xs, Int(3), Int(1), 7); }), "a store past the end stops");
    expect(stops([&] { (void)proven_nonzero(Int(0), 7); }), "a divisor of zero stops");
    expect(stops([&] { (void)proven_count(Int(-1), 7); }), "a negative count stops");
    expect(stops([&] { (void)proven_filled(none, 7); }), "a pop() of an empty list stops");
#endif
    std::printf("%s\n", failures ? "failed" : "ok");
    return failures ? 1 : 0;
}
