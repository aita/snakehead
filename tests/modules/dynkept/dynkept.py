# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A list of dynamic code that typed code keeps is a list of its own there: a change of either by dynamic code
# is a TypeError, never a change that the other does not have. So the two are equal after each attempt, as
# in CPython, where they are one list.
import keeper


class Holder:
    def __init__(self, xs: list[int]):
        self.ys = xs

    def twice(self, v):
        q = self.ys
        q.append(v)
        for i in range(2):
            q.append(i)


def loop(xs: list[int]):
    for i in range(3):
        xs.append(i)


def sometimes(xs: list[int], v):
    for i in range(3):
        if i == v:
            xs[0] = i


def attempt(name, f, xs, get):
    try:
        f(get())
    except TypeError:
        pass
    print(name, xs == get(), len(xs) == len(get()))


def iadd(xs):
    xs += [1]


def setitem(xs):
    xs[0] = 7


def setslice(xs):
    xs[0:1] = [8, 9]


def delete(xs):
    del xs[0]


CHANGES = [("append", lambda xs: xs.append(5)), ("sort", lambda xs: xs.sort()), ("pop", lambda xs: xs.pop()),
           ("extend", lambda xs: xs.extend([3])), ("insert", lambda xs: xs.insert(0, 4)), ("reverse", lambda xs: xs.reverse()),
           ("clear", lambda xs: xs.clear()), ("iadd", iadd), ("setitem", setitem), ("setslice", setslice), ("delete", delete),
           ("push", lambda xs: keeper.push(xs, 6)), ("loop", loop), ("sometimes", lambda xs: sometimes(xs, 1)),
           ("__setitem__", lambda xs: xs.__setitem__(0, 7)), ("__delitem__", lambda xs: xs.__delitem__(0))]


def main():
    for name, change in CHANGES:
        a = [[3, 1, 2], "x"][0]
        k = keeper.Keeper(a)
        attempt(name + " field", change, a, lambda: k.xs)
        b = [[3, 1, 2], "x"][0]
        c = keeper.same(b)
        attempt(name + " result", change, b, lambda: c)
        d = [[3, 1, 2], "x"][0]
        e = keeper.pair(d)
        attempt(name + " tuple", change, d, lambda: e[0])
        f = [[3, 1, 2], "x"][0]
        h = Holder(f)
        attempt(name + " holder", change, f, lambda: h.ys)
    g = [[3, 1, 2], "x"][0]
    h = Holder(g)
    try:
        h.twice(4)
    except TypeError:
        pass
    print(g == h.ys)
    # typed code's own list is one list everywhere
    keeper.own().append(3)
    print(keeper.own(), keeper.OWN)
    named = [keeper.own(), "x"][0]
    named.__setitem__(0, 9)
    named.__delitem__(1)
    print(named, keeper.OWN)
    xs: list[int] = [1]
    k = keeper.Keeper(xs)
    try:
        k.xs.append(2)
        keeper.pair(xs)[0].append(3)
    except TypeError:   # (until a list of dynamic code and typed code's are one: language-modes-plan.md, B6)
        pass
    print(xs == k.xs)


main()
