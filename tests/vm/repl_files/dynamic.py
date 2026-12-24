"""A program without hints, run before the prompt: as if it was typed there."""

from __future__ import annotations

import math
import sys

"a string"


def area(r):
    return math.pi * r**2


x = 5


def f(n):
    return n + 1


y = f(x)


def f(n):  # noqa: F811
    return n + 100


z = f(x)


class A:
    k = 3

    def m(self):
        return self.k


if __name__ == "__main__":
    print("main", sys.argv[1:], area(1), y, z)
