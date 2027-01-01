# SPDX-License-Identifier: MIT
# snakehead: mode=python
# An attribute set on an object hides the method of its name, also for the calls that the class itself makes.
class Task:
    def __init__(self, n):
        self.n = n

    def total(self):
        return self.n

    def twice(self):
        return self.total() + self.total()


def patch(t, v):
    t.total = lambda: v


a, b = Task(3), Task(4)
patch(a, 7)
print(a.total(), a.twice(), b.total(), b.twice())
setattr(b, "total", lambda: 1.5)
print(b.twice(), Task(5).twice())
f = a.total
print(f())


class Chosen:
    def __init__(self, fast):
        if fast:
            self.run = self.quick

    def run(self):
        return "slow"

    def quick(self):
        return "quick"

    def go(self):
        return self.run()


class Below(Chosen):
    def run(self):
        return "below"


print([x(k).go() for x in (Chosen, Below) for k in (0, 1)], Chosen(1).run())


class Always:
    def __init__(self, f):
        self.step = f
        self.make = f

    def step(self):
        return 1

    @staticmethod
    def make():
        return 2

    def both(self):
        return self.step(), self.make()


print(Always(lambda: 5).both(), Always(len).step([1, 2]), Always.make())


class Sized:
    def __init__(self, n):
        self.size = n

    def show(self):
        return self.size


class Lengthy(Sized):
    def size(self):
        return 5

    def reset(self):
        self.show = lambda: "shown"
        return self


print(Sized(1).show(), Lengthy(2).show(), Lengthy(3).size, Lengthy(4).reset().show())


class Kinds:
    @staticmethod
    def plain():
        return 1

    @classmethod
    def named(cls):
        return cls.__name__

    def __len__(self):
        return 4

    def go(self):
        return self.plain(), self.named(), len(self)


k = Kinds()
k.plain = lambda: 11
k.named = lambda: 12
print(k.go(), Kinds().go(), Kinds.plain(), Kinds.named())


def put(o, name, v):
    setattr(o, name, v)


class Kept:
    def total(self):
        return 1

    def go(self):
        return self.total()


p = Kept()
put(p, "tot" + "als", 2)
print(p.go(), p.totals)


class A:
    def run(self): return "method"
class B(A):
    class run:
        def __init__(self): self.k = 1
        def __repr__(self): return "inner"
def other(self): return "other"
class E(A):
    def __init__(self, f): self.run = f
def go(x): return x.run()
class Base:
    def go(self): return self.take()
    def take(self): return "base"
class K2(Base):
    def __init__(self): self.take = lambda: "k2"
class K3(Base): take = str
print(go(A()), go(B()), go(E(lambda: "field")))
print(Base().go(), K2().go(), K3().go())


class Field(A):
    def __init__(self, f):
        self.held = f
        self.run = self.held


print(go(Field(lambda: "held")))
