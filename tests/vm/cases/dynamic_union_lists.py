# SPDX-License-Identifier: MIT
# snakehead: dynamic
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
