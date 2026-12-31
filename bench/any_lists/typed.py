# SPDX-License-Identifier: MIT
import time


def sum_for_i(xs: list[int]):
    t = 0
    for x in xs:
        t += x
    return t


def sum_index_i(xs: list[int]):
    t = 0
    for i in range(len(xs)):
        t += xs[i]
    return t


def poly_i(xs: list[int]):
    t = 0
    for x in xs:
        t += (x * x + 3 * x) % 7
    return t


def dot_i(xs: list[int], ys: list[int]):
    t = 0
    for i in range(len(xs)):
        t += xs[i] * ys[i]
    return t


def count_less_i(xs: list[int], k: int):
    n = 0
    for x in xs:
        if x < k:
            n += 1
    return n


def store_i(xs: list[int]):
    for i in range(len(xs)):
        xs[i] = xs[i] + 1


def prefix_i(xs: list[int]):
    for i in range(1, len(xs)):
        xs[i] = (xs[i] + xs[i - 1]) % 1000


def fill_i(n: int):
    xs: list[int] = []
    for i in range(n):
        xs.append(i)
    return xs


def dict_sum_i(d: dict[str, int]):
    t = 0
    for k in d:
        t += d[k]
    return t


def dict_add_i(d: dict[str, int], ks: list[str]):
    for k in ks:
        d[k] = d[k] + 1


def sum_for_f(xs: list[float]):
    t = 0.0
    for x in xs:
        t += x
    return t


def sum_index_f(xs: list[float]):
    t = 0.0
    for i in range(len(xs)):
        t += xs[i]
    return t


def poly_f(xs: list[float]):
    t = 0.0
    for x in xs:
        t += (x * x + 3 * x) % 7
    return t


def dot_f(xs: list[float], ys: list[float]):
    t = 0.0
    for i in range(len(xs)):
        t += xs[i] * ys[i]
    return t


def biggest_f(xs: list[float]):
    m = xs[0]
    for x in xs:
        if x > m:
            m = x
    return m


def same_s(xs: list[str], s: str):
    n = 0
    for x in xs:
        if x == s:
            n += 1
    return n



