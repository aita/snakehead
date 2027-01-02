# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A list of tuples that a name of other types holds too: the very list, whose tuples keep their types."""


def rows(k):
    if k == 0:
        return 0
    return table


def add(xs, t):
    xs.append(t)
    return xs


def total(xs):
    n = 0
    for name, size, raw in xs:
        n += size + len(name) + len(raw)
    return n


table = [("a", 1, b"x"), ("bc", 2, b"")]
r = rows(1)
print(r, total(table))
r.append(("d", 4, b"zz"))
print(table, len(r), r == table, r is table)
add(table, ("e", 5, b""))
print(r[-1], r[0][0], r[1:3], total(table))
for t in r:
    print(t[0], t[1] + 1)
r[0] = ("q", 9, b"")
r.sort()
print(table, ("q", 9, b"") in r, r.index(("bc", 2, b"")))
r.pop()
print(len(table), rows(0))
