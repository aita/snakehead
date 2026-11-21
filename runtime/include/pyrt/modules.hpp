// The standard library allowlist, step 0 part: random (CPython's MT19937, so a
// seeded program draws the same numbers), time.perf_counter, sys.argv.
#pragma once

#include <cstdint>

#include "list.hpp"
#include "str.hpp"

namespace py::random {

void seed(std::int64_t n);   // random.seed(n) for an int n
double random();             // random.random()

}  // namespace py::random

namespace py::time {

double perf_counter();

}  // namespace py::time

namespace py::sys {

extern py::list<py::str> argv;

}  // namespace py::sys

namespace py {

// int(s) for a decimal string (ValueError is not needed by the step 0 corpus).
std::int64_t parse_int(const str& s);

}  // namespace py
