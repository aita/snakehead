"""Classes and enums whose names a field, a method, a parameter or a local has too, where C++ would
take the name for that one."""
from collections.abc import Callable
from dataclasses import dataclass
from enum import Enum
from typing import Final


class Color(Enum):
    RED = 1
    Color = 2


class B:
    def __init__(self) -> None:
        self.v = 1


def helper(n: int) -> int:
    return n + 1


LIMIT: Final = 10


class A:
    def __init__(self) -> None:
        self.B = 5
        self.helper = 6
        self.LIMIT = 7
        self.Color = Color.RED
        self.print = 8
        self.b = B()
        self.snakehead = 9
        self.std = 10

    def go(self) -> int:
        b = B()
        print(self.print, len("abc"), f"{self.std}")
        c: B | None = self.b
        assert c is not None
        if self.Color == Color.RED:
            return b.v + self.B + helper(1) + self.helper + LIMIT + self.LIMIT + self.snakehead + c.v
        return 0

    def make(self) -> "A":
        return A()

    def B_(self) -> list[B]:
        return [B()]

    def cb(self) -> Callable[[], B]:
        return lambda: B()


@dataclass
class D:
    A: int
    helper: str = "x"


a = A()
print(a.go(), a.make().B, len(a.B_()), a.cb()().v)
d = D(3)
print(d.A, d.helper)
print(Color.Color, Color.RED.value)


def make() -> B:
    return B()


def f(B: int) -> int:
    x = make()
    return x.v + B


def g() -> int:
    B = 3
    xs = [make()]
    y = xs[0]
    return y.v + B


print(f(1), g())


class Fib:
    def __init__(self, n: int) -> None:
        self.n = n

    def Fib(self) -> int:
        return self.n

    def int(self) -> str:
        return "int"


print(Fib(1).Fib(), Fib(2).int())


class S:
    def __init__(self) -> None:
        self.S = 1

    def again(self) -> int:
        return S().S + self.S


print(S().again())
