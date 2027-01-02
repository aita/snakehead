# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A class whose objects hold different things, and a class below it: a == b and a + b ask the object of the class below first,
# whatever the one of the class itself holds.


class Base:
    def __init__(self, v):
        self.v = v


class Sub(Base):
    def __eq__(self, other):
        print("Sub.__eq__", self.v)
        return False

    def __add__(self, other):
        return ("Sub.__add__", self.v, other.v)

    def __radd__(self, other):
        return ("Sub.__radd__", self.v, other.v)


class Deep(Sub):
    def __radd__(self, other):
        return ("Deep.__radd__", self.v, other.v)


class Holder:
    def __init__(self, held):
        self.held = held


s = Sub(3)
d = Deep("five")
t = Sub(["six"])
print(s == d, d == s, t == d, s == t)
print(s + d, d + s, t + d)
for x in [Holder(s), Holder(d), Holder(t)]:
    print(x.held.v)
