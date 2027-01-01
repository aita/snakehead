# SPDX-License-Identifier: MIT
"""sorted() of a set and of a frozenset with floats that are no numbers, alone and in tuples: < gives no order there, and CPython's sort
makes its comparisons all the same, from the set's order. Many of them: a sort that relies on an order would read past the ends."""

NAN = float("nan")


def shown(xs: list[float]) -> str:
    return " ".join("nan" if x != x else f"{x:g}" for x in xs)


def numbers(n: int, every: int) -> list[float]:
    out: list[float] = []
    for i in range(n):
        out.append(float("nan") if i % every == 0 else float((i * 7919) % 101 - 50))
    return out


for n, every in ((3, 2), (10, 3), (70, 2), (300, 5)):
    xs = numbers(n, every)
    s = set(xs)
    f = frozenset(xs)
    # (a nan's hash is its object's, and two are one in a set of plain floats: what is told is what holds anyway)
    a = sorted(s)
    b = sorted(f)
    print(len(a) == len(s), len(b) == len(f), any(x != x for x in a))
    print(sorted(x for x in a if x == x) == sorted({x for x in xs if x == x}))
print(shown(sorted({3.5, -1.0, 2.25, 0.0})), shown(sorted(frozenset([2.0, 1.0]))))
pairs = {(float("nan") if i % 3 == 0 else i / 2, i) for i in range(90)}
print(len(sorted(pairs)) == len(pairs))
print(sorted({(2, "b"), (1, "z"), (2, "a")}), sorted(frozenset({"b", "a", "ab"})))
