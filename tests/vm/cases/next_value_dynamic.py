# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The value of the StopIteration that ends next(): what a generator returned, what a __next__ raised."""


def g():
    yield 1
    return 5


def h():
    yield 1


class It:
    def __init__(self):
        self.n = 0

    def __iter__(self):
        return self

    def __next__(self):
        self.n += 1
        if self.n > 1:
            raise StopIteration("end", self.n)
        return self.n


def ends(it):
    print(next(it))
    try:
        next(it)
    except StopIteration as e:
        print(repr(e.value), e.args, repr(e))
    try:
        print(next(it))
    except StopIteration as e:
        print(repr(e.value), e.args)
    print(next(it, "over"))


def through():
    r = yield from g()
    print("r", r)
    return r


ends(g())
ends(h())
ends(It())
ends(iter(It()))
ends(through())
ends(map(str, [1]))
ends(x for x in [1])
ends(iter([1]))
