# snakehead: mode=python
"""The short ways of the runtime that dynamic code takes, beside the cases that are not theirs."""

import collections
import itertools
import operator
import statistics
from enum import IntEnum

# translate(): characters dropped, kept, made longer, first met late in a long text
table = str.maketrans({"a": "A", "b": None, "c": "<c>", "d": 0xE9, "z": "Z"})
text = "abcd " * 70 + "z" + "xyz" * 5
out = text.translate(table)
print(len(out), out[:30], out[-20:])
print(
    "".join(chr(c) for c in range(128)).translate({c: None for c in range(0, 128, 2)})
)
print("bbbbbbbbbbbbbbbbb".translate(table) == "", "aé b\U0001f600z".translate(table))

# the hashes of ints about the prime, and the sets of them
p = 2**61 - 1
for n in (
    0,
    1,
    -1,
    -2,
    p - 1,
    p,
    p + 1,
    -p,
    1 - p,
    -p - 1,
    2 * p,
    2**62,
    -(2**62),
    2**64,
):
    print(hash(n), end=" ")
print()
for size in (0, 1, 4, 5, 6, 19, 40, 200):
    xs = [n * 37 % 101 for n in range(size)]
    s = set(xs)
    f = frozenset(xs)
    for n in range(0, size, 3):
        s.discard(n)
    s.update(range(50, 50 + size // 2))
    print(size, len(s), len(f), sum(s), sum(f), s <= f, list(f)[:9], list(s)[:9])
    s.clear()
    s.add(3)
    print(s, f == set(xs), len(f ^ s), len(f | s))


# vars(): each object's own
class P:
    def __init__(self, x):
        self.x = x


one, two = P(1), P(2)
d, e = vars(one), vars(two)
d["y"] = 5
print(d, e, one.y, e.setdefault("w", 7), two.w, len(d), d == e, "y" in e)
d.update(x=9)
print(one.x, two.x, vars(two), e.get("y"))

# slice objects
for of in ([1, 2, 3, 4, 5], (1, 2, 3, 4, 5), "hello", b"hello"):
    for s in (
        slice(1, 3),
        slice(None),
        slice(None, None, -1),
        slice(-2, None),
        slice(9),
    ):
        print(of[s], end=" ")
    print()
for bad in (slice("a"), slice(0, 1, 0)):
    try:
        print([1, 2][bad])
    except (TypeError, ValueError) as err:
        print(type(err).__name__, err)


class Index:
    def __index__(self):
        return 1


three = [[1, 2, 3], "abc", (4, 5, 6)]
print([of[Index()] for of in three])
try:
    print([of[P(1)] for of in three])
except TypeError as err:
    print(err)

# starmap(): tuples and others, what stops it, wrong counts
print(list(itertools.starmap(operator.mul, [(2, 3), [4, 5], (6, 7)])))
print(
    list(itertools.starmap(max, [(2, 3), (4, 5, 9)])),
    list(itertools.starmap(lambda a, b=10: a + b, [(1,), (1, 2)])),
)


def stops(a, b):
    if a == 3:
        raise StopIteration
    return a * b


print(list(itertools.starmap(stops, [(1, 2), (3, 4), (5, 6)])))
try:
    list(itertools.starmap(stops, [(1, 2, 3)]))
except TypeError as err:
    print(err)


# an attribute that may not be set, a class's own, and __getattr__
class Late:
    kind = "class"

    def __init__(self, sets):
        if sets:
            self.late = sets
            self.kind = "own"


class Asks(Late):
    def __getattr__(self, name):
        return "asked " + name


for x in (Late(1), Late(0), Asks(2), Asks(0)):
    try:
        print(x.kind, x.late)
    except AttributeError as err:
        print(err)


# an IntEnum's members beside ints, floats and others
class Level(IntEnum):
    LOW = 1
    HIGH = 2


low, high = Level.LOW, Level.HIGH
print(
    low < high,
    high <= 2,
    low > 1.5,
    2 >= high,
    low + high,
    high * 2.5,
    True < high,
    max(low, high),
)
try:
    print(low < "a")
except TypeError as err:
    print(err)

# counts of values that are the same though not alike, and of those that have no hash
print(
    statistics.mode([1, 1.0, True, 2, 2]),
    statistics.multimode("aabbbbccddddeeffffgg"),
    collections.Counter([1, 1.0, "a", None, None]),
)
for count in (statistics.mode, collections.Counter):
    try:
        count([[1], [1]])
    except TypeError as err:
        print(type(err).__name__)


class Doubling(collections.Counter):
    def __setitem__(self, key, value):
        super().__setitem__(key, value * 2)


print(sorted(Doubling("aab").items()))
print(list(map(stops, [1, 3, 5], [1, 2, 3])))
