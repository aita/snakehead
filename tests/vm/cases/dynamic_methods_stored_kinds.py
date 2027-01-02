# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The same of properties, static and class methods, generators and spread arguments; and a field with a method's name."""


class A:
    attr = 1

    def run(self):
        return "A.run"

    def calls(self):
        return self.run()

    def reads(self):
        m = self.run
        return m() if callable(m) else m

    def spread(self, *a, **k):
        return self.args(*a, **k)

    def args(self, *a, **k):
        return a, sorted(k.items())

    @property
    def prop(self):
        return "A.prop"

    def get(self):
        return self.prop, self.attr

    @staticmethod
    def sm(x):
        return "sm", x

    @classmethod
    def cm(cls, x):
        return cls.__name__, x

    def both(self):
        return self.sm(1), self.cm(2)

    def gen(self):
        yield 1

    def walks(self):
        return list(self.gen())


class P(A):

    pass


    prop = "P.prop"
    attr = 2


def other(*a, **k):
    return "other", len(a), a[-1], sorted(k.items())


class R(A):
    args = other
    gen = lambda self: [5, 6]

    def __init__(self):
        self.attr = 8


for o in [A(), P(), R()]:
    print(o.calls(), o.reads(), o.spread(1, 2, x=3), o.get(), o.both(), o.walks())
a = A()
a.sm = other
a.cm = lambda x: ("own cm", x)
print(a.both(), a.sm(3), a.cm(4))
a.args = other
print(a.spread(1, z=2), a.args(5))
setattr(a, "calls", lambda: "set")
print(a.calls())


class Own:
    def __init__(self, f):
        if f:
            self.act = f

    def act(self):
        return "act"

    def go(self):
        return self.act()


print(Own(None).go(), Own(lambda: "field").go(), Own(None).act(), Own(lambda: 5).act())
