# SPDX-License-Identifier: MIT
# snakehead: mode=python
# pickle of objects of dynamic code's classes: attributes set later, class attributes, properties, private names
import pickle
from functools import cached_property


class A:
    kind = "class"
    count = 0

    def __init__(self, a, b=None):
        self.a = a
        if b is not None:
            self.b = b

    @property
    def twice(self):
        return self.a * 2


class Box:
    def __init__(self, v):
        self.v = v


class Private:
    def __init__(self):
        self.__own = 1
        self._mine = 2

    def both(self):
        return self.__own, self._mine


class Cached:
    def __init__(self):
        self.n = 2

    @cached_property
    def square(self):
        return self.n * self.n


class Eq:
    def __init__(self, k):
        self.k = k

    def __eq__(self, other):
        return isinstance(other, Eq) and self.k == other.k

    def __hash__(self):
        return hash(self.k)


def shown(x):
    return type(x).__name__ + " " + str(sorted(vars(x).items(), key=lambda p: p[0]))


def attempt(what, f):
    try:
        print(what, f())
    except (TypeError, pickle.PickleError) as e:
        print(what, type(e).__name__, e)


def main():
    later = A(1)
    later.extra = "x"
    later.more = {1: (2, 3)}
    shared = [1]
    for x in (A(1), A(1, 2.5), later, Box(1), Box("two"), Box(None), Box([Box(1)])):
        for p in (0, 2, 5):
            b = pickle.dumps(x, p)
            y = pickle.loads(b)
            print(len(b), b if p == 5 else "", type(y) is type(x), pickle.dumps(y, p) == b)
    y = pickle.loads(pickle.dumps(later))
    print(shown(y), y.kind, y.twice)
    two = pickle.loads(pickle.dumps([Box(shared), Box(shared), shared]))
    print(two[0].v is two[1].v, two[0].v is two[2])
    d = pickle.loads(pickle.dumps({Eq(1): "one", (Eq(2), 3): Box({Eq(1)})}))
    print(d[Eq(1)], len(d[(Eq(2), 3)].v))
    p = pickle.dumps(Private())
    print(p, pickle.loads(p).both())
    c = Cached()
    attempt("cached", lambda: len(pickle.dumps(c)))
    print(c.square)
    attempt("cached after", lambda: len(pickle.dumps(c)))
    for x in (Cached(), c):
        y = pickle.loads(pickle.dumps(x))
        y.n = 3
        print(y.square)
    attempt("class", lambda: pickle.loads(pickle.dumps(A)) is A)


main()
