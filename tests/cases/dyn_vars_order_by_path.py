# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Attributes that the paths of __init__ set in different orders: where their types are found, vars() lists them as the
# path taken set them


class Either:
    def __init__(self, k):
        if k:
            self.b = 1
            self.a = 2
        else:
            self.a = 3
            self.b = 4


class Tried:
    def __init__(self, s):
        try:
            self.n = int(s)
            self.ok = True
        except ValueError:
            self.ok = False
            self.n = 0


class Below(Either):
    def __init__(self, k):
        if k:
            self.d = 0
            super().__init__(0)
        else:
            super().__init__(1)
            self.d = 1


def names(o):
    return [k for k, v in vars(o).items()]


print(names(Either(1)), names(Either(0)))
print(names(Tried("1")), names(Tried("x")))
print(names(Below(1)), names(Below(0)))
