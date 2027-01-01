"""Methods whose parameters, defaults and results differ from the overridden one's."""


# snakehead: mode=python
class Base:
    def f(self, x):
        return 1

    def g(self, x):
        return x

    def h(self, x=1):
        pass

    def go(self):
        print(self.f(2), self.g(3), self.h(), self.h(5))


class A(Base):
    def f(self, y):
        return "x"

    def g(self, x, more=2):
        return [x, more]

    def h(self, x=7):
        return x


class B(Base):
    def f(self, x):
        return 9

    def g(self, x):
        return x + 1

    def h(self, x=1):
        print("h", x)


class C(A):
    def f(self, y):
        return super().f(y) + "c"

    def h(self, x=8):
        super().h(x)


for o in (Base(), A(), B(), C()):
    o.go()
    print(o.f(1), o.g(2), o.h())
