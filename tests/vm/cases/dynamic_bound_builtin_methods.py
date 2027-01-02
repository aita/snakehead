# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A local that names a method of a list, a dict, a set or a text (add = xs.append): the object's type stays, and each
call is of that object's method, whatever the name of the object is bound to later."""


def lists(n):
    xs = list(range(n))
    ins = xs.insert
    pop = xs.pop
    add = xs.append
    ins(1, pop(0))
    add(n)
    kept = xs
    xs = [0]
    add(n + 1)
    try:
        while True:
            pop()
    except IndexError as e:
        print(e)
    ys = [3, 1, 2]
    order = ys.sort
    order(reverse=True)
    return kept, xs, ys


class Bag:
    def __init__(self):
        self.items = []
        self.seen = {}

    def fill(self, n):
        add = self.items.append
        get = self.seen.get
        put = self.seen.setdefault
        for i in range(n):
            add(i * 2)
            put(i % 3, []).append(i)
        self.items = self.items[:2]
        add(99)
        return get(1), get(7), get(7, "none")


def texts(words):
    join = ", ".join
    starts = words[0].startswith
    return join(words), [join([w, "!"]) for w in words], starts("a"), starts(("b", "c"))


def sets(n):
    s = {0}
    add = s.add
    for i in range(n):
        add(i % 3)
    has = s.__contains__
    return sorted(s), has(2), has(5)


# not only called, bound twice, called before it is bound, or used by a function inside: as they stand
def value(xs):
    add = xs.append
    add(1)
    fs = [add]
    fs[0](2)
    return xs


def twice(xs, ys, flag):
    add = xs.append
    if flag:
        add = ys.append
    add(1)
    return xs, ys


def inside(xs):
    add = xs.append

    def more(n):
        add(n)

    more(4)
    (lambda: add(5))()
    return xs


def early(xs):
    for i in range(2):
        if i:
            add(i)
        else:
            add = xs.append
    return xs


def unbound(xs):
    try:
        add(1)
    except UnboundLocalError as e:
        print(e)
    add = xs.append
    add(2)
    return xs


class Named:
    def append(self, x):
        print("append", x)


def own(o):
    add = o.append
    o.append = print
    add("first")
    o.append("second")


print(lists(4))
b = Bag()
print(b.fill(5), b.items, b.seen)
print(texts(["ab", "cd"]), texts(("x",)))
print(sets(5))
print(value([]), twice([], [], True), twice([], [], False), inside([]), early([]), unbound([]))
own(Named())
