# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A list of tuples in a field of a union, read by dynamic code."""


class Box:
    def __init__(self, p: list[tuple[int, str]]) -> None:
        self.maybe: list[tuple[int, str]] | None = p


def show(b, k):
    x = b.maybe
    print(len(x))
    print(x[0][0])
    print(x[0])
    print(x)
    for y in x:
        print(y)
    x = getattr(b, k)
    print(x)
    b = [x]
    print(b)


p: list[tuple[int, str]] = [(4, "d")]
show(Box(p), "maybe")


class Bag:
    def __init__(self):
        self.ints: list[int] | None = [4]
        self.names: list[str] | None = None
        self.both: list[float] | str = [0.5]


def fill(b):
    b.ints.append(3)
    b.both.append(1.5)
    print(b.ints, b.names, b.both, b.ints is b.ints)


def typed(b: Bag) -> int:
    if b.ints is not None:
        b.ints.append(9)
        return sum(b.ints)
    return 0


bag = Bag()
fill(bag)
print(typed(bag), bag.ints)
