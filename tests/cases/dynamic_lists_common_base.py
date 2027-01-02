# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A list that gets objects of two classes, the one below the other or both below a third: a list of the class
# they share, whichever comes first, not of the last one's.
class Item:
    def __init__(self, n):
        self.n = n

    def step(self, n):
        return self.n + n


class Special(Item):
    def step(self, n):
        return self.n * 2 + n


class Other(Item):
    def step(self, n):
        return self.n * 3 + n


class Apart:
    def __init__(self, n):
        self.n = n

    def step(self, n):
        return self.n * 5 + n


def poke(o, name):
    return getattr(o, name)


def base_first(n):
    items = []
    for i in range(n):
        if i % 2 == 0:
            items.append(Item(i))
        else:
            items.append(Special(i))
    poke(items[0], "n" if n else "m")
    return [x.step(1) for x in items]


def base_last(n):
    items = []
    items.append(Special(n))
    items.append(Item(n))
    poke(items[0], "n" if n else "m")
    return [x.step(1) for x in items]


def siblings(n):
    items = []
    items.append(Special(n))
    items.append(Other(n))
    poke(items[1], "n" if n else "m")
    return [x.step(1) for x in items]


def unrelated(n):
    items = []
    items.append(Special(n))
    items.append(Apart(n))
    poke(items[1], "n" if n else "m")
    return [x.step(1) for x in items]


print(base_first(5), base_last(2), siblings(3), unrelated(4))
