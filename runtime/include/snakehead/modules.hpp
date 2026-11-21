// The standard library allowlist, step 0 part: random (CPython's MT19937, so a
// seeded program draws the same numbers), time.perf_counter, sys.argv.
#pragma once

#include <cstdint>

#include "list.hpp"
#include "str.hpp"

SNAKEHEAD_EXPORT namespace snakehead::random {

void seed(Int n);   // random.seed(n) for an int n
double random();             // random.random()

}  // namespace snakehead::random

SNAKEHEAD_EXPORT namespace snakehead::time {

double perf_counter();

}  // namespace snakehead::time

SNAKEHEAD_EXPORT namespace snakehead::sys {

extern snakehead::list<snakehead::str> argv;

}  // namespace snakehead::sys

SNAKEHEAD_EXPORT namespace snakehead {

// int(s) for a decimal string (ValueError is not needed by the step 0 corpus).
Int parse_int(const str& s);

}  // namespace snakehead
