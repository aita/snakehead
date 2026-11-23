"""Dicts and sets with float keys (-0.0 and 0.0 are one key) and tuple keys, in insertion
order as CPython keeps them; sets of them walked through sorted()."""
from enum import Enum


class Side(Enum):
    LEFT = 1
    RIGHT = 2


def main() -> None:
    d: dict[float, str] = {}
    d[0.5] = "half"
    d[0.0] = "zero"
    d[-0.0] = "minus zero"
    d[1e300 * 10] = "inf"
    d[2.5] = "x"
    print(d, len(d), 0.5 in d, -0.0 in d, d.get(3.0, "none"), d[0.0])
    del d[0.5]
    print(d, d.pop(2.5), d)
    grid: dict[tuple[int, int], str] = {(0, 0): "origin", (1, 2): "a"}
    grid[(2, 1)] = "b"
    grid[1, 2] = "c"
    print(grid, (1, 2) in grid, (2, 2) in grid, grid[(2, 1)])
    for key, name in grid.items():
        print(key, name)
    seen: set[tuple[int, str]] = set()
    seen.add((1, "a"))
    seen.add((1, "a"))
    seen.add((0, "b"))
    print(len(seen), sorted(seen), (0, "b") in seen)
    fs = {1.5, -0.0, 0.0, 2.25, 1.5}
    print(sorted(fs), len(fs))
    counts = {(x % 2, x % 3): x for x in range(10)}
    print(counts)
    sides: dict[tuple[Side, float], int] = {(Side.LEFT, 0.5): 1}
    sides[(Side.RIGHT, 0.5)] = 2
    print(len(sides), sides[(Side.LEFT, 0.5)], sorted({(a, b, a + b) for a in range(2) for b in range(2)}))
    tri = {(1, 2.5, "x"): True}
    print(tri, tri.get((1, 2.5, "x"), False), tri.get((1, 2.5, "y"), False))
    sq = {x / 2: x * x for x in range(5)}
    print(sq, sq.setdefault(9.5, 0), sq)


if __name__ == "__main__":
    main()
