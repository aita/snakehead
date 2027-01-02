# SPDX-License-Identifier: MIT
# snakehead: mode=python
# The operations whose commonest operands are tested first (an index into bytes, a min of floats, len, truth, `in`, a loop,
# range), over values of every kind: the empty ones, the ends, bools and ints past 64 bits, and objects with methods of their own
import random
from enum import IntEnum


class Seq:
    """Its own container"""

    def __init__(self, xs):
        self.xs = xs

    def __getitem__(self, i):
        return ("item", self.xs[i])

    def __setitem__(self, i, v):
        self.xs[i] = v

    def __len__(self):
        return len(self.xs)

    def __contains__(self, x):
        return x == 7

    def __iter__(self):
        return iter(self.xs)


class Index:
    def __init__(self, i):
        self.i = i

    def __index__(self):
        return self.i

    def __repr__(self):
        return "Index" + str(self.i)


class Level(IntEnum):
    ZERO = 0
    ONE = 1


def item(a, i):
    return a[i]


def store(a, i, v):
    a[i] = v
    return a[i]


def size(a):
    return len(a)


def truth(a):
    return "true" if a else "false"


def within(a, x):
    return x in a


def walk(a):
    out = []
    for x in a:
        out.append(x)
    return out


def grown(a):
    """A list that grows while it is walked"""
    n = 0
    for x in a:
        n += 1
        if n < 5:
            a.append(x)
    return n, a


def least(a, b):
    return min(a, b)


def most(a, b):
    return max(a, b)


def counted(a):
    return list(range(a))


def between(a, b):
    return [i for i in range(a, b)]


def arithmetic(a, b):
    out = []
    for f in [lambda: a * b, lambda: a / b, lambda: a & b, lambda: a | b, lambda: a ^ b, lambda: a >> b, lambda: a % b, lambda: a // b,
              lambda: a + b, lambda: a - b, lambda: a < b, lambda: a >= b, lambda: a == b]:
        out.append(tried(f))
    return out


def shown(x):
    return x.xs if isinstance(x, Seq) else repr(x)


def tried(f):
    try:
        return f()
    except (TypeError, IndexError, KeyError, ValueError, ZeroDivisionError, OverflowError) as e:
        return type(e).__name__ + ": " + str(e)


def containers():
    return [b"", b"abc", bytearray(b""), bytearray(b"xyz"), "", "text", "h\u00e9\u20ac", [], [1, 2.5, "a"], (), (4, None), {}, {0: "zero", 1: 5, "k": 3},
            {1, 2}, Seq([5, 6]), Seq([]), range(3), range(0), 0, 1.5, 0.0, None, True]


KEYS = [0, 1, 2, -1, -3, -4, 7, 2**62, 2**70, True, False, 1.0, "k", "", None, Index(1), Index(-9), Level.ONE]
NUMBERS = [0, 1, -1, 3, 62, 63, 64, 255, 2**62 - 1, 2**62, -(2**62), 2**63, 2**70, True, False, 0.0, -0.0, 0.5, -2.5, 1e300, float("inf"), float("nan")]

BIG = [2**62 - 1, 2**62, 2**63, 2**70, 1e300, float("inf")]


def main():
    for a in containers():
        print("-", shown(a), tried(lambda: size(a)), truth(a), tried(lambda: walk(a)))
        for k in KEYS:
            print(shown(k), tried(lambda: item(a, k)), tried(lambda: within(a, k)), sep=" | ")
    for a in [bytearray(b"abc"), bytearray(), [1, 2, 3], {0: 1}, Seq([1, 2]), b"abc", (1, 2), "abc"]:
        for k in [k for k in KEYS if k != 2**70]:
            for v in [65, 0, 255, 256, -1, True, 2**70, 1.5, "s", None, Index(66)]:
                r = tried(lambda: store(a, k, v))
                print(shown(k), shown(v), shown(r), end="; ")
        print()
    for x in NUMBERS:
        for y in NUMBERS:
            if y not in BIG:   # (a shift of so many is another error's text)
                print(x, y, arithmetic(x, y), tried(lambda: least(x, y)), tried(lambda: most(x, y)))
    for x in [0, 3, -2, True, 1.5, "s", None, Index(2), 2**62]:
        if x != 2**62:
            print(tried(lambda: counted(x)), tried(lambda: between(x, 2)), tried(lambda: between(1, x)))
    print(grown([1, 2]), tried(lambda: len(range(2**62))), tried(lambda: len(range(2**62, 2**62 + 3))))
    rng = random.Random(5)
    total = 0
    all_of = containers() + [bytearray(range(256)), bytes(range(256))]
    for i in range(3000):   # (one place, every kind in turn)
        r = tried(lambda: item(rng.choice(all_of), rng.randrange(-4, 6)))
        total = (total * 31 + len(str(r))) % 1000003
    print(total)


main()
