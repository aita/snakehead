# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A field and a method of one name: in one class, the field in a base, the method in a base."""


class A:
    def __init__(self, f):
        self.m = f
        self.n, self.k = 1, 2

    def m(self, x=1):
        return "A.m", x

    def n(self):
        return "A.n"

    def go(self):
        return self.m(3), self.n


class B(A):
    def __init__(self):
        self.q = 5

    def q2(self):
        return self.q


class C(B):
    def q(self):
        return "C.q"


a = A(lambda x=1: ("field", x))
print(a.m(), a.go(), a.n, a.k)
b = B()
print(b.m(), b.n(), b.q, b.q2(), b.go()[0])
c = C()
print(c.q, c.q2(), c.m(2))
for o in [a, b, c]:
    print(o.m(9), callable(o.n), getattr(o, "q", None))
