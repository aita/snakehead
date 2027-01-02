# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A base class that typed code derives from, and a function with a hint that is not true."""


class Shape:
    sides: int = 0

    def name(self) -> str:
        return "shape"

    def text(self) -> str:
        return f"{self.name()} {self.sides}"


def unused(n: int = None) -> int:
    return [n, "a"]


print(unused())
