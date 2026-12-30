# SPDX-License-Identifier: MIT
"""Objects of several classes, in a list, a dict or the branches of an expression: their nearest base."""


class Shape:
    def __init__(self, n):
        self.n = n

    def area(self):
        return 0


class Circle(Shape):
    def area(self):
        return self.n * 3


class Square(Shape):
    def area(self):
        return self.n * self.n


class Big(Square):
    pass


def pick(c, n):
    s = Circle(n) if c else Square(n)
    return s.area()


def ret(c):
    return Square(1) if c else Big(2)


table = {"c": Circle(2), "s": Square(2), "b": Big(9)}
nums = {"a": 0.5, "b": 2.5}
print(pick(True, 2), pick(False, 5), ret(True).area(), ret(False).area())
for k, v in table.items():
    print(k, v.area())


print(nums)


class A:
    def go(self):
        return 1


class B(A):
    def go(self):
        return 2


class C(A):
    pass


def mixed(n):
    ys = []
    ys.append(B())
    ys.append(C())
    if n:
        ys.append(A())
    return sum([y.go() for y in ys])


class Scene:
    def __init__(self):
        self.items = []
        self.names = {}

    def add(self, x):
        self.items.append(x)

    def name(self, k, x):
        self.names[k] = x


def opt(xs):
    out = []
    for x in xs:
        if x > 1:
            out.append(x)
        else:
            out.append(None)
    return out


s = Scene()
s.add(B())
s.add(C())
s.name("b", B())
s.name("c", C())
d = {}
d["x"] = B()
d["y"] = C()
print(mixed(1), len(s.items), [i.go() for i in s.items], len(s.names), len(d), opt([1, 2]))
