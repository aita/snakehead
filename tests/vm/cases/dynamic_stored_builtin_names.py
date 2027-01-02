# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Names of methods that lists, dicts, strs and generators have, stored in a class: a value of theirs is called as before."""

class S:
    send = 5
    throw = 6
    close = 7
    append = 8
    get = 9
    sort = 10
    join = 11
    write = 12


def g():
    x = 0
    while x != 9:
        x = yield x
        print("got", x)


def first(k):
    return k


def use(o):
    next(o)
    return o.send(first(4))


a = g()
print(next(a), a.send(3), a.send(first(5)), use(g()))
try:
    a.throw(ValueError(first("e")))
except ValueError as e:
    print(e)
a.close()


def many(xs, d, s):
    xs.append(first(3))
    xs.sort(key=lambda v: first(-v))
    print(xs, d.get(first(1)), d.get(first(2), first("no")), s.join([first("x"), "y"]))


many([1, 2], {1: "one"}, "-")
xs = [5]
xs.append(first(3))
xs.sort(key=lambda v: v, reverse=first(True))
print(xs, {1: 2}.get(first(1)), "-".join([first("x"), "y"]))
