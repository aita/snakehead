# snakehead: mode=python
# SPDX-License-Identifier: MIT
"""A class of dynamic code that a loaded module derives from."""


class Loose:
    def __init__(self, n):
        self.n = n

    def both(self, a, b=2, *rest, **kws):
        return [a, b, rest, kws, self.n]

    @property
    def size(self):
        return self.n
