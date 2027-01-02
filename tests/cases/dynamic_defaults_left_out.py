# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Parameters with defaults in dynamic code: an argument left out takes the default, and None, 0, False and an
empty tuple given are themselves; through a class, a method, a function and a function taken as a value."""
class Vec:
    def __init__(self, size=0, fill=None):
        self.items = [fill] * size

    def grow(self, by=2, fill=None):
        self.items = self.items + [fill] * by
        return len(self.items)


def make(n=3, label="v", flag=None, other=()):
    return [label, n, flag, other]


def main():
    a = Vec()
    b = Vec(2)
    c = Vec(3, "x")
    d = Vec(fill=1)
    print(len(a.items), len(b.items), c.items, d.items, a.grow(), b.grow(1), c.grow(1, "y"), c.items)
    print(make(), make(1), make(None), make(label=None), make(2, "w", 0), make(flag=False), make(other=None))
    fs = [Vec, make]
    print(len(fs[0]().items), len(fs[0](4).items), fs[1](), fs[1](7, flag=1))


main()
