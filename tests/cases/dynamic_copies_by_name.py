# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A method that is found by its name is the one written, and has no copies for types (docs/design/dynamic-speed.md, 2)."""
import operator


class Box:
    def __init__(self, v):
        self.v = v

    def scaled(self, k):
        k = k + 1
        return self.v * k


b = Box(3)
print(b.scaled(2), b.scaled(0.5))
print(operator.methodcaller("scaled", 2)(b), getattr(b, "scaled")(1.5))
