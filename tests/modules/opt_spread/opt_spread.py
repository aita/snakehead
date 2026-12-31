# SPDX-License-Identifier: MIT
"""Loops over itertools.chain() and pairwise() of lists, which the rewrite `spread` writes out: how they are
left, what is evaluated and when, and lists changed meanwhile."""

import itertools
from dataclasses import dataclass


@dataclass
class Box:
    v: int


def said(name: str, xs: list[int]) -> list[int]:
    print("made", name)
    return xs


def leave(a: list[int], b: list[int], at: int) -> str:
    seen = ""
    for x in itertools.chain(said("a", a), said("b", b), a, [100]):
        if x == at:
            seen += "|"
            continue
        if x == at + 1:
            break
        if x == at + 2:
            return seen + "returned"
        seen += str(x)
    else:
        seen += " else"
    return seen


def nested(a: list[str]) -> list[str]:
    out: list[str] = []
    for x in itertools.chain(a, a):
        for y, z in itertools.pairwise(a):
            if y == x:
                break
            for w in itertools.chain([y], [z], a):
                if w == z:
                    break
                out.append(x + y + z + w)
        else:
            out.append("else " + x)
    return out


def changed() -> None:
    a = [1, 2, 3]
    b = [7]
    for x in itertools.chain(a, b):
        if x < 3:
            b.append(x * 10)
        if x == 3:
            a.append(4)
        if x == 7:
            a.append(5)  # (the loop is past it)
            b = [0]
        print(x, end=" ")
    print(a, b)
    c = [1, 2, 3]
    for p in itertools.pairwise(c):
        if len(c) < 6:
            c.append(c[-1] + 1)
        print(p, end=" ")
    print(c)
    for p in itertools.pairwise(c):
        c.pop()
        print(p, end=" ")
    print(c)


def raised(a: list[int]) -> None:
    total = 0
    try:
        for x in itertools.chain(a, a):
            total += 10 // x
    except ZeroDivisionError as e:
        print(e, total)
    for x, y in itertools.pairwise(a):
        try:
            if y == 0:
                continue
            total += x // y
        finally:
            total += 1000
    print(total)


def pairs() -> None:
    for t in itertools.pairwise([(1, "a"), (2, "b"), (3, "c")]):
        print(t)
    for f, g in itertools.pairwise([1.5, -0.0, 2.0]):
        print(f, g)
    for b, c in itertools.pairwise([Box(1), Box(2)]):
        print(b, c)
    empty: list[int] = []
    for p in itertools.pairwise(empty):
        print("never", p)
    for p in itertools.pairwise([10**30]):
        print("never", p)
    for i, j in itertools.pairwise([10**30, 1, -(10**25)]):
        print(i - j)


def main() -> None:
    for at in (1, 3, 98, 50):
        print(leave([1, 2, 3], [4, 5], at))
    print(nested(["a", "b", "c"]))
    changed()
    raised([5, 2, 0, 4])
    pairs()
    kept = [i + j for i, j in itertools.pairwise([1, 2, 4])] + [
        x for x in itertools.chain([1], [2, 3]) if x != 2
    ]
    print(kept, sum(x for x in itertools.chain([1], [2, 3])))


main()
