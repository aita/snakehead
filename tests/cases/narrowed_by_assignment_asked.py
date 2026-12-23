# SPDX-License-Identifier: MIT
"""A variable its last assignment made one member of its type, asked for another: the side of a test
that never runs is checked with the declared type, and says nothing of what holds after it."""


class A:
    pass


class B(A):
    def g(self) -> int:
        return 7


def other_side(v: int | str) -> int:
    v = 5
    if not isinstance(v, int):
        return len(v)
    return v + 1


def after(v: int | str) -> int:
    v = 5
    if isinstance(v, int):
        return v
    return len(v)


def joined(v: int | str) -> int:
    v = 5
    if isinstance(v, int):
        print(v)
    if isinstance(v, str):
        print(v.upper())
    return v + 1


def conditional(v: int | str) -> int:
    v = 5
    return (v if isinstance(v, int) else len(v)) + (len(v) if isinstance(v, str) else v)


def operands(v: int | str) -> int:
    v = 5
    if isinstance(v, str) and len(v) > 2 or v > 3:
        return v
    return 0


def three(v: int | str | None) -> int:
    v = 5
    if v is None:
        return 0
    if isinstance(v, str):
        return len(v)
    return v


def compared(p: A | None, v: int | None) -> int:
    p = A()
    v = 5
    if p == None or v == None:
        return 0
    print(p != None, bool(p), not p)
    return v + 1


def displays(v: int | str) -> None:
    v = 5
    print([v, "b"], {"a": v, "b": "c"}, len({v, "b"}), [v])


def subclass(p: A | None, q: A | int) -> int:
    p = B()
    q = B()
    print(p is None, isinstance(q, int))
    return p.g()


def looked_up(d: dict[int, int], k: int) -> int:
    x = d.get(k)
    if x is not None:
        return x
    x = k + 1
    return x


def floats(q: float | None) -> float:
    q = 3.0
    return q + 1


print(
    other_side("a"),
    after("a"),
    joined("a"),
    conditional("a"),
    operands("a"),
    three(None),
)
print(compared(None, None), subclass(None, 1), floats(None))
displays("a")
print(looked_up({1: 5}, 1), looked_up({}, 2))
