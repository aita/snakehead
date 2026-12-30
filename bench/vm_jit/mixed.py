# SPDX-License-Identifier: MIT
"""Loops whose work is the runtime's or whose instructions have no fast path in the JIT's code: what
must not get slower by it. One part each: big ints, texts, small generators, comprehensions, dicts
walked, a context manager, a sort with a key, and texts in dynamic code."""
import sys
import time
from collections.abc import Iterator


def factorials(n: int) -> int:
    t = 0
    for i in range(n):
        a = 1
        for k in range(1, 40):
            a = a * k
        while a > 1000:
            a = a // 1000003
            t += a & 7
    return t


def fibonacci(n: int) -> int:
    a, b = 0, 1
    for _ in range(n):
        a, b = b, a + b
        if b > 1 << 400:
            b = b >> 380
    return a % 1000007


def texts(n: int) -> int:
    t = 0
    for i in range(n):
        s = f"{i}:{i * 2}"
        p = s.split(":")
        t += len(p[0].upper() + p[1]) + (1 if "9" in s else 0)
    return t


def pairs(k: int) -> Iterator[int]:
    yield k
    yield k + 1


def small_generators(n: int) -> int:
    t = 0
    for i in range(n):
        for x in pairs(i):
            t += x
    return t


def nested(n: int) -> Iterator[int]:
    for i in range(n):
        yield from pairs(i)


def comprehensions(n: int) -> int:
    t = 0
    for i in range(n // 10):
        t += sum(x * 2 for x in [i, i + 1, i + 2, i + 3]) + len([y for y in range(6) if y % 2 == 0])
    return t + sum(nested(n))


def walks(n: int) -> int:
    d = {str(i): i for i in range(100)}
    t = 0
    for _ in range(n // 100):
        for k, v in d.items():
            t += v + len(k)
        for k in d:
            t += d[k]
    return t


class Scope:
    def __init__(self) -> None:
        self.depth = 0

    def __enter__(self) -> "Scope":
        self.depth += 1
        return self

    def __exit__(self, *exc: object) -> None:
        self.depth -= 1


def scopes(n: int) -> int:
    s = Scope()
    t = 0
    for _ in range(n):
        with s as x:
            t += x.depth
    return t


def sorts(n: int) -> int:
    t = 0
    for i in range(n // 50):
        xs = [(k * 37 + i) % 101 for k in range(50)]
        xs.sort(key=lambda x: -x)
        t += xs[0] - xs[-1]
    return t


def untyped(n):
    t = 0
    names = ["a", "bb", "ccc"]
    out = {}
    for i in range(n):
        s = names[i % 3] + "x"
        out[s] = out.get(s, 0) + 1
        t = t + len(s.upper())
    return t + sum(out.values())


def timed(name: str, t0: float) -> None:
    print(f"part {name}: {time.perf_counter() - t0:.4f} s", file=sys.stderr)


def main() -> None:
    k = int(sys.argv[1]) if len(sys.argv) > 1 else 1
    t = time.perf_counter()
    print(factorials(2000 * k))
    timed("factorials", t)
    t = time.perf_counter()
    print(fibonacci(100000 * k))
    timed("fibonacci", t)
    t = time.perf_counter()
    print(texts(30000 * k))
    timed("texts", t)
    t = time.perf_counter()
    print(small_generators(50000 * k))
    timed("small_generators", t)
    t = time.perf_counter()
    print(comprehensions(50000 * k))
    timed("comprehensions", t)
    t = time.perf_counter()
    print(walks(200000 * k))
    timed("walks", t)
    t = time.perf_counter()
    print(scopes(100000 * k))
    timed("scopes", t)
    t = time.perf_counter()
    print(sorts(50000 * k))
    timed("sorts", t)
    t = time.perf_counter()
    print(untyped(50000 * k))
    timed("untyped", t)


if __name__ == "__main__":
    main()
