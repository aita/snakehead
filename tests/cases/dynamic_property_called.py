# SPDX-License-Identifier: MIT
# snakehead: mode=python
# o.p(x) where p is a property: what it gives is called, without the object
def add(x, y=1):
    return x + y


class C:
    def __init__(self, n):
        self.n = n

    @property
    def f(self):
        return add

    @property
    def g(self):
        return lambda x: x * self.n


class D(C):
    pass


def main():
    c, d, e1 = [C(3), D(5), C(1)]
    print(c.f(4), c.f(4, 5), c.f(4, y=6), c.g(2), d.g(2))
    try:
        e1.f()
    except TypeError as e:
        print(e)


main()
