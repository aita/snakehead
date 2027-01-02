# SPDX-License-Identifier: MIT
# snakehead: mode=python
# An index of two kinds whose branches say more than what they do: a name, a `global` or a yield that stands in one alone holds
# for the whole method, so none of these is made two (Semantic.Apart).
n = "the module's"
c = 0


class Binds(object):
    def __getitem__(self, i):
        if isinstance(i, tuple):
            n = len(i)
        else:
            pass
        return n


class Stores(object):
    def __getitem__(self, i):
        if isinstance(i, tuple):
            global c
            c = 1
            return 0
        c = 2
        return c


class Yields(object):
    def __getitem__(self, i):
        if isinstance(i, tuple):
            return "pair"
        yield i


def tried(f):
    try:
        print(f())
    except NameError as e:
        print(type(e).__name__)


binds = Binds()
tried(lambda: binds[1, 2])
tried(lambda: binds[1])
stores = Stores()
print(stores[1, 2], c)
print(stores[1], c)
yields = Yields()
print(list(yields[1, 2]), list(yields[3]))
