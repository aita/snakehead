# snakehead: mode=python
# Classes of dynamic code with and without __slots__ below classes of a typed module: which take an attribute of any name.
from slotted import Base, Data, Free


class S(Base):
    __slots__ = ("b",)

    def __init__(self):
        super().__init__(1)
        self.b = "x"


class T(Base):
    def __init__(self):
        super().__init__(1)


class U(Data):
    __slots__ = ()


class V(Free):
    __slots__ = ("g",)


def f(o, n, x):
    try:
        setattr(o, n, x)
    except AttributeError as e:
        return str(e)
    return getattr(o, n)


def g(o, x):
    try:
        o.zz = x
    except AttributeError as e:
        return str(e)
    return o.zz


for o in [S(), T(), U(3), V()]:
    print(f(o, "q", 1), g(o, 2), g(o, "s"))
print(f(S(), "b", 2), f(S(), "a", 5), f(V(), "g", 1))
