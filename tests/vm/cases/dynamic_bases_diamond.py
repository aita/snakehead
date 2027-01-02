# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A diamond: super() and __init__ go by the order of the object's class."""
class A:
    def __init__(self, **kw):
        print("A.init", kw)
        self.a = 1

    def f(self):
        return ["A"]


class B(A):
    def __init__(self, b=0, **kw):
        print("B.init", b)
        super().__init__(**kw)
        self.b = b

    def f(self):
        return ["B"] + super().f()


class C(A):
    def __init__(self, c=0, **kw):
        print("C.init", c)
        super().__init__(**kw)
        self.c = c

    def f(self):
        return ["C"] + super().f()

    def only_c(self):
        return self.f()[0], self.c


class D(B, C):
    def __init__(self, **kw):
        print("D.init")
        super().__init__(**kw)

    def f(self):
        return ["D"] + super().f()


class E(D):
    def f(self):
        return ["E"] + super().f()


class F(C):
    def f(self):
        return ["F"] + super().f()


class G(E, F):
    pass


for x in [A(), B(b=1), C(c=2), D(b=3, c=4), E(b=5), G(b=6, c=7)]:
    print(type(x).__name__, x.f(), isinstance(x, B), isinstance(x, C), isinstance(x, D), isinstance(x, F))
d = D(b=3, c=4)
print(d.a, d.b, d.c, d.only_c())
