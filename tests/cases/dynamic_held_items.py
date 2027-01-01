# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A typed list that is read out of a container that may be None, or by a key that only the run knows, and becomes an
Any: the list itself, not a copy."""


class Holder:
    def __init__(self):
        self.rows = None
        self.names = None

    def fill(self):
        self.rows = [[1, 2], [3]]
        self.names = {"a": [1.5], "b": [2.5]}

    def row(self, i):
        return self.rows[i]

    def name(self, k):
        return self.names[k]


def either(h, which, k):
    return h.row(k) if which else h.name(k)


def main():
    h = Holder()
    try:
        h.row(0)
    except TypeError as e:
        print(e)
    h.fill()
    for which, k in [(True, 0), (False, "a"), (True, 1), (False, "b")]:
        r = either(h, which, k)
        r.append(9)
        r[0] += 1
        print(r, h.rows, h.names, r is either(h, which, k))


main()
