// SPDX-License-Identifier: MIT
// min(xs, key=) and max(xs, key=) (list.hpp) where the key stores another list in the place xs was read from: they go on
// over the one they began with, as CPython does. Built and run by tests/runtime_test.py; exits 0 when every check holds.
#include "snakehead/snakehead.hpp"

#include <cstdint>
#include <cstdio>

using namespace snakehead;

namespace {

int failures = 0;
void expect(bool ok, const char* what)
{
    if (!ok) {
        std::fprintf(stderr, "FAIL: %s\n", what);
        ++failures;
    }
}

list<std::int64_t> held;   // (the place: a field of the program's, or a variable of its module)

std::int64_t up(std::int64_t x)
{
    held = list<std::int64_t>{};
    return x;
}

std::int64_t down(std::int64_t x) { return -up(x); }

void fill() { held = list<std::int64_t>{1, 5, 9, 4}; }

}  // namespace

int main()
{
    fill();
    expect(list_max_by(held, &up) == 9, "max(key=)");
    fill();
    expect(list_min_by(held, &down) == 9, "min(key=)");
    fill();
    expect(list_max_by(held, &up, 77) == 9, "max(key=, default=)");
    fill();
    expect(list_min_by(held, &down, 77) == 9, "min(key=, default=)");
    return failures == 0 ? 0 : 1;
}
