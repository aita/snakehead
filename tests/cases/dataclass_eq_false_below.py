from dataclasses import dataclass


@dataclass
class A:
    x: int


@dataclass(eq=False)
class E(A):
    w: int = 1


class F(E):
    pass


@dataclass(eq=False)
class I:
    x: int


def same(a: A, b: A) -> bool:
    return a == b


print(E(1) == E(1), E(1, 2) == E(1, 3), E(1) != E(1), E(1) == E(2), E(1) in [E(1)], same(E(1), E(1, 5)))
print([E(1)] == [E(1, 7)], F(1) == F(1, 4), F(2) in [F(1), F(2)], [E(3), E(1)].index(E(1)), [E(1)].count(E(1)))
print((E(1), 2) == (E(1, 9), 2), {1: E(1)} == {1: E(1)}, I(1) == I(1), I(1) in [I(1)])
e = E(1)
o: E | None = E(1) if len("a") == 1 else None
print(e == o, o == e, o != None)
