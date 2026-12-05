"""time from snakehead's standard modules (stdlib/time.py, the runtime's clocks), against CPython's:
what does not depend on when it runs."""

import time
from time import monotonic, perf_counter, sleep


def main() -> None:
    a = perf_counter()
    b = time.perf_counter_ns()
    m = monotonic()
    n = time.monotonic_ns()
    sleep(0.02)
    time.sleep(0)
    print(perf_counter() - a >= 0.015, time.perf_counter_ns() - b >= 15_000_000)
    print(monotonic() - m >= 0.015, time.monotonic_ns() >= n, monotonic() >= m)
    t = time.time()
    ns = time.time_ns()
    print(t > 1.7e9, ns > 1_700_000_000 * 1_000_000_000, abs(ns / 1e9 - t) < 60.0)
    clock = time.perf_counter
    print(clock() >= a)


if __name__ == "__main__":
    main()
