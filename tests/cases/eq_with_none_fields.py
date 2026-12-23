from dataclasses import dataclass


@dataclass(frozen=True)
class V:
    x: int


@dataclass
class A:
    x: int
    v: V | None = None
    a: "A | None" = None


@dataclass(eq=False)
class E(A):
    pass


def getv(k: int) -> V | None:
    return V(1) if k else None


def gete(k: int) -> E | None:
    return E(1) if k else None


for k in range(2):
    v = getv(k)
    print(V(1) == v, v == V(1), V(1) != v, v == None, None == v, v == v)
    e = gete(k)
    print(E(1) == e, e == E(1), E(1) != e, e == None)
print(A(1, V(2), A(3)) == A(1, V(2), A(3)), A(1, V(2)) == A(1), A(1) == A(1, None, A(1)), A(1, None, A(1)) == A(1))
