# SPDX-License-Identifier: MIT
# snakehead: dynamic
# Classes of several modules by one name, of which some are descriptors, and not with the same methods: each is known by its module
import reads
from plain import Field
from reads import A, Shared as Again
from writes import B, Field as Writes, Shared


class C:
    plain = Field(1)
    writes = Writes()
    shared = Shared()
    again = Again()
    far = reads.Field()


class D(C):
    def __init__(self):
        self.seen = []


def main():
    a, b, c, d = A(), B(), C(), D()
    print(a.x, b.x, c.plain.n, c.writes, c.shared, c.again, c.far, d.shared, C.shared, A.x)
    a.x = 1
    b.x = 2
    c.writes = c.shared = c.again = c.far = 3
    d.shared = d.again = 4
    print(a.x, b.x, c.writes, c.shared, c.again, c.far, d.shared, d.again)
    c.plain = 5
    print(c.plain, d.plain.n, sorted(c.__dict__), sorted(a.__dict__), sorted(b.__dict__))


main()
