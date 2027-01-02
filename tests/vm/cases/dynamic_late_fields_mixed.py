# snakehead: mode=python
# Attributes that no __init__ sets, given values of more types than the first: each stays the value it was given
class A:
    def __init__(self, x):
        self.x = x

    def go(self):
        self.p, self.q = self.x, 1
        return self.p


print(A(2).go(), A(True).go())


class B:
    def __init__(self, x):
        self.x = x

    def go(self):
        self.f = self.x
        self.g = self.x * 2
        return self.f, self.g


print(B(2.5).go(), B(2).go())


class C:
    def new(self):
        self.li = []

    def one(self):
        self.li.append(1)


a = C()
a.new()
a.one()
l = a.li
l.append("s")
print(a.li)


class D:
    def go(self):
        self.h3 = "a"


x = D()
x.go()
for n in ["h" + str(3)]:
    setattr(x, n, 5)
print(x.h3)
