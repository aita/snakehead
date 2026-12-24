# error: 18:25: narrow() of a A | B | int with Base, which several of its members may hold
from snakehead.types import narrow


class Base:
    pass


class A(Base):
    pass


class B(Base):
    pass


def f(x: A | B | int) -> Base:
    return narrow(Base, x)
