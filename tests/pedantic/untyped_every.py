# SPDX-License-Identifier: MIT
# snakehead: mode=python
# An attribute whose name is computed may be any method: what calls one is not known then


class Point:
    def __init__(self, x):
        self.x = x


def read(p, name):
    return getattr(p, name)


print(read(Point(1), "".join(["x"])))
