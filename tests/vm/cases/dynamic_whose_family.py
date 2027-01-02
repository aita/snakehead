# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A method of an object by its name where the method and the one that overrides it give and take objects."""


class Shared:
    def __init__(self, n):
        self.n = n


ONE = Shared(1)
TWO = Shared(2)


class Value:
    def tag(self):
        return ONE

    def same(self, other):
        return other


class Number(Value):
    def tag(self):
        return TWO

    def same(self, other):
        return ONE


class Other:
    pass


def run(things):
    for t in things:
        if not isinstance(t, Other):
            print(t.tag().n)
            print(t.same(TWO).n)


run([Value(), Number(), Other()])
