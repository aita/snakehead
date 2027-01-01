# snakehead: mode=python
# expect: vars() of a 'Either', whose attributes are not all set in one order, is not supported in dynamic code yet
# expect-line: 23
"""Paths of __init__ that set the attributes in different orders: what vars() lists first is not known, and it says so."""


class Either:
    def __init__(self, k):
        if k:
            self.b = 1
            self.a = 2
        else:
            self.a = 3
            self.b = 4


class Plain:
    def __init__(self):
        self.b = self.a = 1


def names(o):
    return [k for k, v in vars(o).items()]


print(names(Plain()))
print(names(Either(1)), vars(Either(0)))
