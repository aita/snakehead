# SPDX-License-Identifier: MIT
# [x] * n of an element that n cannot change is made at once: its length, its errors and its element are CPython's
class Counter:
    def __init__(self) -> None:
        self.n = 0

    def next(self) -> int:
        self.n += 1
        return self.n


def rows(c: Counter, k: int) -> list[int]:
    x = 5
    out = [x] * c.next()
    x = 7
    out += [x] * k
    return out


def shared(c: Counter) -> None:
    xs = [c] * 3
    xs[0].n += 10
    print([y.n for y in xs], xs[0] is xs[2])
    names = ["a"] * c.next()
    print(len(names), names[0], names[-1])


def moved(c: Counter) -> None:
    v = 1

    def change() -> int:
        nonlocal v
        v += 100
        return 2

    print([v] * change(), v)
    print(change() * [v], v)
    s = "a"

    def longer() -> int:
        nonlocal s
        s += "b"
        return 2

    print(longer() * s, s * longer(), s)


def large(n: int) -> None:
    try:
        print(len([0] * n))
    except (MemoryError, OverflowError) as e:
        print(type(e).__name__, e)


def main() -> None:
    c = Counter()
    print(rows(c, 2), rows(c, -3), rows(c, 0))
    shared(c)
    moved(c)
    flags: list[bool] = [True] * 4
    halves: list[float] = [0.5] * 3
    none: int | None = None
    empty = [none] * 3
    empty[1] = 4
    print(flags, halves, empty, [1.0] * 1)
    grid = [[0] * 3 for _ in range(2)]
    grid[1][2] = 8
    print(grid)
    big = [2**70] * 2
    print(big)
    for n in (0, -1, 2**61, 2**63 + c.next()):
        large(n)


main()
