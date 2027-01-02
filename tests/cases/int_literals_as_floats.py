# SPDX-License-Identifier: MIT
"""Int literals of names without hints, which are floats where a use of the name asks for floats (docs/types.md, "An int literal"). Each is
written with a format or beside a float, as CPython keeps the int, which prints without a point."""
from collections.abc import Callable, Iterable


class Row:
    def __init__(self, cells: list[float]) -> None:
        self.cells = cells


def mean(xs: list[float]) -> float:
    return sum(xs, 0.0) / len(xs)


def largest(xs: Iterable[float]) -> float:
    return max(xs)


def corner(grid: list[list[float]]) -> float:
    return grid[0][0]


def first(d: dict[str, float]) -> float:
    return d["a"]


def size(xs: list[float] | None) -> int:
    return 0 if xs is None else len(xs)


def lists() -> None:
    ys = []
    ys.append(0)
    ys.append(3)
    print(f"{mean(ys):.2f}")
    zs = [0, -1, 2 * 3, 7 // 2]
    print(f"{mean(zs):.2f} {size(zs)}")
    zs[0] = 0.5
    zs.append(1)
    print([f"{z:.1f}" for z in zs])
    both = [1, 2]
    both.extend([0.5])
    both += [1]
    both.insert(0, 4)
    print([f"{z:.1f}" for z in both], f"{largest(both[:]):.1f}")


def sums() -> None:
    total = 0
    for x in [1.5, 2.5]:
        total += x
    again = 0
    for x in [1.5, 2.5]:
        again = again + x
    print(total, again)
    a, b = 0, [0]
    a += 1.5
    b[0] = 0.25
    print(a, b)
    c = d = 0
    c += 0.5
    print(c, d)
    i = 0
    while i < 2:
        i += 0.75
    print(i)


def others() -> None:
    d = {"a": 0}
    d["b"] = 1.5
    e = {}
    e["a"] = 7
    print(f"{first(d):.1f} {first(e):.1f} {d['b']}")
    s = {1, 2}
    s.add(2.5)
    print([f"{x:.1f}" for x in sorted(s)])
    pairs = [(0, 1)]
    pairs.append((1.5, 2.5))
    print([f"{x + y:.1f}" for x, y in pairs])
    grid = [[0] * 2 for _ in range(2)]
    grid[1][0] = 1.5
    print(f"{corner(grid):.1f} {grid[1][0]}")
    rows = []
    for k in range(2):
        row = []
        for _ in range(k + 1):
            row.append(0)
        rows.append(row)
    print(f"{corner(rows):.1f} {len(rows[1])}")


def scopes(flag: bool) -> float:
    total = 0

    def add(x: float) -> None:
        nonlocal total
        total += x

    add(1.5)
    near = [3, 4]
    read: Callable[[], float] = lambda: largest(near)
    picked = [5] if flag else [6, 7]
    return total + read() + mean(picked)


def given() -> list[float]:
    kept = [0, 1]
    return kept


# An int that no use makes a float stays one
def ints() -> None:
    n = 0
    print(n // 2, n, [0, 1], {"a": 0})


weights = [0, 1]
weights.extend([0.5])
count = 0


def bump() -> None:
    global count
    count += 0.5


lists()
sums()
others()
print(scopes(True), scopes(False), f"{mean(given()):.1f}")
ints()
bump()
print(f"{mean(weights):.1f}", count)
cells = [1, 2]
print(f"{Row(cells).cells[1]:.1f}")


# Functions without hints, which an inference run checks where the top calls them
moved = 0
kept = [0]


def move():
    global moved
    moved += 0.5

    def more():
        global moved
        moved += 0.25

    more()


def keep(x):
    kept.append(x)
    return len(kept)


move()
print(moved, keep(1.5), f"{kept[0]:.1f}")
