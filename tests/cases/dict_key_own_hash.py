"""A frozen dataclass with a __hash__ of its own and the == it generates, as a dict's key and a set's element: a value
class, an object, one that changes."""
from dataclasses import dataclass


@dataclass(frozen=True)
class P:
    n: int
    s: str

    def __hash__(self) -> int:
        return self.n % 2


@dataclass(frozen=True)
class V:
    a: int
    b: int

    def __hash__(self) -> int:
        return self.a


@dataclass
class M:
    xs: list[int]

    def __hash__(self) -> int:
        return len(self.xs)


d = {P(1, "a"): 1, P(3, "a"): 2}
print(d[P(1, "a")], P(3, "a") in d, P(5, "a") in d, len({P(1, "x"), P(1, "x")}), hash(P(4, "")))
v = {V(1, 2): "x", V(1, 3): "y"}
print(v[V(1, 3)], V(2, 2) in v, v.get(V(1, 2)), len({V(1, 1), V(1, 1), V(1, 2)}))
m = {M([1, 2]): 5}
print(m[M([1, 2])], M([2, 1]) in m)
try:
    print(d[P(7, "z")])
except KeyError as e:
    print(e)
