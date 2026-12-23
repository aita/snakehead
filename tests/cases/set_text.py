"""print(), str(), repr() and f-strings of sets and frozensets, in CPython's order (its table: a
display of constants, elements added in turn, a dict's keys, the operators, removals)."""

from collections.abc import Iterator


def ops(a: set[int], b: set[int]) -> None:
    print(a, b)
    print(a | b, a & b, a - b, b - a, a ^ b)
    c = a | b
    c -= b
    print(c)
    c ^= a
    print(c)
    c |= b
    c &= a
    print(c, len(c))


def main() -> None:
    print(
        {3, 1, 2}, {33, 1, 65, 17}, {1, 2, 3, 4, 17}, set([1, 2, 3, 4, 17]), {-1, -2, 5}
    )
    ops({1, 9, 17, 25}, {9, 100, 3, 4, 5, 6})
    s: set[int] = set()
    print(s, str(s), repr(s), f"{s}")
    for i in range(0, 200, 7):
        s.add(i * 37 % 101)
    print(s)
    for i in range(0, 60):
        s.discard(i)
    print(s)
    for i in range(0, 60, 9):
        s.add(i)
    print(s, sorted(s) == sorted(set(s)), set(s))
    print(
        {1.5, 2.0, -0.0, 1e300},
        {True, False, True},
        {"b", "a", "cc", "é"},
        {b"x", b"yy", b"z"},
    )
    print(
        {(1, "a"), (2, "b"), (0, "c")},
        {(1, (2, 3)), (4, (5, 6))},
        [{1}, {2, 3}],
        ({4, 5}, 6),
    )
    d = {5: "x", 40: "y", 72: "z", 8: "w", 16: "q", 24: "e"}
    print(set(d), set(d.keys()), {k: {k, k + 1} for k in d})
    f = frozenset([3, 40, 8, 16, 24, 1])
    print(
        f,
        frozenset(f),
        set(f),
        frozenset({9, 8, 7}),
        f | frozenset([2]),
        f - frozenset([3]),
    )
    e: frozenset[int] = frozenset()
    print(e, str(f), {frozenset([1, 2]), frozenset([3])})
    print({x * x for x in range(12)}, set("hello world"), set(range(20, 0, -3)))
    u: set[int | str | None] = {1, "a", None}
    print(u, {10**30, 2**64, -(10**25)})
    n = 5
    print({n, 6, 7, 8, 29}, {5, 6, 7, 8, 29}, {1 + 4, 6, 7, 8, 29})


main()
