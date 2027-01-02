# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A base's method that a field, a class attribute or a nearer class's method hides
def f(x):
    return ("f", x)


class A:
    def get(self, a=0):
        return ("A.get", a)

    def __len__(self):
        return 3


class Field(A):
    def __init__(self):
        self.get = f


class Late(A):
    """A field that some objects have"""

    def __init__(self, own):
        if own:
            self.get = f


class Attr(A):
    get = 5


class Again(Attr):
    def get(self, a=0):
        return ("Again.get", a)


class Below(Attr):
    pass


def call(o):
    return o.get(1)


def keyword(o):
    return o.get(a=1)


def spread(o, *xs):
    return o.get(*xs)


def named(o):
    return getattr(o, "g" + "et")(3)


def value(o):
    return type(o.get).__name__


def size(o):
    return len(o)


def main():
    kinds = [A(), Field(), Late(True), Late(False), Attr(), Again(), Below()]
    for turn in range(3):
        for o in kinds:
            for g in [call, keyword, spread, named, value, size]:
                try:
                    print(type(o).__name__, g.__name__, g(o))
                except TypeError as e:
                    print(type(o).__name__, g.__name__, e)
    n = 0
    for i in range(400):   # (one place, hot)
        for o in kinds[:3]:
            n += len(call(o)[0])
    print(n)


main()
