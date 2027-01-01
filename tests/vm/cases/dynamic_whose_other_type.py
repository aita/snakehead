# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Such an attribute given to an object of another class with a value of another type, and to its own with several."""


class C:
    def __init__(self):
        self.num = 0


class D:
    pass


class Holder:
    def __init__(self, o):
        self.o = o


def get(h):
    return h.o.num


def put(h, v):
    h.o.num = v


a, b = Holder(C()), Holder(D())
print(get(a))
put(b, "text")
print(get(b), get(a))
put(a, 2.5)
print(get(a) + 1)
put(a, True)
print(get(a))
