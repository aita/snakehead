# SPDX-License-Identifier: MIT
"""Times one operation of a module: nanoseconds per operation, the best of several runs."""
import time
from collections.abc import Callable

RUNS = 7
SECONDS = 0.025


def run(name: str, body: Callable[[int], int], ops: int = 1) -> None:
    """Print `name`, the nanoseconds of one of the `ops` operations of a step of body(steps), and
    what a run of 3 steps answers, which is the same in every implementation."""
    check = body(3)
    n = 1
    while True:
        start = time.perf_counter()
        body(n)
        spent = time.perf_counter() - start
        if spent >= SECONDS:
            break
        n = n * 2 if spent < SECONDS / 8 else int(n * SECONDS / spent * 1.2) + 1
    best = spent
    for _ in range(RUNS):
        start = time.perf_counter()
        body(n)
        spent = time.perf_counter() - start
        if spent < best:
            best = spent
    print(f"{name}\t{best / n / ops * 1e9:.2f}\t{check}")
