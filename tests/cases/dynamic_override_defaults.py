# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A call takes the defaults of the method it finds, also where the family's first method has no such parameter."""


class A:
    def label(self):
        return "A"


class B(A):
    def label(self, end="."):
        return "B" + end


class C(B):
    def label(self, end="!"):
        return "C" + end


class D(C):
    def label(self, end="?", *more):
        return "D" + end


def show(s):
    print(s.label())


def of_a(s: A):
    print(s.label())


def of_b(s: B):
    print(s.label(), s.label("-"), s.label(end="+"))


for o in (B(), C(), D()):
    show(o)
    of_a(o)
    of_b(o)
print([x.label() for x in [A(), B(), C(), D()]])
