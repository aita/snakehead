"""SPEC.md 4.3 rows 8 and 8a: the order of tuples takes a nan by value, with no error. Each
nan here is its own float object (float("nan") makes a new one), so CPython, which takes the same
object as equal to itself first, gives the same order (a nan equals nothing). The last two lines differ
(KNOWN_STDOUT): in ==, `in` and count() nans of the same bits are one, as in PyPy."""
import math
from typing import NamedTuple


class Vec(NamedTuple):
    x: float
    y: float


def nan() -> float:
    return float("nan")


def main() -> None:
    x = math.sqrt(2.0) * 1e308 * 10.0
    ps = [(1.0, 2), (x - x, 1), (0.5, 3), (nan(), 0)]
    ps.sort(key=lambda p: (p[0], p[1]))
    print(ps)
    print(sorted(ps))
    print(sorted(ps, reverse=True))
    print(min(ps), max(ps))
    print(min(ps, key=lambda p: (p[1], p[0])), max(ps, key=lambda p: (p[1], p[0])))
    print(min((nan(), 2), (1.0, 1), key=lambda p: p), max((1.0, 1), (nan(), 2), key=lambda p: p))
    a = Vec(1.0, 2.0)
    b = Vec(1.0, 3.0)
    c = Vec(nan(), 1.0)
    print(a < b, b < a, a <= b, b >= a, a > b)
    print(c < a, a < c, c <= Vec(nan(), 1.0), c >= Vec(nan(), 0.0), Vec(0.5, nan()) < Vec(0.5, 1.0))
    xs = [nan(), 1.0]
    print(xs == [nan(), 1.0], [1.0, 2.0] == [1.0, 2.0], nan() in xs, 1.0 in xs, xs.count(nan()))
    print((nan(), 1) == (nan(), 1), (1.0, 1) == (1.0, 1))


if __name__ == "__main__":
    main()
