# SPDX-License-Identifier: MIT
"""What an operation costs on a console (docs/design/consoles.md): nanoseconds by its clock, each
loop's own cost taken off. Its output differs from run to run: it is for reading, not comparing."""
import time
from typing import Final


class Point:
    def __init__(self, x: int, y: int) -> None:
        self.x = x
        self.y = y

    def step(self, n: int) -> int:
        self.x += n
        return self.x


N: Final = 2000


def report(name: str, start: int, end: int, base: int, times: int = N) -> None:
    print(f"{name}: {(end - start - base) // times} ns")


def add(a: int, b: int) -> int:
    return a + b


def main() -> None:
    clock = time.perf_counter_ns
    values = [(i * 7919) % 1000 for i in range(64)]
    table = {i: i * i for i in range(64)}
    names = {f"key{i}": i for i in range(64)}
    keys = list(names)

    t0 = clock()
    n = 0
    for i in range(N):
        n ^= i
    base = clock() - t0
    print(f"loop with an int xor: {base // N} ns")

    t0 = clock()
    for i in range(N):
        n ^= values[i & 63]
    report("list[int] read", t0, clock(), base)
    t0 = clock()
    for i in range(N):
        values[i & 63] = i
        n ^= i
    report("list[int] write", t0, clock(), base)
    t0 = clock()
    for i in range(N):
        n ^= values[i & 63] * values[(i + 1) & 63]
    report("two reads and an int multiply", t0, clock(), base)
    t0 = clock()
    for i in range(N):
        n ^= values[i & 63] // 7 & 1023
    report("list[int] read, // 7", t0, clock(), base)
    t0 = clock()
    for i in range(N):
        n ^= add(i, 5)
    report("function call, int add", t0, clock(), base)
    p = Point(1, 2)
    t0 = clock()
    for i in range(N):
        n ^= p.step(1)
    report("method call, attribute += int", t0, clock(), base)
    t0 = clock()
    for i in range(N):
        p = Point(i, 1)
        n ^= p.x
    report("object of two fields made", t0, clock(), base)
    t0 = clock()
    for i in range(N):
        n ^= table[i & 63]
    report("dict[int, int] read", t0, clock(), base)
    t0 = clock()
    for i in range(N):
        n ^= names[keys[i & 63]]
    report("dict[str, int] read", t0, clock(), base)
    out: list[int] = []
    t0 = clock()
    for i in range(N):
        out.append(i)
        n ^= i
    report("list.append", t0, clock(), base)
    f = 1.5
    t0 = clock()
    for i in range(N):
        f = f + 0.25
        n ^= i
    report("float add", t0, clock(), base)
    t0 = clock()
    for i in range(N):
        f = f * 1.0001
        n ^= i
    report("float multiply", t0, clock(), base)
    t0 = clock()
    for i in range(N):
        f = f / 1.0001
        n ^= i
    report("float divide", t0, clock(), base)
    t0 = clock()
    for i in range(100):
        n ^= len(str(i * 1000003))
    report("str(int)", t0, clock(), 0, 100)
    t0 = clock()
    for i in range(100):
        n ^= len(f"{i}: {i * 17}")
    report("f-string of two ints", t0, clock(), 0, 100)
    print(n != 0, f > 0.0, len(out))


if __name__ == "__main__":
    main()
