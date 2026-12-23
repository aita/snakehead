# SPDX-License-Identifier: MIT
# An int past a float's range where it becomes a float (n + 1.5, float(n), n / 2): the
# OverflowError is raised there, before what follows in the expression and the function runs.
import math
from collections.abc import Callable, Iterator


class C:
    def __init__(self) -> None:
        self.x = 1.0
        self.log: list[str] = []

    def __enter__(self) -> "C":
        return self

    def __exit__(self, a: object, b: object, c: object) -> None:
        self.log.append("exit")
        print("exit")


def fin(n: int, k: int) -> float:
    r = 0.0
    try:
        if k == 0:
            r = n + 1.5
        elif k == 1:
            r = n / 2
        elif k == 2:
            r = math.sqrt(n)
        elif k == 3:
            r = max(1.0, float(n))
    finally:
        print("finally", r)
    return r


def withs(c: C, n: int) -> None:
    with c:
        c.x = n * 0.5
        print("not here")


def gen(n: int) -> Iterator[float]:
    try:
        yield 1.0
        yield n / 2
        yield 3.0
    finally:
        print("gen finally")


def gen2(n: int) -> Iterator[float]:
    try:
        yield 1.0
        yield n * 1.5
        yield 3.0
    except OverflowError as e:
        print("gen2", e)
        yield 4.0
    finally:
        print("gen2 finally")


def zero(n: int, d: int) -> str:
    try:
        return str(n / d)
    except ZeroDivisionError:
        return "zero"


def outer(n: int, d: int) -> str:
    s = zero(n, d)
    print("outer goes on")
    return s


def main() -> None:
    big = 10**400
    c = C()
    for k in range(4):
        try:
            print(fin(big, k))
        except OverflowError as e:
            print(k, e)
    try:
        withs(c, big)
    except OverflowError as e:
        print(e, c.x, c.log)
    try:
        for x in gen(big):
            print(x)
    except OverflowError as e:
        print(e)
    for y in gen2(big):
        print(y)
    print(outer(1, 0))
    try:
        print(outer(big, 3))
    except OverflowError as e:
        print(e)
    print([i / 2 for i in range(3)], len("abc") / 2, (big % 7) / 2, (big & 255) / 2)
    f: Callable[[int], float] = lambda n: n / 2 + 1
    try:
        print(f(big))
    except OverflowError as e:
        print(e)


main()


def f(n: int) -> float:
    x = n / 2
    print("after div", x)
    return x


def g(n: int) -> float:
    x = float(n)
    print("after float", x)
    return x


def h(n: int, ys: list[float]) -> float:
    ys.append(n + 0.5)
    ys.append(n * 0.5)
    return ys[0]


def k(n: int) -> None:
    try:
        x = n / 2
    except OverflowError:
        print("caught")
        return
    print("not caught", x)


def more() -> None:
    ys: list[float] = []
    for i in range(4):
        try:
            if i == 0: f(10**400)
            if i == 1: g(10**400)
            if i == 2: h(10**400, ys)
            if i == 3: k(10**400)
        except OverflowError as e:
            print(i, e, ys)


more()
