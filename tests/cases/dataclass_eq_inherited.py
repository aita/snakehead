from dataclasses import dataclass


@dataclass
class P:
    x: int


@dataclass(eq=False)
class Q(P):
    y: int


class U(Q):
    pass


def same(a: P, b: P) -> None:
    print(a == b, a != b, [a] == [b])


same(Q(1, 2), Q(1, 3))
same(Q(1, 2), Q(2, 2))
same(Q(1, 2), P(1))
same(U(1, 2), U(1, 3))

