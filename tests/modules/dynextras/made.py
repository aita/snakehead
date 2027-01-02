# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Objects given attributes after their __init__, for dynextras.py


class Empty:
    pass


class Base:
    k = 1

    def __init__(self):
        self.a = 1

    def m(self):
        return "class"

    @property
    def p(self):
        return "prop"


class Sub(Base):
    def __init__(self):
        super().__init__()
        self.b = "x"


def empty():
    o = Empty()
    setattr(o, "num", 3)
    return o


def base(more):
    o = Base()
    if more:
        o.zed = [1]
        setattr(o, "k", 5)
        o.none = None
    return o


def sub():
    o = Sub()
    setattr(o, "q", 2.5)
    o.a = 7
    return o
