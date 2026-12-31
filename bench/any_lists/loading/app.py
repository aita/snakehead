# SPDX-License-Identifier: MIT
import importlib
import sys
import time


def main() -> None:
    sys.path.append(sys.argv[1])
    m = importlib.import_module(sys.argv[2])
    best = 1e9
    for _ in range(7):
        t0 = time.perf_counter()
        for _ in range(300):
            m.run_sum()
        best = min(best, time.perf_counter() - t0)
    print(f"{"sum":14} {best / 300000 * 1e9:8.3f}")
    best = 1e9
    for _ in range(7):
        t0 = time.perf_counter()
        for _ in range(300):
            m.run_sumf()
        best = min(best, time.perf_counter() - t0)
    print(f"{"sumf":14} {best / 300000 * 1e9:8.3f}")
    best = 1e9
    for _ in range(7):
        t0 = time.perf_counter()
        for _ in range(300):
            m.run_poly()
        best = min(best, time.perf_counter() - t0)
    print(f"{"poly":14} {best / 300000 * 1e9:8.3f}")
    best = 1e9
    for _ in range(7):
        t0 = time.perf_counter()
        for _ in range(300):
            m.run_dot()
        best = min(best, time.perf_counter() - t0)
    print(f"{"dot":14} {best / 300000 * 1e9:8.3f}")
    best = 1e9
    for _ in range(7):
        t0 = time.perf_counter()
        for _ in range(300):
            m.run_store()
        best = min(best, time.perf_counter() - t0)
    print(f"{"store":14} {best / 300000 * 1e9:8.3f}")
    best = 1e9
    for _ in range(7):
        t0 = time.perf_counter()
        for _ in range(300):
            m.run_grid()
        best = min(best, time.perf_counter() - t0)
    print(f"{"grid":14} {best / 300000 * 1e9:8.3f}")
    best = 1e9
    for _ in range(7):
        t0 = time.perf_counter()
        for _ in range(300):
            m.run_names()
        best = min(best, time.perf_counter() - t0)
    print(f"{"names":14} {best / 300000 * 1e9:8.3f}")
    best = 1e9
    for _ in range(7):
        t0 = time.perf_counter()
        for _ in range(300):
            m.run_dict()
        best = min(best, time.perf_counter() - t0)
    print(f"{"dict":14} {best / 300000 * 1e9:8.3f}")
    best = 1e9
    for _ in range(7):
        t0 = time.perf_counter()
        for _ in range(300):
            m.run_builtin()
        best = min(best, time.perf_counter() - t0)
    print(f"{"builtin":14} {best / 300000 * 1e9:8.3f}")
    best = 1e9
    for _ in range(7):
        t0 = time.perf_counter()
        for _ in range(300):
            m.run_fill()
        best = min(best, time.perf_counter() - t0)
    print(f"{"fill":14} {best / 300000 * 1e9:8.3f}")


main()
