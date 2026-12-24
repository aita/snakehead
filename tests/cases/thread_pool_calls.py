# SPDX-License-Identifier: MIT
"""What a thread pool is given: functions, methods and lambdas, with up to six arguments; map() of several iterables; jobs that
submit jobs; the package read as a module; executors that nobody shuts down, whose calls end before the program does."""
from __future__ import annotations

import concurrent.futures as cf
import time
from concurrent.futures import Future, ThreadPoolExecutor

table: dict[int, str] = {}


def note(s: str, k: int) -> None:
    table[k] = s


def six(a: int, b: str, c: float, d: bool, e: tuple[int, int], f: int | None) -> str:
    return f"{a} {b} {c} {d} {e} {f}"


def nap(n: int) -> int:
    time.sleep(0.01 * n)
    return n


def item(n: int) -> int:
    return [1, 2][n]


def deep(ex: ThreadPoolExecutor, n: int) -> int:
    return 0 if n == 0 else 1 + ex.submit(deep, ex, n - 1).result()


class Pooled:
    def __init__(self, k: int) -> None:
        self.k = k
        self.pool = ThreadPoolExecutor(max_workers=2, thread_name_prefix="own")

    def times(self, s: str) -> str:
        return s * self.k

    def run(self) -> list[str]:
        out = [f.result() for f in [self.pool.submit(self.times, c) for c in "abc"]]
        self.pool.shutdown(wait=True, cancel_futures=True)
        return out


def main() -> None:
    with ThreadPoolExecutor(max_workers=8) as ex:
        nothing: Future[None] = ex.submit(note, "a", 1)
        nothing.result()
        print(nothing.done(), nothing.exception(), table)
        print(ex.submit(six, 1, "b", 2.5, True, (3, 4), None).result(), ex.submit(lambda: len(table)).result())
        print(list(ex.map(nap, [3, 1, 2])), list(ex.map(lambda a, b: a * b, [2, 3], [4, 5])), deep(ex, 5))
        for _ in ex.map(note, ["x", "y"], range(5, 9)):
            pass
        print(sorted(table.items()))
        results = ex.map(item, [0, 1, 2, 0])
        try:
            for x in results:
                print(x)
        except IndexError as e:
            print("IndexError:", e)
        by = {ex.submit(nap, n): n for n in range(4)}
        print(sum(f.result() * by[f] for f in cf.as_completed(by)))
        pending = set(by)
        seen: list[int] = []
        while pending:
            done, pending = cf.wait(pending, return_when=cf.FIRST_COMPLETED)
            for f in done:
                seen.append(f.result())
        both = cf.wait(by)
        print(sorted(seen), len(both.done), len(both.not_done), len(both[0]))
        try:
            ex.submit(nap, 20).result(timeout=0.001)
        except cf.TimeoutError as e:
            print(type(e).__name__)
    try:
        ex.submit(nap, 1)
    except RuntimeError as e:
        print(e)
    print(Pooled(2).run())
    left = ThreadPoolExecutor(1)
    for i in range(3):
        left.submit(note, "left", i).add_done_callback(lambda f: print("left", f.done()))


if __name__ == "__main__":
    main()
