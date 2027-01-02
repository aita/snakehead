# snakehead: mode=python
# SPDX-License-Identifier: MIT
"""int(x), -x, len(x), == and != of values of no known type at the limits of their fast paths, and the builtins that
compiled code asks by a function of their own, beside a module's own of the same names."""


class Plain:
    pass


class Below(Plain):
    pass


class Equal:
    def __init__(self, k):
        self.k = k

    def __eq__(self, other):
        return other is None or self.k == getattr(other, "k", 0)

    def __hash__(self):
        return 1


class Sized:
    def __len__(self):
        return 3

    def __int__(self):
        return 41

    def __neg__(self):
        return "neg"

    def __index__(self):
        return 2


def attempt(f, *a):
    try:
        return f(*a)
    except (TypeError, ValueError, OverflowError) as e:
        return type(e).__name__


def as_int(x):
    return int(x)


def minus(x):
    return -x


def size(x):
    return len(x)


def equal(a, b):
    return a == b, a != b


def branch(a, b):
    n = 0
    if a == b:
        n += 1
    if a != b:
        n += 2
    while a == b:
        n += 4
        break
    return n


def with_constants(x):
    return x == 1, x != 1, x == 1.5, x != None, x == None, x == "ab", x != True   # noqa: E711, E712


def least(a, b):
    return min(a, b), max(a, b), min(a, b, 3) if a != 'b' and a != (1, 2) else None


def isinstance_of(a, b):
    return "own isinstance"


def counted(a, b=None, c=None):
    if b is None:
        return list(range(a))
    return list(range(a, b)) if c is None else list(range(a, b, c))


def slots(n):
    out = [0] * 5
    for i in range(n):
        out[i % 5] = max(out[i % 5], min(i, 9))
    return out


def own_names():
    def min(a, b):
        return "own min"

    len = lambda x: "own len"   # noqa: E731
    return min(1, 2), len([])


isinstance = None if __name__ == "x" else isinstance_of


def later(which):
    global isinstance
    before = isinstance(1, int)
    if which:
        isinstance = lambda a, b: ("later", a)   # noqa: E731
    return before, isinstance(3, str)


def main():
    top = 1 << 47
    numbers = [0, 1, -1, top - 1, -top, top, 1 << 70, -(1 << 70), 1.5, -0.0, 0.0, 2.0 ** 46, -(2.0 ** 46), 2.0 ** 46 - 1, 1e300,
               float("inf"), float("nan"), True, False]
    others = [None, "", "ab", "a" + "b" * 1, "ac", "é", "e\u0301", b"ab", [], [1], (), (1,), {}, Plain(), Below(), Equal(1), Equal(1), Equal(2), Sized(), int, str]
    short = "".join(["a", "b"])
    everything = numbers + others + [short]
    for turn in range(3):
        rows = []
        for x in everything:
            rows.append([attempt(as_int, x), attempt(minus, x), attempt(size, x)] + [with_constants(x)])
            rows.append([equal(x, y) for y in everything] + [branch(x, y) for y in everything])
        for x in numbers:
            for y in numbers + ["a", None]:
                rows.append(attempt(least, x, y))
        for a in ((3,), (2, 5), (5, 0, -2), (1, 2, 0), (1.5,), ("a",), (True,), (Sized(),), (1, Sized())):
            rows.append(attempt(counted, *a))
        text = [str(r) for r in rows]
        if turn == 0:
            first = text
        assert first == text
    for r in first:
        print(r)
    a, b, c = Plain(), Plain(), Below()
    print([[equal(x, y) for x in (a, b, c, None)] for y in (a, b, c, None)])
    print(slots(100), own_names(), [least("b", "a"), least((1, 2), (1,))])
    for i in range(4):
        print(later(i == 2))


main()
