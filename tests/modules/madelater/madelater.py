# SPDX-License-Identifier: MIT
"""A program without hints whose classes are made in another module than their own."""
from parts import Part, shown


class Box:
    def __init__(self, n):
        self.part = Part(n)

    def go(self):
        return self.part.twice() + self.part.n


print(Box(3).go(), shown(Part(5)))
