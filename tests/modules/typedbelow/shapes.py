# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Classes of dynamic code whose methods read what a class below them, of typed code, gives another value."""


class Shape:
    sides = 0
    names = ["shape"]
    scale = 0.5
    kind = "none"
    note = None

    def text(self) -> str:
        return f"{self.sides} {self.names} {self.scale} {self.kind} {self.note}"


class Held:
    count = 1

    def doubled(self):
        return self.count * 2


def given(n=None):
    return n


print(given())
