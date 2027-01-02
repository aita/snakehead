# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""isinstance(x, T), type(x) and built-in types as values, of every kind of x."""
import collections
import enum


class Plain:
    pass


Two = collections.namedtuple("Two", ["a", "b"])


class Pair(Two):
    pass


class Below(Pair):
    pass


class Colour(enum.IntEnum):
    RED = 1


class Word(enum.StrEnum):
    YES = "yes"


Point = collections.namedtuple("Point", "x y")


def values():
    yield from [None, True, 0, 1 << 80, 1.5, "s", b"b", bytearray(b"c"), (), (1, 2), [], [1], {}, {"k": 1}, {1: 2}]
    yield from [set(), {1}, frozenset([1]), range(3), Plain(), Pair(1, 2), Below(3, 4), Point(5, 6), Colour.RED, Word.YES]
    yield from [collections.OrderedDict(), collections.defaultdict(int), collections.Counter("aab"), collections.deque([1])]
    yield from [int, tuple, Plain, Pair, values, ValueError("x"), {}.keys()]


def asked(x):
    answers = [isinstance(x, tuple), isinstance(x, dict), isinstance(x, list), isinstance(x, set), isinstance(x, frozenset)]
    answers += [isinstance(x, range), isinstance(x, bytes), isinstance(x, bytearray), isinstance(x, type), isinstance(x, object)]
    answers += [isinstance(x, int), isinstance(x, str), isinstance(x, float), isinstance(x, bool)]
    return "".join("01"[a] for a in answers)


def exactly(x):
    t = type(x)
    found = [n for n, k in [("int", int), ("str", str), ("float", float), ("bool", bool), ("tuple", tuple), ("list", list), ("dict", dict),
                            ("set", set), ("frozenset", frozenset), ("bytes", bytes), ("bytearray", bytearray), ("range", range), ("type", type),
                            ("NoneType", type(None))] if t is k]
    return t.__name__, found


def main():
    for x in values():
        name, found = exactly(x)
        print(asked(x), name, found)
    g = (i for i in range(3))
    print(isinstance(g, tuple), type(g).__name__, next(g))
    kinds = {int: "int", str: "str", tuple: "tuple"}
    print([kinds.get(type(x), "?") for x in [1, "a", (), [], True]])
    print(isinstance((1, 2), (list, tuple)), isinstance([], (dict, tuple)))


main()
