"""Comprehensions a built-in takes whole (docs/design/hir-opt.md, fuse): the same results, order of
effects and exceptions as with the list in between."""

import math
from collections.abc import Iterator
from dataclasses import dataclass

LOG: list[str] = []


def noted(x: int) -> int:
    LOG.append(f"e{x}")
    if x == 13:
        raise ValueError("thirteen")
    return x


def shown(what: str) -> None:
    print(what, " ".join(LOG))
    LOG.clear()


def ints(xs: list[int]) -> None:
    start = 100
    print(sum(x * x for x in xs), sum([x for x in xs if x % 2 == 0]), sum([x for x in xs], 7), sum((x for x in xs), start=start))
    print(len([x for x in xs]), len([x for x in xs if x > 3]), len([(x, y) for x in xs for y in range(x) if y != 2]))
    print(sorted(x * 7 % 5 for x in xs), sorted([x % 3 for x in xs], reverse=True), sorted([x for x in xs], key=lambda x: (x % 3, -x)))
    print(max([x % 4 for x in xs], default=-1), min((x % 4 for x in xs), default=start))
    if xs:
        print(min(x * 3 for x in xs), max([-x for x in xs]))


def big(n: int) -> None:
    print(sum([1 << (k * 20) for k in range(n)]), max([(1 << (k * 20)) % 1000003 for k in range(n)]))
    print(min([-(1 << (k * 20)) for k in range(n)]))


def kept(n: int) -> None:
    """Large results that outlive the local the comprehension gives (which the next round assigns)."""
    sums: list[int] = []
    last = 0
    for k in range(1, n):
        total = sum([(1 << 80) + x for x in range(k)])
        sums.append(total)
        most = max([(1 << 90) - x * k for x in range(k)])
        if k % 2 == 0:
            last = most
        sums.append(sum([(1 << 70) * x for x in range(k)], total) + 1)
    print(sums, last, sum([x // (1 << 60) for x in sums]) / 2, 1.5 + sum([x for x in range(n)]))


def floats(xs: list[float]) -> None:
    print(sum([x for x in xs], 0.0), sum((x * 0.1 for x in xs), 0.5), sum([x for x in xs], -0.0))
    if xs:
        print(min(x for x in xs), max([x for x in xs]))


def strs(xs: list[str]) -> None:
    print(min(x for x in xs), max([x.lower() for x in xs]), sorted([x.upper() for x in xs]))
    print(min([(len(x), x) for x in xs]), max((len(x), x) for x in xs))
    print(max([x + "!" for x in xs if x == "none"], default="nothing"))


def later() -> int:
    LOG.append("later")
    return 5


def effects() -> None:
    shown(str(sum([noted(x) for x in [3, 1, 2]])))
    shown(str(sum([noted(x) for x in [3, 1, 2]], later())))
    shown(str(len([noted(x) for x in [4, 5]])))
    shown(str(min(noted(x) for x in [3, 1, 2])))
    shown(str(max([noted(x) for x in [3, 1, 2]], default=later())))
    shown(str(sorted([noted(x) for x in [3, 1, 2]], reverse=later() > 9)))
    for which in range(5):
        xs = [1, 13, 2]
        try:
            if which == 0:
                print(sum([noted(x) for x in xs]))
            elif which == 1:
                print(len([noted(x) for x in xs]))
            elif which == 2:
                print(max([noted(x) for x in xs]))
            elif which == 3:
                print(sorted(noted(x) for x in xs))
            else:
                print(sum([float(noted(x)) for x in xs], 0.0))
        except ValueError as e:
            shown(str(e))


def empty(xs: list[int]) -> None:
    try:
        print(min([x for x in xs]))
    except ValueError as e:
        print(e)
    try:
        print(max(str(x) for x in xs))
    except ValueError as e:
        print(e)
    print(sum([x for x in xs]), sum([float(x) for x in xs], 1.5), len([x for x in xs]), sorted([x for x in xs]))


@dataclass
class Row:
    cells: list[int]

    def total(self) -> int:
        return sum(c for c in self.cells)

    def widest(self) -> int:
        return max([len(str(c)) for c in self.cells], default=0)


def nested(rows: list[Row]) -> None:
    print(sum([sum([c * 2 for c in r.cells]) for r in rows]), max(min(c for c in r.cells) for r in rows))
    print([sum([c for c in r.cells if c > k]) for r in rows for k in range(2)])
    print({len([c for c in r.cells if c > 1]): r.widest() for r in rows}, [r.total() for r in rows])
    if 0 < sum([c for r in rows for c in r.cells]) <= max([c for r in rows for c in r.cells]) * 9 and len([r for r in rows]) == 3:
        print("in a condition")


def running(xs: list[int]) -> Iterator[int]:
    for k in range(len(xs)):
        yield sum([x for x in xs[: k + 1]])
        yield max(x for x in xs[: k + 1])
    yield len([x for x in xs if x > 3]) if xs else 0


def shared(xs: list[int]) -> int:
    total = 1

    def add(x: int) -> int:
        nonlocal total
        total += x
        return total

    return sum([add(x) for x in xs], total)


def largest[T: (int, str)](xs: list[T]) -> T:
    return max([x for x in xs])


TOTAL = sum([x * x for x in range(10)])
WORDS = sorted([w.strip() for w in " b, a ,c".split(",")])


def named(xs: list[int]) -> None:
    """Assignment expressions: in the elements, and of the list itself."""
    y = -1
    print(len([(y := x) for x in xs]), y, sum([(y := x * 2) for x in xs], y), y)
    print(max([(y := -x) for x in xs]), y, sum([x for x in xs if (y := x) > 1]) + y)
    print(len(kept := [x + 1 for x in xs]), kept, sorted(kept2 := [-x for x in xs]), kept2, sum(kept3 := [x for x in xs]), kept3)


def main() -> None:
    print(TOTAL, WORDS)
    lists: list[list[int]] = [[5, 3, 8, 1, 3, 9, 2], [4], []]
    for xs in lists:
        ints(xs)
    big(9)
    kept(7)
    nan, inf = math.nan, math.inf
    fss: list[list[float]] = [[0.1] * 10, [1e100, 1.0, -1e100, 1.0], [0.0, -0.0], [-0.0, 0.0], [-0.0], [], [inf, 1.0], [inf, -inf], [1e308, 1e308, -1e308],
               [nan, 1.0, 2.0], [1.0, nan, 0.5, 2.0], [3.0, 1.0, nan]]
    for fs in fss:
        floats(fs)
    strs(["pear", "Fig", "apple", "Kiwi", "fig"])
    effects()
    empty([1][1:])
    nested([Row([1, 2, 3]), Row([10, 0]), Row([7, 7, 7, 7])])
    print(list(running([2, 9, 4])))
    print(shared([1, 2, 3]))
    print(largest([3, 9, 4]), largest(["a", "c", "b"]))
    named([3, 1, 2])
    LOG.clear()
    print(min([x for x in LOG]))  # the report of the exception is the call's line


if __name__ == "__main__":
    main()
