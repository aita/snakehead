# SPDX-License-Identifier: MIT
"""Tests of a local that its last assignment narrowed: truth, isinstance(), match, ==, loops, try."""


class P:
    def __init__(self, v: int) -> None:
        self.v = v


class T:
    def __init__(self, v: int) -> None:
        self.v = v

    def __bool__(self) -> bool:
        return self.v > 0


def truth(p: P | None) -> int:
    p = P(1)
    if p:
        return p.v
    return 0


def truth2(p: T | None) -> int:
    p = T(0)
    if p:
        return p.v
    return 5 if not p else 6


def inst(v: int | str) -> int:
    v = 5
    if isinstance(v, str):
        return len(v)
    return v + 1


def inst2(v: int | str | float) -> int:
    v = 5
    if isinstance(v, (str, float)):
        return 1
    return v + 1


def mat(v: int | str | None) -> int:
    v = "abc"
    match v:
        case int():
            return 1
        case str():
            return len(v)
        case None:
            return 2


def eq(v: int | str, p: P | None) -> int:
    v = 5
    p = P(3)
    q: P | None = p
    a: int | None = 3
    if v == 5 and p is q and p == q and a is not None:
        return a + v
    return 0


def tr(x: P | None) -> int:
    x = P(1)
    try:
        x = None
        raise ValueError("a")
    except ValueError:
        if x is None:
            return 7
        return x.v
    finally:
        x = P(4)
        print(x.v)


def loop() -> int:
    best: int | None = None
    for i in [3, 1, 2]:
        if best is None or i < best:
            best = i
    last: str | None = None
    last = "z"
    n = len(last)
    while last is not None:
        n += 1
        last = None
    return n if best is None else best * 10 + n


def lam() -> int:
    x: int | None = 4
    f = [x]
    x = None
    f.append(8)
    return len(f)


print(
    truth(None),
    truth2(None),
    inst("a"),
    inst2("a"),
    mat(None),
    eq("a", None),
    tr(None),
    loop(),
    lam(),
)


def k(v: int | str | None) -> int:
    v = 5
    if isinstance(v, int):
        return v
    return 0


def m(v: int | None) -> int:
    v = 5
    if v is not None:
        return v
    if v is None:
        v = 6
    return v


def n(v: int | None) -> int:
    v = 5
    for i in range(3):
        if v is None:
            return 1
        v = None if i else 3
    return 2


print(k(1), m(2), n(3))
