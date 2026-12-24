"""A __repr__ written in a class below a dataclass, called through the dataclass's type."""
from dataclasses import dataclass


@dataclass
class P:
    x: int


class R(P):
    def __repr__(self) -> str:
        return f"R{self.x}!"


class S(R):
    def __repr__(self) -> str:
        return "S" + super().__repr__()


class Told(P):
    def __repr__(self) -> str:
        return "Told"

    def __str__(self) -> str:
        return "told"


class T(R):
    pass


def show(p: P) -> None:
    print(p, [p], f"{p!r}", str(p))


show(P(1))
show(R(2))
show(S(3))
show(T(4))
show(Told(6))
r = S(5)
print(r, repr(r))
