# SPDX-License-Identifier: MIT
# snakehead: mode=python
# As dynamic_index_apart, where every place says which kind of index it has: each class's method is apart for the two, and the
# field that two classes use for values of two types is two fields, so that nothing here is an Any (tests/checks/inferred).
from array import array


class Flat(object):
    def __init__(self, w, h):
        self.width = w
        self.height = h
        self.data = array("d", [0]) * (w * h)

    def __getitem__(self, at):
        x, y = at
        return self.data[y * self.width + x]

    def __setitem__(self, at, v):
        x, y = at
        self.data[y * self.width + x] = v

    def size(self):
        return self.width * self.height


class Rows(Flat):
    def __init__(self, w, h):
        self.width = w
        self.height = h
        self.data = [array("d", [0]) * w for y in range(h)]

    def __getitem__(self, at):
        if isinstance(at, tuple):
            return self.data[at[1]][at[0]]
        else:
            return self.data[at]

    def __setitem__(self, at, v):
        if isinstance(at, tuple):
            self.data[at[1]][at[0]] = v
        else:
            self.data[at] = v

    def copy_from(self, other):
        for a, b in zip(self.data, other.data):
            a[:] = b


class Below(Rows):
    """Its objects have the methods and the fields of the class above."""

    def first(self):
        return self[0][0] + self.data[0][1]


class Early:
    def __init__(self):
        self.pairs = 0
        self.ones = 0

    def __getitem__(self, key):
        self.pairs += 1 if isinstance(key, tuple) else 0
        if not isinstance(key, tuple):
            self.ones += 1
            return "row " + str(key)
        a, b = key
        return a * 100 + b


def fill(m, w, h):
    for y in range(h):
        for x in range(w):
            m[x, y] = x + y * 10.0


def swap(m, i, j):
    m[i], m[j] = m[j], m[i]


def total(m, w, h):
    t = 0.0
    for y in range(h):
        for x in range(w):
            t = t * 0.5 + m[x, y]
    return t


def change(m):
    m[1][0] += 3
    m[1, 1] = m[1, 1] + 4
    x, m[2, 0], (a, b) = 1, 2.5, (3, 4)
    m[len(m[0]) - 2] = m[0]
    return x + a + b


def picks(m, up):
    k = 1 if up else 0
    t = sum([c * 2 for c in m[k]])
    return t + (m[0] if up else m[1])[0] + (m[k, 0] if up else 0.0)


r = Rows(3, 2)
f = Flat(3, 2)
b = Below(3, 2)
fill(r, 3, 2)
fill(f, 3, 2)
b.copy_from(r)
swap(r, 0, 1)
swap(b, 1, 0)
print(total(r, 3, 2), total(f, 3, 2), total(b, 3, 2), change(r), picks(r, True), picks(b, False), f.size(), b.size(), b.first())
print(total(r, 3, 2), r[0] is r[1], r[1][2])
top = r[0]
r[0] = r[1]
r[1] = top
e = Early()
print(e[4], e[5, 6], e[1, 2] + 1, e.pairs, e.ones)
try:
    print(r[7])
except IndexError as ex:
    print(ex)
try:
    print(r[7, 0])
except IndexError as ex:
    print(ex)
