"""The order of tuples that hold one nan: the first items that are not the same decide, as in CPython
(SPEC.md 4.3 row 8), in sorts, min(), max(), NamedTuples, ordered dataclasses and generic functions."""
from dataclasses import dataclass
from heapq import heappop, heappush
from typing import NamedTuple


class Vec(NamedTuple):
    x: float
    y: int


@dataclass(order=True)
class Box:
    w: float
    n: int


def less[T: (int, float, str)](a: T, b: T) -> bool:
    return a < b


def main() -> None:
    n = float("nan")
    print((n, 1) < (n, 2), (n, 2) < (n, 1), (n, 1) <= (n, 1), (n, 2) > (n, 1), (n, 1) >= (n, 2), (n, 1) < (1.0, 2))
    print(((n, "a"), 1) < ((n, "b"), 0), (1, (n, 2.0)) < (1, (n, 1.0)), (1, 2, n, 4) < (1, 2, n, 5), (n, 1.5, "c") > (n, 1.5, "b"))
    ps = [(n, 3), (n, 1), (n, 2)]
    print(sorted(ps), min(ps), max(ps), sorted([3, 1, 2], key=lambda i: (n, i)), max([3, 5, 2], key=lambda i: (n, i)))
    print(sorted([(n, 2, "x"), (n, 1, "y")]), sorted({(n, 2), (n, 1)}))
    print(Vec(n, 1) < Vec(n, 2), Vec(n, 1) >= Vec(n, 1), Box(n, 1) < Box(n, 2), Box(n, 3) <= Box(n, 2))
    print([(n, 1)] < [(n, 2)], [[n, 1.0], [n, 0.5]] > [[n, 0.5]], less(n, n), less(1.0, 2.0))
    h: list[tuple[float, int]] = []
    for i in (5, 2, 9, 1):
        heappush(h, (n, i))
    print([heappop(h) for _ in range(4)])
    d = {n: 2}
    print(sorted(d.items()), (2, 1.0) < (2, 1.0))


if __name__ == "__main__":
    main()