def main() -> None:
    n = 1000
    r = 2000
    ints: list[int] = [i % 97 for i in range(n)]
    fl: list[float] = [i * 0.5 for i in range(n)]
    st: list[str] = ["ab" + str(i % 10) for i in range(n)]
    d: dict[str, int] = {"k" + str(i): i for i in range(n)}
    ks = ["k" + str(i) for i in range(n)]
    keep = 0
    keepf = 0.0
    best = 1e9
    for _ in range(5):
        t0 = time.perf_counter()
        for _ in range(r):
            keep += sum_for_i(ints)
        best = min(best, time.perf_counter() - t0)
    print(f"{"sum_for i":14} {best / (r) / n * 1e9:8.3f}")
    best = 1e9
    for _ in range(5):
        t0 = time.perf_counter()
        for _ in range(r):
            keepf += sum_for_f(fl)
        best = min(best, time.perf_counter() - t0)
    print(f"{"sum_for f":14} {best / (r) / n * 1e9:8.3f}")
    best = 1e9
    for _ in range(5):
        t0 = time.perf_counter()
        for _ in range(r):
            keep += sum_index_i(ints)
        best = min(best, time.perf_counter() - t0)
    print(f"{"sum_index i":14} {best / (r) / n * 1e9:8.3f}")
    best = 1e9
    for _ in range(5):
        t0 = time.perf_counter()
        for _ in range(r):
            keepf += sum_index_f(fl)
        best = min(best, time.perf_counter() - t0)
    print(f"{"sum_index f":14} {best / (r) / n * 1e9:8.3f}")
    best = 1e9
    for _ in range(5):
        t0 = time.perf_counter()
        for _ in range(r):
            keep += poly_i(ints)
        best = min(best, time.perf_counter() - t0)
    print(f"{"poly i":14} {best / (r) / n * 1e9:8.3f}")
    best = 1e9
    for _ in range(5):
        t0 = time.perf_counter()
        for _ in range(r):
            keepf += poly_f(fl)
        best = min(best, time.perf_counter() - t0)
    print(f"{"poly f":14} {best / (r) / n * 1e9:8.3f}")
    best = 1e9
    for _ in range(5):
        t0 = time.perf_counter()
        for _ in range(r):
            keep += dot_i(ints, ints)
        best = min(best, time.perf_counter() - t0)
    print(f"{"dot i":14} {best / (r) / n * 1e9:8.3f}")
    best = 1e9
    for _ in range(5):
        t0 = time.perf_counter()
        for _ in range(r):
            keepf += dot_f(fl, fl)
        best = min(best, time.perf_counter() - t0)
    print(f"{"dot f":14} {best / (r) / n * 1e9:8.3f}")
    best = 1e9
    for _ in range(5):
        t0 = time.perf_counter()
        for _ in range(r):
            keep += count_less_i(ints, 50)
        best = min(best, time.perf_counter() - t0)
    print(f"{"count_less i":14} {best / (r) / n * 1e9:8.3f}")
    best = 1e9
    for _ in range(5):
        t0 = time.perf_counter()
        for _ in range(r):
            keepf += biggest_f(fl)
        best = min(best, time.perf_counter() - t0)
    print(f"{"biggest f":14} {best / (r) / n * 1e9:8.3f}")
    best = 1e9
    for _ in range(5):
        t0 = time.perf_counter()
        for _ in range(r):
            store_i(ints)
        best = min(best, time.perf_counter() - t0)
    print(f"{"store i":14} {best / (r) / n * 1e9:8.3f}")
    best = 1e9
    for _ in range(5):
        t0 = time.perf_counter()
        for _ in range(r):
            prefix_i(ints)
        best = min(best, time.perf_counter() - t0)
    print(f"{"prefix i":14} {best / (r) / n * 1e9:8.3f}")
    best = 1e9
    for _ in range(5):
        t0 = time.perf_counter()
        for _ in range(r):
            keep += len(fill_i(n))
        best = min(best, time.perf_counter() - t0)
    print(f"{"fill i":14} {best / (r) / n * 1e9:8.3f}")
    best = 1e9
    for _ in range(5):
        t0 = time.perf_counter()
        for _ in range(r):
            keep += same_s(st, "ab3")
        best = min(best, time.perf_counter() - t0)
    print(f"{"same s":14} {best / (r) / n * 1e9:8.3f}")
    best = 1e9
    for _ in range(5):
        t0 = time.perf_counter()
        for _ in range(r):
            keep += sum(ints)
        best = min(best, time.perf_counter() - t0)
    print(f"{"sum() i":14} {best / (r) / n * 1e9:8.3f}")
    best = 1e9
    for _ in range(5):
        t0 = time.perf_counter()
        for _ in range(r):
            keepf += sum(fl, 0.0)
        best = min(best, time.perf_counter() - t0)
    print(f"{"sum() f":14} {best / (r) / n * 1e9:8.3f}")
    best = 1e9
    for _ in range(5):
        t0 = time.perf_counter()
        for _ in range(r):
            keep += max(ints)
        best = min(best, time.perf_counter() - t0)
    print(f"{"max() i":14} {best / (r) / n * 1e9:8.3f}")
    best = 1e9
    for _ in range(5):
        t0 = time.perf_counter()
        for _ in range(r // 10):
            keep += dict_sum_i(d)
        best = min(best, time.perf_counter() - t0)
    print(f"{"dict_sum":14} {best / (r // 10) / n * 1e9:8.3f}")
    best = 1e9
    for _ in range(5):
        t0 = time.perf_counter()
        for _ in range(r // 10):
            dict_add_i(d, ks)
        best = min(best, time.perf_counter() - t0)
    print(f"{"dict_add":14} {best / (r // 10) / n * 1e9:8.3f}")
    print(keep, keepf)


main()
