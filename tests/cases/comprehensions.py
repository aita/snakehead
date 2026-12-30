"""Comprehensions where any expression may appear, generator expressions passed to sum, min,
max, any, all, sorted, list, set and str.join, dict and set comprehensions; any() and all()
stop at their answer, as CPython does."""
from collections.abc import Callable, Iterator
from dataclasses import dataclass


class Bad(Exception):
    pass


@dataclass
class P:
    x: int


def noisy(x: int) -> int:
    print("noisy", x)
    return x


def check(x: int) -> int:
    if x > 4:
        raise Bad()
    return x


def gen(xs: list[int]) -> Iterator[int]:
    for x in xs:
        yield sum(y for y in xs if y < x)
        yield len([P(y) for y in xs])


class Box:
    def __init__(self, xs: list[int]) -> None:
        self.xs = xs

    def big(self) -> list[int]:
        return [x for x in self.xs if x > len(self.xs)]

    def count(self, n: int) -> int:
        return len([x for x in self.xs if x > n]) + sum(1 for x in self.xs if x < n)


def main() -> None:
    xs = [3, 1, 4, 1, 5, 9, 2, 6]
    print(len([x for x in xs if x > 2]), [x * 2 for x in xs][1:3])
    print(sum(x * x for x in xs), max(x % 5 for x in xs), min(-x for x in xs))
    print(sorted(x % 4 for x in xs), sorted({x % 3 for x in xs}))
    print(any(x > 8 for x in xs), all(x > 0 for x in xs), any(x > 100 for x in xs), all(x > 1 for x in xs))
    print(any(noisy(x) > 3 for x in xs))
    print(all(noisy(x) < 4 for x in xs))
    print(all([1, 2, 0]), any(["", "a"]))
    print(any(x == y for x in xs for y in [5, 9] if noisy(x) > 0))
    print("-".join(str(x) for x in xs), list(x + 1 for x in xs), list(xs))
    d = {k: [v for v in range(k)] for k in range(4)}
    print(d, {k: len(v) for k, v in d.items()})
    n = 0
    while sum(1 for x in xs if x > n) > 3:
        n += 1
    print(n)
    ys = [x for x in xs] if n > 2 else [noisy(x) for x in xs]
    print(ys, noisy(1) + len([noisy(x) for x in [7, 8]]))
    s = set(x * x for x in xs)
    print(sorted(s), xs[0] > 1 and any(x > 5 for x in xs))
    total = 0
    for row in [[c * r for c in range(3)] for r in range(3)]:
        total += sum(v for v in row if v % 2 == 0)
    print(total)
    ws = [3, 1, 4, 1, 5]
    try:
        print(len([check(x) for x in ws]))
    except Bad:
        print("bad")
    try:
        print(any(check(x) > 3 for x in ws))
    except Bad:
        print("bad2")
    f: Callable[[int], list[int]] = lambda n: [x for x in ws if x > n]
    print(f(2), [g for g in gen(ws)])
    b = Box(ws)
    print(b.big(), b.count(2), [p.x for p in [P(x) for x in ws]])
    print([[y for y in range(x)] for x in range(3)], sum(sum(r) for r in [[1, 2], [3]]))
    print(list([gen(w) for w in [ws]][0]), sorted([gen(w) for w in [ws]][0]))


if __name__ == "__main__":
    main()
