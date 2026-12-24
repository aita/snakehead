# SPDX-License-Identifier: MIT
"""type(x).__name__ of a union: the type of the value it holds."""


class A:
    pass


class B(A):
    pass


T = int | str | float | list[int] | A | None


def f(x: T) -> str:
    return type(x).__name__


for v in (f(1), f("a"), f(1.5), f([1]), f(B()), f(None)):
    print(v)


def g(x: int | str, y: A | None, z: dict[str, int] | tuple[int, int]) -> None:
    print(type(x).__name__, type(y).__name__, type(z).__name__)
    if isinstance(x, int):
        print(type(x).__name__)
    raise TypeError(f"bad {type(x).__name__}")


try:
    g(1, None, {})
except TypeError as e:
    print(e)
try:
    g("", B(), (1, 2))
except TypeError as e:
    print(e)


def h(a: int | None, b: str | None) -> None:
    print(type(a).__name__, type(b).__name__)


h(1, None)
h(None, "")


class Holder:
    def __init__(self, value: int | str | A) -> None:
        self.value = value

    def kind(self) -> str:
        return type(self.value).__name__


shared: int | str = 5


def names(xs: list[int | str]) -> list[str]:
    return [type(x).__name__ for x in xs if type(x).__name__ != "str" or x == "b"]


def first(xs: list[int | str]) -> str:
    n = 0
    while type(xs[n]).__name__ == "int" and n + 1 < len(xs):
        n += 1
    return type(xs[n]).__qualname__


print(Holder(1).kind(), Holder(B()).kind(), type(shared).__name__)
print(names([1, "a", "b"]), first([1, 2, "x"]), first([1]))
print(", ".join(type(x).__name__ for x in (Holder("s"), Holder(2))))
