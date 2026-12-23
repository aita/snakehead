"""Exceptions with a __str__ or __repr__ of their own, printed by a module checked before theirs:
the object's class decides, as in CPython; one whose __str__ raises, one that inherits it."""
from lib import order, show


class A(Exception):
    def __init__(self, n: int) -> None:
        super().__init__(n)
        self.n = n

    def __str__(self) -> str:
        return f"A str {self.n}"


class B(ValueError):
    def __repr__(self) -> str:
        print("in B's repr")
        return "B repr"


class C(A):
    def __repr__(self) -> str:
        return "C repr " + str(self.n)


class D(C):
    pass


class Bad(Exception):
    def __str__(self) -> str:
        return ["only"][len(self.args)]


def fa() -> None:
    raise A(1)


def fb() -> None:
    raise B("x", 2)


def fc() -> None:
    try:
        raise A(7)
    except A as e:
        raise C(3) from e


def fd() -> None:
    raise D(4)


def fe() -> None:
    raise Bad("one")


def ff() -> None:
    raise KeyError("k")


for f in [fa, fb, fc, fd, fe, ff]:
    show(f)
print(order(fb))
raise D(9)
