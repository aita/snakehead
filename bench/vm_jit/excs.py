# SPDX-License-Identifier: MIT
"""Exceptions raised and caught, one way a part: by the runtime and by `raise`, in the frame that
catches them and below it, a class of the program's own, passing a finally, and in dynamic code."""
import sys
import time


class Refused(Exception):
    def __init__(self, code: int) -> None:
        super().__init__("refused")
        self.code = code


def item(n: int) -> int:
    t = 0
    xs = [1, 2, 3]
    for i in range(n):
        try:
            t += xs[i % 6]
        except IndexError:
            t -= 1
    return t


def key(n: int) -> int:
    t = 0
    d = {1: 2, 3: 4}
    for i in range(n):
        try:
            t += d[i & 3]
        except KeyError:
            t -= 1
    return t


def here(n: int) -> int:
    t = 0
    for i in range(n):
        try:
            if i % 2 == 0:
                raise ValueError("even")
            t += 1
        except ValueError:
            t += 2
    return t


def fail(i: int, depth: int) -> int:
    if depth > 0:
        return fail(i, depth - 1) + 1
    if i % 2 == 0:
        raise ValueError("even")
    return i


def called(n: int) -> int:
    t = 0
    for i in range(n):
        try:
            t += fail(i, 0)
        except ValueError:
            t += 2
    return t


def deep(n: int) -> int:
    t = 0
    for i in range(n):
        try:
            t += fail(i, 10)
        except ValueError:
            t += 2
    return t


def refuse(i: int) -> int:
    if i % 2 == 0:
        raise Refused(i)
    return i


def own(n: int) -> int:
    t = 0
    for i in range(n):
        try:
            t += refuse(i)
        except Refused as e:
            t += e.code
    return t


def through(i: int) -> int:
    try:
        return refuse(i)
    finally:
        i += 1


def cleanup(n: int) -> int:
    t = 0
    for i in range(n):
        try:
            t += through(i)
        except Refused as e:
            t += e.code
    return t


def untyped(n):
    t = 0
    xs = [1, 2, 3]
    for i in range(n):
        try:
            t += xs[i % 6]
        except IndexError:
            t -= 1
    return t


def timed(name: str, t0: float) -> None:
    print(f"part {name}: {time.perf_counter() - t0:.4f} s", file=sys.stderr)


def main() -> None:
    n = 100000 * (int(sys.argv[1]) if len(sys.argv) > 1 else 1)
    only = sys.argv[2] if len(sys.argv) > 2 else ""
    if only in ("", "item"):
        t = time.perf_counter()
        print(item(n))
        timed("item", t)
    if only in ("", "key"):
        t = time.perf_counter()
        print(key(n))
        timed("key", t)
    if only in ("", "here"):
        t = time.perf_counter()
        print(here(n))
        timed("here", t)
    if only in ("", "called"):
        t = time.perf_counter()
        print(called(n))
        timed("called", t)
    if only in ("", "deep"):
        t = time.perf_counter()
        print(deep(n))
        timed("deep", t)
    if only in ("", "own"):
        t = time.perf_counter()
        print(own(n))
        timed("own", t)
    if only in ("", "cleanup"):
        t = time.perf_counter()
        print(cleanup(n))
        timed("cleanup", t)
    if only in ("", "untyped"):
        t = time.perf_counter()
        print(untyped(n))
        timed("untyped", t)


if __name__ == "__main__":
    main()
