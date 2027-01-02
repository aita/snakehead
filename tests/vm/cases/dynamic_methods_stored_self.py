# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A method stored over through a `self` that is no object of the class whose code it is: a static or class method's parameter, a lambda's, a comprehension's or a loop's."""


class A:
    def a(self):
        return "A.a"

    def b(self):
        return "A.b"

    def c(self):
        return "A.c"

    def d(self):
        return "A.d"

    def e(self):
        return "A.e"

    def f(self):
        return "A.f"

    def g(self):
        return "A.g"

    def h(self):
        return "A.h"

    def every(self):
        return [self.a(), self.b(), self.c(), self.d(), self.e(), self.f(), self.g(), self.h()]


class Other:
    @staticmethod
    def a(self, v):
        self.a = v

    @classmethod
    def b(cls, self, v):
        self.b = v

    def c(self, o, v):
        f = lambda self: setattr(self, "c", v)
        f(o)

    def d(self, o, v):
        [setattr(self, "d", v) for self in [o]]

    def e(self, o, v):
        list(setattr(self, "e", v) for self in [o])

    def f(self, o, v):
        for self in [o]:
            self.f = v

    def g(self, o, v):
        def inner(*, self):
            self.g = v

        inner(self=o)

    def h(self, o, v):
        self = o
        self.h = v


def value():
    return "own"


o = A()
print(o.every())
Other.a(o, value)
print(o.every(), o.a())
Other.b(o, value)
print(o.every(), o.b())
Other().c(o, value)
print(o.every(), o.c())
Other().d(o, value)
print(o.every(), o.d())
Other().e(o, value)
print(o.every(), o.e())
Other().f(o, value)
print(o.every(), o.f())
Other().g(o, value)
print(o.every(), o.g())
Other().h(o, value)
print(o.every(), o.h())
print(A().every())
