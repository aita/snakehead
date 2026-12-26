# SPDX-License-Identifier: MIT
# snakehead: dynamic
# An attribute whose name is computed may be any: then no name keeps a type


class Point:
    def __init__(self, x):
        self.x = x


def read(p, name):
    return getattr(p, name)


print(read(Point(1), "x"))
