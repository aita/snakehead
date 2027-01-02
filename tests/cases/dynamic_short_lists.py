# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""getattr with a default, hasattr, all, any, set, sorted, bytes and {k: v for ...} of short lists and of what changes them."""

from typing import NamedTuple
import enum


class P:
    c = 7

    def __init__(self, x):
        self.x = x

    def m(self):
        return 1

    @property
    def q(self):
        raise AttributeError("no")


class G(P):
    def __getattr__(self, n):
        if n == "z":
            return "zz"
        raise AttributeError(n)


class E(ValueError):
    pass


class N(NamedTuple):
    a: int


class C(enum.Enum):
    R = 1


def look(o):
    out = [
        getattr(o, "x", 0),
        getattr(o, "c", 0),
        getattr(o, "q", 0),
        getattr(o, "z", 0),
        getattr(o, "args", 0),
        getattr(o, "a", 0),
        getattr(o, "name", 0),
        getattr(o, "real", 0),
        getattr(o, "_fields", 0),
        getattr(o, "errno", 0),
    ]
    out.append(
        [
            hasattr(o, "x"),
            hasattr(o, "q"),
            hasattr(o, "z"),
            hasattr(o, "m"),
            hasattr(o, "args"),
            hasattr(o, "add_note"),
            hasattr(o, "count"),
            hasattr(o, "real"),
            hasattr(o, "_fields"),
            hasattr(o, "append"),
            hasattr(o, "value"),
            hasattr(o, "mro"),
        ]
    )
    return out


p = P(1)
q = P(2)
q.z = 5
for r in (1, 2):
    for o in (
        p,
        q,
        G(3),
        E("a", 1),
        OSError(2, "x"),
        N(4),
        C.R,
        5,
        "s",
        [1],
        None,
        {},
        look,
    ):
        print(look(o) if o is not look else look(o)[1:])
q.x = 9
print(look(p))
p.x = 3
print(look(p), look(q))


class B:
    def __init__(self, v, l):
        self.v = v
        self.l = l

    def __bool__(self):
        if self.l is not None:
            self.l.append(self.v)
            self.v += 1
        return self.v < 5


l = []
l.append(B(0, l))
print(all(l), len(l))
print(
    any([0, "", None, [], False, 0.0]),
    any([0, 1]),
    all(()),
    any(()),
    all((1, "a", [])),
    all([1, 2.5, True]),
)


class R:
    def __bool__(self):
        raise KeyError("k")


try:
    any([0, R()])
except KeyError as e:
    print("raised", e)


class H:
    def __init__(self, l):
        self.l = l

    def __hash__(self):
        self.l.clear()
        return 4


l2 = [1, 2, 3, 4]
l2.append(H(l2))
l2.append(9)
print(len(set(l2)), l2)
try:
    set([1, [2]])
except TypeError as e:
    print(e)
for n in (0, 1, 4, 5, 6, 13, 30, 200):
    print(
        list(set([i * 37 % 101 for i in range(n)])),
        list(frozenset(tuple([str(i * 7 % 10) for i in range(n)])))
        == list(set([str(i * 7 % 10) for i in range(n)])),
    )
print(
    set([1, 1.0, True, 2**70, 2**70, -1, -2, "a", "a", (1, 2), (1, 2), None])
    == {1, 2**70, -1, -2, "a", (1, 2), None}
)
print(
    sorted([3, 1, 2]),
    sorted([3, 1, 2], reverse=True),
    sorted([3, True, 1, 0]),
    sorted([2**70, 1, -5]),
    sorted((5, 5, -1, 2**62)),
    sorted([]),
    sorted([2, 1.5]),
    sorted(range(20, 0, -1)),
)
l3 = [4, -2, 9]
l3.sort()
print(l3)
l3.sort(reverse=True)
print(l3)
print(bytes([1, 2, 255]), bytearray([]), bytes(range(40)))
for bad in ([256], [-1], ["a"], [1, 2**80]):
    try:
        bytes(bad)
    except (ValueError, TypeError) as e:
        print(type(e).__name__, e)
xs = [3, 1, 3]
print({k: 1 for k in xs}, {k: str(k) for k in "abca"}, dict())
for n in range(12):
    ys = [(i * 13 - 20) * (1 if i % 2 else 8) for i in range(n)]
    print(list(set(ys)), list(frozenset(ys + ys)), sum(ys), hex(n * 77 - 300), oct(n), bin(-n))
    print(list(set([y % 4 for y in ys])), all(ys), any(ys), tuple(ys) == tuple(list(ys)))
print(sum([2**60, 2**61, 2**62, 2**62, 5]), sum([True, 2]), sum([1, 2.5]), hex(2**70), hex(True), bin(-(2**62)))
print([hex(v) + bin(v) + oct(v) for v in (0, 1, -1, 7, 8, 255, -256, 2**61, -(2**61), 2**63, -(2**64))])
print([bytes(list(range(n)))[-3:] for n in (0, 1, 64, 65, 200)], bytes([True, 2]))
print({k: v for k, v in [(1, 2), (1.0, 3), ("a", 4), ((1, 2), 5), (None, 6)]}, {i % 7: i for i in range(100)})
try:
    print({k: 1 for k in [[1]]})
except TypeError as e:
    print(e)
