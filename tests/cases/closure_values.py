# A closure takes the value of a variable that is not assigned again once it is made, whatever arms gave it its
# value before, and reads any other when it runs.
from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass


@dataclass
class Num:
    n: int


@dataclass
class Pair:
    a: int
    b: int


def arms(x: Num | Pair | None) -> Callable[[], int]:
    match x:
        case Num(n):
            return lambda: n
        case Pair(n, k):
            return lambda: n * 10 + k
        case _:
            n = -1
            return lambda: n


def chosen(flag: int) -> int:
    if flag == 0:
        v = 1
    elif flag == 1:
        v = 2
    else:
        v = 3

    def f() -> int:
        return v
    return f() + f()


def later(flag: bool) -> list[int]:
    v = 1
    f: Callable[[], int] = lambda: v
    seen = [f()]
    v = 2
    seen.append(f())
    if flag:
        v = 3
    seen.append(f())
    return seen


def loops() -> list[int]:
    fs: list[Callable[[], int]] = []
    v = 0
    for i in range(3):
        v = i * i
        fs.append(lambda: v)
    w = 100
    g: Callable[[], int] = lambda: w + v
    return [f() for f in fs] + [g()]


def after_loop() -> int:
    v = 0
    for i in range(5):
        v += i
    f: Callable[[], int] = lambda: v
    return f()


def handled(x: int) -> list[str]:
    out: list[str] = []
    s = "0"
    f: Callable[[], str] = lambda: s
    try:
        s = "a"
        if x > 0:
            raise ValueError("no")
        out.append(f())
    except ValueError:
        s = "b"
        g: Callable[[], str] = lambda: s
        out.append(f() + g())
    finally:
        out.append("end")
    return out


def counted() -> int:
    n = 0
    if n == 0:
        n = 5

    def bump() -> None:
        nonlocal n
        n += 1
    read: Callable[[], int] = lambda: n
    bump()
    bump()
    return read()


def nested(x: int) -> int:
    if x > 0:
        y = x
    else:
        y = -x

    def outer() -> int:
        def inner() -> int:
            return y + 1
        return inner() * 2
    return outer()


def nested_later(x: int) -> int:
    y = x

    def outer() -> int:
        f: Callable[[], int] = lambda: y
        return f()
    y = x + 1
    return outer()


def parameter(x: int) -> list[int]:
    if x < 0:
        x = 0
    f: Callable[[], int] = lambda: x
    r = [f()]

    def g() -> int:
        return x
    r.append(g())
    return r


def itself(k: int) -> int:
    if k > 100:
        def go(n: int) -> int:
            return 0 if n == 0 else 1 + go(n - 1)
    else:
        def go(n: int) -> int:
            return 0 if n == 0 else 2 + go(n - 1)
    return go(3)


def subject(k: int) -> list[int]:
    f: Callable[[], int] = lambda: k
    out: list[int] = []
    match f():
        case 1 if f() == 1:
            out.append(1)
        case k:
            out.append(k + 10)
    out.append(f())
    return out


def main() -> None:
    print(arms(Num(3))(), arms(Pair(1, 2))(), arms(None)())
    print([chosen(i) for i in range(3)])
    print(later(True), later(False))
    print(loops(), after_loop())
    print(handled(0), handled(1))
    print(counted(), nested(-4), nested_later(1), parameter(-3), parameter(3))
    print(itself(1), itself(200), subject(1), subject(2))


main()
