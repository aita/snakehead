# SPDX-License-Identifier: MIT
# snakehead: mode=python
# The index of a place that may be None is evaluated before None raises, and once.
class S:
    def __init__(self):
        self.xs = None

    def fill(self):
        self.xs = [1, 2, 3]
        return self

    @property
    def at(self):
        print("at")
        return 1


class I:
    def __init__(self, v):
        self.v = v

    def __add__(self, o):
        print("add")
        return self.v + o


ONE = I(1)


def by_property(q):
    return q.xs[q.at]


def by_sum(q, a=1, c="x"):
    return q.xs[a + c]


def by_object(q):
    return q.xs[ONE + 1]


def by_unset(q):
    if q.xs is not None and len(q.xs) > 5:
        i = 1
    return q.xs[i]


def by_slice(q, a="a", b=2):
    return q.xs[a * b:b]


def by_loop(q):
    return [q.xs[i] for i in range(2)], q.xs[-1]


def store(q):
    q.xs[q.at] = 5
    return q.xs


def store_sum(q, a=1, c="x"):
    q.xs[a + c] = 1


def change(q):
    q.xs[q.at] += 1
    return q.xs


def change_sum(q, a=1, c="x"):
    q.xs[a + c] += 1


def remove(q):
    del q.xs[q.at]
    return q.xs


def remove_sum(q, a=1, c="x"):
    del q.xs[a + c]


# (By their names: the types that they take are not known then, and what they do is done on Anys.)
def every():
    for name in ("by_property", "by_sum", "by_object", "by_unset", "by_slice", "by_loop", "store", "store_sum", "change", "change_sum", "remove", "remove_sum"):
        f = globals()[name]
        for s in (S(), S().fill()):
            try:
                print(f.__name__, f(s))
            except Exception as e:
                print(f.__name__, type(e).__name__, e)


class N:
    def __init__(self, v):
        self.v = v
        self.l = None
        self.nx = None

    def add(self, x):
        self.l = [x]
        self.nx = x
        return self

    def get(self, x):
        return self.v + x


def at(k):
    return k


def say(x):
    print("argument", x)
    return x


def chain(a):
    return a.l[at(0)].l[at(0)].v


def swapped(q):
    q.xs[0], q.xs[1] = at(q.xs[1]), at(8)
    return q.xs


print(chain(N(1).add(N(2).add(N(3)))), swapped(S().fill()))
n = N(1).add(N(2))
print(n.nx.get(say(3)))
try:
    n.nx.nx.get(say(4))
except AttributeError as e:
    print(e)
loop = N(7)
loop.add(loop)
print(loop.l[at(0)].l[at(0)].l[at(0)].l[at(0)].l[at(0)].l[at(0)].l[at(0)].l[at(0)].l[at(0)].l[at(0)].l[at(0)].l[at(0)].l[at(0)].l[at(0)].l[at(0)].l[at(0)].l[at(0)].l[at(0)].l[at(0)].l[at(0)].l[at(0)].l[at(0)].l[at(0)].l[at(0)].v)
every()
