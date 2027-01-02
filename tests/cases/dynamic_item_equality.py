# snakehead: mode=python
# An object with an __eq__ among numbers, and identity before == in a container.
from dataclasses import dataclass


class K:
    def __init__(self, x):
        self.x = x

    def __repr__(self):
        return f"K{self.x}"

    def __hash__(self):
        return hash(self.x)

    def __eq__(self, other):
        return self.x == (other.x if isinstance(other, K) else other)


class Never:
    def __eq__(self, other):
        return False

    def __hash__(self):
        return 1

    def __lt__(self, other):
        return True


@dataclass
class D:
    a: object


def f():
    pass


def g():
    pass


def main():
    for v in [1, 2.5, True, None, "a", (1, 2)]:
        k = K(v)
        s = {v}
        print(k in s, v in {k}, len({v, k}), len({k, v}), {v: 1}.get(k), {k: 1}.get(v), [v] == [k], [k] == [v], v == k, k == v, k != v, (v,) == (k,))
        s.add(k)
        s.discard(k)
        print(s, {v: 1} == {k: 1}, {v: k} == {v: v}, [v, 3].index(k), [v, v].count(k), k in [v], v in [k], k in {1: v}.values())
    n = Never()
    print({1: n} == {1: n}, [n] == [n], (n, 1) == (n, 1), n == n, n in [n], n in {1: n}.values(), {n} == {n}, n in {n})
    print([1, n] < [1, n, 3], (1, n) < (1, n, 3), [n, 2] < [n, 3], [n].index(n), [n].count(n))
    print(f == g, f == f, f != g, [f] == [g], f in [g], {f} == {f}, len({f, g}))
    x = {1: 2, 3: 4}
    print(x == x, (1, 2) in x.items(), 2 in x.values())


main()
