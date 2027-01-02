# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Which operand's method a binary operator of dynamic code asks first: the right one's __radd__ where its
# class derives from the left's and has another one; never where both are of one class.
class A:
    def __add__(self, other):
        print("A.add", end=" ")
        return NotImplemented

    def __radd__(self, other):
        print("A.radd", end=" ")
        return "A.radd"

    def __sub__(self, other):
        return "A.sub"


class Same(A):
    pass


class Own(A):
    def __radd__(self, other):
        print("Own.radd", end=" ")
        return "Own.radd"

    def __rsub__(self, other):
        return "Own.rsub"


class Shy(A):
    def __radd__(self, other):
        print("Shy.radd", end=" ")
        return NotImplemented

    def __rsub__(self, other):
        return NotImplemented


class Other:
    def __radd__(self, other):
        return "Other.radd"


def tried(what, f):
    try:
        print(what, f())
    except TypeError as e:
        print(what, "TypeError", e)


def main():
    vs = [A(), Same(), Own(), Shy(), Other(), 3]
    for a in vs:
        for b in vs:
            names = type(a).__name__ + " " + type(b).__name__
            tried(names + " +", lambda: a + b)
            tried(names + " -", lambda: a - b)


main()
