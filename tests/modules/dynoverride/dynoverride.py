# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Classes of dynamic code whose methods, without hints, override typed ones: a call from typed code
reaches them, their results read as the typed method's; a call from dynamic code passes what they take."""

import bases


class A(bases.Base):
    def ident(self, x):
        return bases.Item(x.n + 1)

    def count(self, n, step=1, more=0):
        return n * step + more

    def name(self, x):
        return "A" + str(x)

    def note(self, text):
        print("A", text)
        return text

    def maybe(self, x):
        return int(x * 2) if x > 1 else None

    @property
    def size(self):
        return 9


class B(A):
    def count(self, n, step=1, more=0):
        return super().count(n, step, more) + 100

    def name(self, x):
        raise ValueError("no name")


class C(bases.Base):
    def ident(self, x):
        return self

    def name(self, x):
        pass


bases.run(A())
a = A()
print(
    a.count(2),
    a.count(2, 3, 4),
    a.count(2, more=9),
    a.ident(bases.Item(3)),
    a.name(1),
    a.note("x"),
    a.maybe(0.5),
    a.size,
)
b = B()
print(b.count(1), b.count(1, 1, more=1), bases.named(b), bases.named(a))
for o in [a, b]:
    print(o.count(3), o.count(3, more=1))
print(getattr(a, "count")(5, more=2), hasattr(a, "count"))
f = b.count
print(f(2, more=1))
print(bases.Base().count(2))
print(C().ident(bases.Item(1)) is None, C().name(3))


class V(bases.U):
    def __init__(self, n):
        self.n = n

    def off(self, k=3, extra=None):
        return self.n

    def __eq__(self, o):
        if self.n == 13:
            raise bases.Bad("eq")
        return isinstance(o, V) and self.n == o.n

    def __hash__(self):
        return self.n

    def __repr__(self):
        return "V%d" % self.n

    def __lt__(self, o):
        return self.n > o.n

    def __add__(self, n):
        return self.n * n


class X(bases.T):
    def pair(self, n):
        return n, "x"

    def names(self):
        return ["x", "y"]

    def off(self):
        return None


u = bases.U()
print(u.off(), u.off(8), u.off(k=9))
bases.show(u)
bases.show(V(4))
bases.same(V(1), V(2))
bases.same(V(13), V(2))
bases.same(u, bases.U())
print(V(1) == V(1), V(1) == 3, V(5).off(1, 2), V(5).off(extra=1), V(1) + 5, V(1) < V(2))
try:
    [u][0].off(1, 2)
except TypeError as e:
    print(e)
try:
    [V(1)][0].off(1, 2, 3)
except TypeError as e:
    print(e)
x = X()
print(x.pair(1), x.names(), x.off())
bases.show(x)
