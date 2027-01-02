# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Objects of dynamic classes below a typed one, which have a value of their own over its method: typed code calls it too."""
from tb import T, use


class D(T):
    class run:
        def __repr__(self):
            return "nested"


class E(T):
    pass


class F(T):
    def __init__(self, n):
        setattr(self, n, lambda: "computed")

    def later(self):
        o = self
        o.run = lambda: "later"




d = E()
print(use(d), d.go())
d.run = lambda: "out"
print(d.run(), use(d), d.go())
f = F("run")
print(f.run(), use(f), f.go())
g = F("other")
print(g.run(), use(g), g.go())
g.later()
print(g.run(), use(g), g.go(), g.other())
# (typed code says that it returns a str)
print(use(T()), type(D().run()).__name__)


class A:
    def run(self):
        return "A.run"


class B(A):
    class run:
        pass


x = B().run()
print(type(x) is str, isinstance(x, B.run))
