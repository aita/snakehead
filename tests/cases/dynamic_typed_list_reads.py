# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What reads a whole list, a slice or an item of one whose element type is written, held by dynamic code."""


class C:
    def __init__(self, n):
        self.n = n

    def __repr__(self):
        return f"C{self.n}"


class T:
    def __init__(self):
        self.ss: list[str] = ["a", "b"]
        self.xs: list[int] = [3, 1, 2]
        self.fs: list[float] = [0.5, 1.5]
        self.cs: list[C] = [C(1), C(2)]


def use(l, n):
    a, b = l
    print(a, b)
    if l:
        print("some", l[n], l[-1], l[0:1], l[::-1], l[n:], l[:n])
    print("%s" % l, "{}".format(l), f"{l!r}", str(l))
    print(
        sum([len(str(x)) for x in l]),
        list(map(str, l)),
        list(zip(l, l)),
        l == l,
        l != [],
        l in [l],
        [l, l],
    )
    print(
        sorted(l, key=str),
        min(l, key=str),
        any(l),
        all(l),
        tuple(l),
        {str(x): x for x in l},
    )
    del l[0]
    print(l, len(l), bool(l))
    del l[0:]
    print(l, len(l), bool(l), not l)


def nums(l):
    print(bytes(l), bytearray(l), set(l), sum(l), max(l), min(l), l < [9], l + l, l * 2)
    x, *rest = l
    print(x, rest)
    ys = [0] * 5
    ys[1:3] = l
    print(ys, isinstance(l, list), type(l).__name__)
    l[1:2] = l
    print(l)


def fail(l):
    raise ValueError(l)


t = T()
print(",".join(t.ss), "".join(t.ss[1:]), "-".join(t.ss + ["c"]))
print("abc".startswith(tuple(t.ss)))
nums(t.xs)
use(t.ss, 1)
use(t.fs, 1)
use(t.cs, 1)
try:
    print(t.xs[9])
except IndexError as e:
    print(e)
try:
    t.xs[9] = 1
except IndexError as e:
    print(e)
t.cs.append(C(5))
try:
    fail(t.cs)
except ValueError as e:
    print(e, repr(e))
