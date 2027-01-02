# snakehead: mode=python
# d | e of two dicts, and the number of __hash__ calls of a dict's and a set's methods.
from dataclasses import dataclass


@dataclass(frozen=True)
class P:
    a: object
    b: int


class K:
    def __init__(self, x):
        self.x = x

    def __repr__(self):
        return f"K{self.x}"

    def __hash__(self):
        LOG.append(self.x)
        return self.x % 4

    def __eq__(self, other):
        LOG.append((self.x, other.x))
        return self.x == other.x


LOG = []


def show(what, value):
    print(what, value, LOG)
    LOG.clear()


def main():
    a = {1: 2, "x": 3}
    b = {3: 4, 1: 5}
    print(a | b, b | a, a, b, a | a)
    try:
        print(a | 3)
    except TypeError as err:
        print(err)
    d = {K(1): 1, K(5): 5, K(2): 2}
    e = {K(5): 6, K(7): 7}
    show("made", d)
    show("|", d | e)
    show("pop", d.pop(K(5)))
    show("pop default", d.pop(K(9), None))
    show("setdefault", d.setdefault(K(6), 0))
    show("==", d == {K(1): 1, K(2): 2, K(6): 0})
    d.update(e)
    show("update", d)
    del d[K(7)]
    show("del", d)
    show("popitem", d.popitem())
    try:
        del {}[K(3)]
    except KeyError as err:
        show("del of an empty dict", repr(err))
    s = {K(1), K(5), K(9)}
    t = {K(9), K(2), K(1)}
    show("isdisjoint", s.isdisjoint(t))
    show("s == s", s == s)
    show("s != s", s != s)
    print({P(i, i) for i in range(9)})


main()
