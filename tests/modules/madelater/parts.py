# SPDX-License-Identifier: MIT
"""A class another module makes the first object of: its methods are checked before."""


class Part:
    def __init__(self, n):
        self.n = n

    def twice(self):
        return self.n * 2


def shown(p: Part) -> str:
    return f"{p.n}/{p.twice()}"
