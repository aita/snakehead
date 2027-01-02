# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A class that is only a base, whose methods every class below has anew (Unreached.replaced), and those that are called all the same."""
from array import array


class Flat:
    def __init__(self, w, h):
        self.width = w
        self.height = h
        self.data = array("d", [0]) * (w * h)

    def __getitem__(self, x_y):
        (x, y) = x_y
        return self.data[y * self.width + x]

    def __setitem__(self, x_y, val):
        (x, y) = x_y
        self.data[y * self.width + x] = val

    def places(self):
        for y in range(self.height):
            for x in range(self.width):
                yield x, y

    def copy_from(self, other):
        self.data[:] = other.data[:]


class Rows(Flat):
    def __init__(self, w, h):
        self.width = w
        self.height = h
        self.data = [array("d", [0]) * w for y in range(h)]

    def __getitem__(self, i):
        if isinstance(i, tuple):
            return self.data[i[1]][i[0]]
        else:
            return self.data[i]

    def __setitem__(self, i, val):
        if isinstance(i, tuple):
            self.data[i[1]][i[0]] = val
        else:
            self.data[i] = val

    def copy_from(self, other):
        for a, b in zip(self.data, other.data):
            a[:] = b


class Shape:
    def __init__(self, n):
        self.n = n

    def area(self):
        return self.n * 10

    def name(self):
        return "shape " + str(self.n)

    def sides(self):
        return self.n + 100


class Square(Shape):
    def area(self):
        return self.n * self.n

    def name(self):
        return "square of " + super().name()

    def sides(self):
        return 4


class Middle(Shape):
    def area(self):
        return self.n / 2


class Low(Middle):
    def name(self):
        return "low"


class Kept:
    def value(self):
        return self.n

    def other(self):
        return self.n + 1


class Half(Kept):
    def __init__(self, n):
        self.n = n

    def value(self):
        return Kept.other(self) * 2


def main():
    a = Rows(3, 3)
    n = 0.5
    for x, y in a.places():
        a[x, y] = n
        n += 1.25
    b = Rows(3, 3)
    b.copy_from(a)
    b[0], b[2] = b[2], b[0]
    for j in range(3):
        for i in range(3):
            b[j][i] -= b[1][i] * b[j][0]
    print([list(r) for r in b.data], a[1, 2], len(a[1]))
    for s in (Square(3), Low(5), Middle(7)):
        print(s.area(), s.name(), s.sides())
    print(Half(2).value(), Half(2).other())


main()
