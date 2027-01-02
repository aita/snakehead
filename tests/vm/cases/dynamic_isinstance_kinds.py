# snakehead: mode=python
# SPDX-License-Identifier: MIT
"""isinstance() of values and types of no known type, many times (compiled code asks a function of its own)."""
from collections import namedtuple


class Plain:
    pass


class Below(Plain):
    pass


Point = namedtuple("Point", "x y")


def kinds(x):
    return (isinstance(x, int), isinstance(x, (str, float)), isinstance(x, Plain), isinstance(x, (int, (list, Below))),
            isinstance(x, tuple), isinstance(x, object), isinstance(x, Point), isinstance(x, dict))


def asked(x, t):
    try:
        return isinstance(x, t)
    except TypeError as e:
        return str(e)


VALUES = [None, True, 1, 1 << 70, 1.5, "a", b"a", [], (), {}, Plain(), Below(), Point(1, 2), int, Plain]
for turn in range(3):
    rows = [(kinds(x), [asked(x, t) for t in (int, str, Plain, Below, (int, Plain), (), 3, "int", (int, 3), (3, int))]) for x in VALUES]
for r in rows:
    print(r)
