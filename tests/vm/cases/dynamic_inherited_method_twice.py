# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A method that a class inherits, called twice on an object of it, where a class below has one that gives another kind of value."""


class Box:
    def __init__(self, item):
        self.item = item

    def get(self):
        return self.item


class IntBox(Box):
    pass


class Deep(IntBox):
    def get(self):
        pass


def defaults():
    def g(b=[1]):
        return b

    def unused(a=[2]):
        return a

    return g() is g()


b = IntBox(4)
print(b.get(), Deep(7).get())


def main():
    b = IntBox(4)
    print(b.get())
    print(b.get())


main()
print(defaults())
