# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
class Base:
    count = 0
    limit = 10
    def __init__(self, v):
        self.v = v
        Base.count += 1
    def value(self):
        return self.v
    def double(self):
        return self.value() * 2
    @classmethod
    def make(cls, v):
        return cls(v)
    @staticmethod
    def helper(x):
        return x + x
    def clone(self):
        return type(self)(self.v)
class Text(Base):
    limit = "ten"
    def value(self):
        return str(self.v)
class Deep(Text):
    def __init__(self, v):
        super().__init__(v)
        self.extra = [v]
    def value(self):
        return super().value() + "!"
class Num(Base):
    limit = 2.5
    def value(self):
        return self.v / 2
objs = [Base(3), Text(3), Deep(3), Num(3), Base("s"), Num(2 ** 70)]
print([o.double() for o in objs], [type(o.clone()).__name__ for o in objs], [o.limit for o in objs], Base.count)
print(Text.make(1).double(), Deep.make(2).extra, Num.make(5).double(), Base.helper(1), Text.helper("a"), objs[2].helper([1]), Base.make.__self__ is Base if False else 0)
def use(o):
    return o.double()
print(use(Base(1)), use(Text(1)), use(Num(1)), use(Deep("x")))
objs[0].value = lambda: [0]
print(use(objs[0]), use(Base(5)))
