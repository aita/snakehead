# SPDX-License-Identifier: MIT
"""Loops over the generators of itertools and over a deque, and functools.reduce(), which the rewrite `spread`
writes out: how they are left, what is evaluated and when, and lists changed meanwhile."""

import functools
import itertools
import math
from collections import deque
from collections.abc import Callable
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


def below(x: int) -> bool:
    print("below", x)
    return x < 3


def adds(a: int, b: int) -> int:
    print("adds", a, b)
    return a + b


def taken(a: list[int]) -> None:
    x = -1
    for x in itertools.takewhile(below, said("a", a)):
        print("took", x)
    print("left with", x)  # (not the element that failed)
    for x in itertools.takewhile(lambda v: 12 // v > 2, a):
        a.append(x + 4)
        print(x, end=" ")
    print(a)
    try:
        for x in itertools.takewhile(lambda v: 6 // (v - 3) != 0, itertools.count(1)):
            print(x, end=" ")
    except ZeroDivisionError as e:
        print(e)
    much = 3
    for x in itertools.takewhile(lambda v: v < much, itertools.count()):
        much = 5
        print(x, end=" ")
    print(much)


def totals(a: list[int], f: list[float]) -> None:
    for x in itertools.accumulate(a):
        if len(a) < 5:
            a.append(0)
        print(x, end=" ")
    for x in itertools.accumulate(said("a", a), adds, initial=100):
        if x > 102:
            break
        print("total", x)
    none: list[int] = []
    for x in itertools.accumulate(none, adds, initial=7):
        print("initial alone", x)
    for y in itertools.accumulate(f, lambda p, q: p * q):
        print(y, end=" ")
    for s in itertools.accumulate(["a", "b", "c"]):
        print(s, end=" ")
    for x in itertools.accumulate(itertools.islice(itertools.count(10**18, 10**18), 12)):
        print(x)


def sliced(a: list[int], n: int | None, m: int) -> None:
    for x in itertools.islice(a, 1, None, 2):
        if len(a) < 9:
            a.append(x * 2)
        print(x, end=" ")
    for x in itertools.islice(a, m):
        a.pop()
        print(x, end=" ")
    for x in itertools.islice(a, n):
        print(x, end=" ")
    for x in itertools.islice(itertools.cycle([1, 2, 3]), 2, 11, 4):
        print(x, end=" ")
    for x in itertools.islice(itertools.chain(a, [50], a), m, m + 3):
        if x == 50:
            continue
        print(x, end=" ")
    print()
    for i, j in ((-1, 2), (0, -1), (0, -2), (0, 10**30), (3, 1)):
        try:
            for x in itertools.islice(said("a", a), i, j):
                print("sliced", x)
        except ValueError as e:
            print(e)
    shared = iter([1, 2, 3, 4, 5])
    for x in itertools.islice(shared, 2):
        print(x, end=" ")
    print(list(shared))


def endless(a: list[int]) -> None:
    n = 0
    for x in itertools.cycle(a):
        n += 1
        if n == 2:
            a.append(9)
        if n == 5:
            a.clear()  # (what it goes round is its own)
        if n > 10:
            break
        print(x, end=" ")
    for x in itertools.cycle(a):
        print("never", x)
    for x in itertools.repeat(n, 3):
        n += 1
        print(x, end=" ")
    for x in itertools.repeat(n, -n):
        print("never", x)
    for x in itertools.repeat(n):
        n -= 1
        if n < 5:
            break
        print(x, end=" ")
    try:
        for x in itertools.repeat(1, n + 10**30):
            print("never", x)
    except OverflowError as e:
        print(e)


def ends(n: int) -> None:
    d = deque([3, 4, 5])
    d.appendleft(2)
    d.appendleft(1)
    for x in d:
        print(x, end=" ")
    for x in reversed(d):
        if x == 2:
            break
        print(x, end=" ")
    print()
    for x in d:
        d[-1] = x * 10  # (which is no change of its state)
        if x == 2:
            d.reverse()
        print(x, end=" ")
    print(d)
    for at in (0, 4):
        try:
            for i, x in enumerate(d):
                print(x, end=" ")
            for x in d:
                if x == d[at]:
                    d.append(n)
                    d.pop()
        except RuntimeError as e:
            print(e)
    try:
        for x in reversed(d):
            d.popleft()
    except RuntimeError as e:
        print(e, d)
    empty: deque[int] = deque()
    for x in empty:
        print("never", x)
    last = deque([1])
    for x in reversed(last):
        last.append(x)  # (it ends before it looks at the state)
    print(last)
    for b in deque([Box(1), Box(2)], maxlen=1):
        print(b)
    for x in itertools.takewhile(below, deque([1, 2, 3, 4])):
        print("took", x)


def reduced(a: list[int], words: list[str]) -> None:
    print(functools.reduce(adds, a), functools.reduce(lambda x, y: x * y, a, 10**20))
    print(functools.reduce(lambda x, y: y + x, words), functools.reduce(lambda x, y: x + y, [1.5, 2.5]))
    print(functools.reduce(lambda x, y: x if x.v > y.v else y, [Box(1), Box(5), Box(2)]))
    print(functools.reduce(adds, itertools.takewhile(lambda x: x < 3, a), 0))
    empty: list[int] = []
    print(functools.reduce(adds, empty, 5))
    try:
        print(functools.reduce(lambda x, y: x + y, empty))
    except TypeError as e:
        print(e)
    try:
        print(functools.reduce(lambda x, y: x // y, [1, 0]))
    except ZeroDivisionError as e:
        print(e)


def stops(x: int) -> bool:
    if x == 3:
        raise StopIteration
    return x != 1


def stopping(x: int, y: int) -> int:
    if y == 3:
        raise StopIteration
    return x + y


def ended(a: list[int], tests: list[Callable[[int], bool]]) -> None:
    # (a StopIteration of the function is the end of C's own iterators, and leaves reduce())
    for x in itertools.takewhile(stops, a[1:]):
        print(x, end=" ")
    for x in filter(tests[0], a):
        print(x, end=" ")
    for b in map(stops, a):
        print(b, end=" ")
    for x in itertools.accumulate(a, stopping):
        print(x, end=" ")
    for x in itertools.accumulate(a, stopping, initial=5):
        print(x, end=" ")
    print([-x for x in filter(lambda v: v % 2 == 0, map(lambda v: v * 3, a))], list(map(str, a)))
    try:
        for x in map(lambda v: v, a):
            if x == 2:
                raise StopIteration("the body's")
    except StopIteration as e:
        print("left", e)
    try:
        print(functools.reduce(stopping, a))
    except StopIteration:
        print("reduce() raises it")


def together(a: list[int], b: list[str], f: list[float]) -> None:
    for x, y in zip(said("a", a), b):
        if x == 1:
            a.append(7)
            b.append("late")
        if x == 2:
            b.pop()
        print(x, y, end=" ")
    for t in zip(a, b, f):
        print(t, end=" ")
    for (one,) in zip(a):
        print(one, end=" ")
    for x in reversed(a):
        if len(a) > 3:
            a.pop()  # (it goes on where it was, if that is still one of the list's)
        print(x, end=" ")
    c = [1, 2, 3, 4]
    for x in reversed(c):
        c.clear()
        print(x, c)
    print(math.prod([3, 10**20, -7]), math.prod(f), math.prod(f, start=2.0), math.prod(a, start=2))
    texts = ["a", "", "b"]
    print([x for x in filter(lambda v: v, texts)], [x for x in filter(lambda v: v - 2, a)], [x for x in filter(len, texts)])
    print([x for x in filter(lambda v: [0][: v - 1], [1, 2])])
    none: list[int] = []
    print(math.prod(none), math.prod(map(lambda v: v + 1, a)))


def main() -> None:
    together([1, 2, 3, 4], ["x", "y", "z"], [0.5, -0.0, float("inf")])
    ended([1, 2, 3, 4], [stops])
    taken([1, 2, 3, 1])
    totals([1, 2, 3], [1.5, -2.0, 0.1])
    sliced([1, 2, 3, 4], None, 2)
    endless([1, 2, 3])
    ends(3)
    reduced([1, 2, 3, 4], ["x", "y", "z"])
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
