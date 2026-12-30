"""Tuples as values: tuple() of a list (a snapshot: a later change to the list does not
reach it), of a tuple and of nothing; membership in a fixed tuple, compared with each item by ==;
and the order comparisons of fixed tuples, item by item (a tuple with a float item is warned
about, as a nan makes CPython's answer differ)."""
from dataclasses import dataclass


@dataclass(frozen=True)
class Point:
    x: int
    y: int


def single(x: int) -> tuple[int]:
    return (x,)


def main() -> None:
    xs = [3, 1, 2]
    t = tuple(xs)
    print(t, len(t), t[0], t[-1], 1 in t, 4 in t, 4 not in t)
    xs.append(9)
    print(t, len(t))
    words = tuple(["a", "b"])
    print(words, "b" in words, "z" in words)
    pairs = tuple([(1, 2), (3, 4)])
    print(pairs, (3, 4) in pairs, len(pairs))
    # a tuple is its own tuple(), and () is the empty one
    u = tuple((1, 2))
    print(u, 1 in u, (1, 2) == u, tuple())
    # membership compares the items with ==
    one = 1
    flags = (False, True)
    points = (Point(1, 1), Point(2, 2))
    letters = ("a", "b")
    off = False
    print(one in (1, 1, 1), "x" in letters, True in flags, off in flags, 0 in ())
    print(Point(2, 2) in points, Point(3, 3) in points)
    # order, item by item
    p = (1, 2)
    q = (1, 3)
    print(p < q, p <= q, q > p, q >= p, p < (1, 2), p <= (1, 2))
    print(("a", True) < ("b", False), (1, (2, 3)) < (1, (2, 4)), (1, "b") > (1, "a"))
    f = (1.5, 2.5)
    g = (1.5, 3.5)
    print(f < g, f <= f, g > f)
    print(single(3), single(4)[0] + 1)


if __name__ == "__main__":
    main()
