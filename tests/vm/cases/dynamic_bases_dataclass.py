# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Dataclasses, local and nested classes as several bases; a hint that names one."""
from dataclasses import dataclass


@dataclass
class X:
    x: int = 1


@dataclass
class Y:
    y: int = 2

    def area(self):
        return self.x * self.y


@dataclass
class XY(X, Y):
    z: int = 3


print(XY(), XY(4, 5, 6), XY(4, 5, 6).area(), XY(1) == XY(1), isinstance(XY(), Y))


def deep():
    class M:
        def m(self):
            return "M"

    class N(M):
        def m(self):
            return "N" + super().m()

    class O(M):
        def m(self):
            return "O" + super().m()

    class T(N, O):
        def m(self):
            return "T" + super().m()
    return T().m()


print(deep())


class Out:
    class I1:
        a = 1

    class I2:
        b = 2

    class I3(I1, I2):
        pass


print(Out.I3.a, Out.I3().b)


def hinted(y: Y) -> Y:
    return y


print(hinted(XY()).y)
