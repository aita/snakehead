from dataclasses import dataclass


@dataclass
class P:
    x: int


@dataclass(repr=False)
class Q(P):
    y: int


@dataclass
class R(Q):
    z: int


@dataclass(repr=False)
class T(R):
    w: int


class U(T):
    pass


class V(P):
    def __repr__(self) -> str:
        return "V!"


@dataclass(repr=False)
class W(V):
    n: int


def show(p: P) -> None:
    print(p, repr(p), [p], f"{p}")


for q in [P(0), Q(1, 2), R(1, 2, 3), T(1, 2, 3, 4), U(5, 6, 7, 8), V(9), W(1, 2)]:
    show(q)
