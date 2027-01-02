# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""any() and all() over two loops, of lists whose items have no type when the call is first read."""

ROWS = []
EMPTY = []


def show():
    print(any(x for g in ROWS for x in g), all(x for g in ROWS for x in g))
    print(any(x is not y for g in ROWS for x, y in zip(g, ROWS[0])))
    print(any(x == 3 for g in EMPTY for x in g), all(x == 3 for g in EMPTY for x in g))


show()
ROWS.append([0, "", 5])
show()
ROWS.append([None, 2.5])
show()
