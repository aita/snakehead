# SPDX-License-Identifier: MIT
# snakehead: mode=python
from plain import Shape
from stores import A


class B(A):
    calls = 5


def show(o):
    print(o.run(1), o.calls if type(o) is B else o.calls())


class Named(Shape):
    name = lambda self: "Named"


class Odd(Shape):
    def __init__(self):
        self.name = lambda: "Odd"
