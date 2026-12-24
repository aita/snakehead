# SPDX-License-Identifier: MIT
"""x op= o where only o's class has the method, the reflected one: x = x op o, as CPython runs it."""

from collections.abc import Iterator


class More:
    def __init__(self, n: int) -> None:
        self.n = n

    def __radd__(self, o: int) -> int:
        return o + self.n

    def __rmul__(self, o: str) -> str:
        return o * self.n


class Tail:
    # (mypy takes a list's += of one for what it iterates; CPython asks __radd__ first)
    def __init__(self, items: list[int]) -> None:
        self.items = items

    def __radd__(self, o: list[int]) -> list[int]:
        return o + self.items

    def __iter__(self) -> Iterator[int]:
        yield -1


class Many:
    def __iter__(self) -> Iterator[int]:
        yield 8


class Plain:
    def __init__(self, n: int) -> None:
        self.n = n


class Adds:
    def __radd__(self, o: Plain) -> Plain:
        return Plain(o.n + 100)


class Holder:
    def __init__(self) -> None:
        self.n = 1
        self.xs = [1, 2]
        self.p = Plain(1)


def noisy(name: str, h: Holder) -> Holder:
    print(name)
    return h


k = 1
k += More(4)
print(k)


def main() -> None:
    s = "ab"
    s *= More(3)
    print(s)
    h = Holder()
    noisy("h", h).n += More(5)
    noisy("xs", h).xs[len(h.xs) - 1] += More(6)
    kept = h.xs
    h.xs += Tail([7])
    print(h.n, h.xs, kept)
    ys = [1]
    zs = ys
    ys += Tail([2, 3])
    print(ys, zs)
    p = Plain(1)
    p += Adds()
    h.p += Adds()
    print(p.n, h.p.n)
    grid = {"a": [1], "b": [2]}
    grid["a"] += Tail([9])
    print(grid)
    for i in range(2):
        ys += Tail([i])
    ys += [5]
    ys += list(Many())
    print(ys)


main()
