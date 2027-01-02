# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Functions that the module's top comes to by other ways: a method of a base, a registry, a property, an operator.
def tried(f, *a):
    try:
        print(f(*a))
    except NameError as e:
        print("NameError", e)


class Base:
    def go(self):
        return self.step() + 1


class Deep(Base):
    def step(self):
        return helper(1)


def helper(x):
    return x + V1


def through(o):
    return o.go()


registry = []


def register(f):
    registry.append(f)
    return f


@register
def reg():
    return V2


def runs():
    for f in registry:
        tried(f)


class Prop:
    @property
    def p(self):
        return V3

    def zz(self):
        return V4

    def __eq__(self, o):
        return V5

    def __iter__(self):
        yield V6

    def __call__(self, x=5):
        return V7


tried(through, Deep())
runs()
q = Prop()
tried(getattr, q, "p")
tried(lambda o: o.zz(), q)
tried(lambda o: o == 1, q)
tried(list, q)
tried(q)
gen = (V8 for i in [1])
tried(next, gen)
table = [lambda: V9]
tried(table[0])
V1 = 1
V2 = 2
V3 = 3
V4 = 4
V5 = False
V6 = 6
V7 = 7
V8 = 8
V9 = 9
tried(through, Deep())
runs()
tried(getattr, q, "p")
tried(lambda o: o.zz(), q)
tried(lambda o: o == 1, q)
tried(list, q)
tried(q)
tried(table[0])
