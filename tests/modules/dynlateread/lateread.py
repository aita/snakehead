# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A lambda and a nested function that another module calls read a field whose type a later call gives: that read is of an
Any, and the other names keep their types."""
from vec import Vector, first


class Sign:
    def __init__(self, text):
        self.text = text


class Motion:
    def __init__(self, sign, a):
        self.sign = sign
        self.a = a

    def shown(self):
        return self.sign.text + str(self.a)


def shown(motions):
    out = []

    def one(m):
        out.append(m.sign.text)

    motions.each(one)
    motions.each(lambda m: print(m.sign.text, m.a))
    motions.each(lambda m: print(m.shown()))
    print(out)


def later(m):
    def sign_of(x):
        return x.sign.text

    return first(m, sign_of) + first(m, lambda x: x.sign.text)


def main():
    v = Vector()
    shown(v)
    v.push(Motion(Sign("a"), 1))
    v.push(Motion(Sign("b"), 2))
    shown(v)
    print(later(Motion(Sign("c"), 3)))


main()
