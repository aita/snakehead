# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""super().__init__() of the __init__ that @dataclass generates, and the other methods it generates, called from methods
whose own body is small enough to be done in place."""

from dataclasses import dataclass


class Counted:
    made = 0


@dataclass
class Post:
    k: int

    def __post_init__(self):
        Counted.made += 1


class Below(Post):
    def __init__(self, k):
        super().__init__(k)


class Twice(Post):
    def __init__(self, k):
        super().__init__(k)

    def nothing(self):
        pass

    def same(self, other):
        self.nothing()
        return self == other


@dataclass(order=True)
class Pair:
    a: int
    b: str = "b"

    def first(self, other):
        return self if self < other else other


print([Below(i).k for i in range(100, 105)], Counted.made)
print([Twice(i).k for i in range(3)], Counted.made)
print(Twice(1).same(Twice(1)), Twice(1).same(Twice(2)), Twice(1).same(3))
print(Pair(2).first(Pair(1, "z")), Pair(1, "a").first(Pair(1)))
