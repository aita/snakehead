# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Dynamic code's values as an int | float on the VM: a bool stays a bool (it was read as an
# object's address), and a list[int | float] keeps its ints.
from dataclasses import dataclass


@dataclass
class Box:
    v: int | float
    w: float | int = 7


def show(x: int | float) -> str:
    return repr(x)


def show_none(x: float | int | None) -> str:
    return repr(x)


def total(xs: list[int | float]) -> str:
    return repr(xs)


def make_list() -> list[int | float]:
    return [2**53 + 1, 2.5, 4]


def bools(t):
    b = Box(t)
    b.w = t
    print(show(t), show_none(t), b, isinstance(b.v, bool))


def lists(big, t):
    xs = make_list()
    xs.append(big)
    xs[0] = t
    xs.insert(1, 3)
    xs.extend([big, 2.5])
    print(xs, total(xs), big in xs, xs.index(big))
    print(total([big, 3, t, 2.5]))


bools(True)
bools(False)
lists(2**53 + 1, True)
