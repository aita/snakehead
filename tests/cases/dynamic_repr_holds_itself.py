# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""tests/cases/repr_holds_itself.py without hints, and with sets: set(...) and frozenset(...)."""


class InList:
    def __init__(self, n):
        self.n = n
        self.items = []

    def __repr__(self):
        return f"L{self.n}({self.items!r})"


class InDict:
    def __init__(self):
        self.by_name = {}

    def __repr__(self):
        return "D(" + repr(self.by_name) + ")"


class InSet:
    def __init__(self):
        self.all = set()
        self.kept = frozenset()

    def __repr__(self):
        return "S(%r, %r)" % (self.all, self.kept)


class Nested:
    def __init__(self):
        self.rows = [[]]

    def __repr__(self):
        return f"N({self.rows})"


class InTuple:
    def __init__(self):
        self.args = ()

    def __repr__(self):
        return f"T({self.args})"


def main():
    a, b = InList(1), InList(2)
    a.items.append(a)
    a.items.append(b)
    b.items.append(a)
    print(a, a.items)
    print(b)
    print([a.items, a.items], InList(3))
    d = InDict()
    d.by_name["self"] = d
    d.by_name["other"] = InDict()
    print(d, d.by_name)
    s = InSet()
    s.all.add(s)
    print(s, s.all)
    s.kept = frozenset([s])
    print(s.kept)
    n = Nested()
    n.rows[0].append(n)
    n.rows.append(n.rows[0])
    print(n, n.rows)
    t = InTuple()
    t.args = (t, InTuple())
    print(t, t.args)


main()
