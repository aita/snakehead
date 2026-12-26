# snakehead: dynamic
"""== of dataclasses without hints asks each two fields, one object in both too (CPython 3.13's generated __eq__)."""
from dataclasses import dataclass


class Never:
    def __init__(self, x):
        self.x = x

    def __eq__(self, other):
        print('asked', self.x, end='; ')
        return False


@dataclass
class D:
    v: Never
    n: int


@dataclass
class G:
    v: object
    n: object = 1


a = Never(1)
nan = float("nan")
print([D(a, 1)] == [D(a, 1)], D(a, 1) in [D(a, 1)], {"k": D(a, 1)} == {"k": D(a, 1)}, (D(a, 1),) == (D(a, 1),))


def same(x, y):
    return x == y, x != y


print(same(D(a, 1), D(a, 1)), same(G(a), G(a)), same(G(nan), G(nan)), same([G(nan)], [G(nan)]))
g = G(nan)
print(same(g, g), same([g], [g]), [G(a)].index(G(a)) if G(a) in [G(a)] else None)
