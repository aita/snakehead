# SPDX-License-Identifier: MIT
"""The host API console (console.hpp) under CPython: a frame passes at each wait, no button is
held, and the collector is CPython's own."""
import gc
import time

_frame = 0


def frame() -> int:
    return _frame


def wait_frame() -> None:
    global _frame
    _frame += 1


def buttons() -> int:
    return 0


def cycles() -> int:
    return time.perf_counter_ns() * 16777216 // 1_000_000_000


def collect() -> int:
    start = time.perf_counter_ns()
    gc.collect()
    return (time.perf_counter_ns() - start) // 1000


def collections() -> int:
    return sum(s["collections"] for s in gc.get_stats())


def longest_pause() -> int:
    return 0


def live_bytes() -> int:
    return 0


def free_bytes() -> int:
    return 0
