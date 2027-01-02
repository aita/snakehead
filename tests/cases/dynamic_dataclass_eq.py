# snakehead: mode=python
"""The == of a dataclass asks its fields one by one, an object that both hold too; containers and
NamedTuples take the same object as equal."""
from typing import Any, NamedTuple
from dataclasses import dataclass
class V:
    def __init__(self, x): self.x = x
    def __eq__(self, o): return False
    def __hash__(self): return self.x
@dataclass(frozen=True)
class P:
    v: Any
    n: Any
@dataclass
class Q:
    v: Any
    n: Any
def f(v, C):
    a, b = C(v, 1), C(v, 1)
    return a == b, a != b, a == a, hash(a) == hash(b) if C is P else 0, [a] == [b], (v,) == (v,), {1: v} == {1: v}, v in [v]
x = 1
x = "a"
for C in (P, Q): print(f(V(3), C))
v = V(4)
print(P(v, 1) in [P(v, 1)], [P(v, 1)] == [P(v, 1)], P((v,), 1) == P((v,), 1), P([v], 1) == P([v], 1))
nan = float("nan")
print(P(nan, 1) == P(nan, 1), Q(nan, 1) != Q(nan, 1), P([nan], 1) == P([nan], 1))
class L:
    def __init__(self, n): self.n = n
    def __eq__(self, o):
        print("eq", self.n)
        return self.n == o.n
print(P(L(1), 1) == P(L(2), 2), P(L(1), 1) == P(L(1), 2), P(L(1), L(2)) == P(L(1), L(2)))
class N(NamedTuple):
    v: Any
    n: Any
v = V(1)
print(N(v, 1) == N(v, 1), N(V(1), 1) == N(V(1), 1), N(1, 2) == N(1.0, 2), N(nan, 1) == N(nan, 1), N(1, 2) == (1, 2), N([v], 2) in [N([v], 2)])
ps = [P(1, 2), P("a", v)]
print(ps == [P(1, 2), P("a", v)], P(1, 2) in ps, P(1, 3) not in ps, P(1, 2) != ps[0], (P(1, 2), 1) == (P(1, 2), 1))
