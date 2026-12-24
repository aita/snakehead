# SPDX-License-Identifier: MIT
# snakehead: dynamic
# An int that dynamic code passes where a union has int stays an int, whatever the order of the
# members (the VM made it a float, which rounds a value past 2**53): arguments, defaults, fields,
# results, locals, a tuple's items and calls of a function value.
from dataclasses import dataclass


@dataclass
class Box:
    v: int | float
    w: float | int = 7


def show(x: int | float) -> str:
    return repr(x)


def show_none(x: int | float | None) -> str:
    return repr(x)


def show_str(x: str | float | int) -> str:
    return repr(x)


def show_default(x: int | float = 9007199254740993, y: float | int = 2) -> str:
    return repr((x, y))


def back(x: int | float) -> int | float:
    return x


def result(x) -> int | float:
    return x


def pair(x: tuple[int | float, str]) -> str:
    return repr(x)


def rest(*xs: int | float) -> str:
    return repr(xs)


def float_or_str(x: float | str) -> str:
    return repr(x)


def one(v):
    print(show(v), show_none(v), show_str(v), show_default(v), show_default(y=v), back(v), result(v))
    b = Box(v)
    print(b, b.v, isinstance(b.v, int))
    b.w = v
    print(b, b.w, isinstance(back(v), int))
    local: int | float = v
    print(local, pair((v, "a")), rest(v, 1, v))
    for f in [show, show_none, show_str, show_default, back, result]:
        print(f(v), end=" ")
    print()




one(2**53 + 1)
one(-(2**53) - 1)
one(3)
one(2.5)
one(2**70)
print(show_none(None), show_str("s"), show_default(), float_or_str("s"), float_or_str(2.5))
