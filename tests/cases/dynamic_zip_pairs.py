# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""zip() of two and of more, of lists, tuples and iterators that end apart, that raise and that a loop changes; and a pair
compared with values of every kind."""
from collections import namedtuple


def raising():
    yield 1
    raise ValueError("ended")


def pairs(a, b):
    return list(zip(a, b))


print(pairs([1, 2, 3], (4, 5)), pairs("ab", [1]), pairs([], [1]), pairs(range(3), {"x": 1}), list(zip([1], [2], [3], [4], [5])))
it = iter([1, 2, 3])
print(pairs(it, [9]), list(it), pairs([9], iter("xyz")), list(zip()), list(zip([1, 2])))
for a, b in ((5, [1]), ([1], None)):
    try:
        print(pairs(a, b))
    except TypeError as e:
        print(e)
try:
    print(pairs([1, 2], raising()))
except ValueError as e:
    print(e)
try:
    print(list(zip([1, 2], [3], strict=True)))
except ValueError as e:
    print(e)
xs = [1, 2, 3]
for a, b in zip(xs, xs):
    if len(xs) < 6:
        xs.append(a * 10)
    print(a, b, end=" ")
print()


Two = namedtuple("Two", "x y")


class Odd:
    def __eq__(self, other):
        return other == 2


def same(a, b, c):
    return (a, b) == c, (a, b) != c, c == (a, b)


for c in ((1, 2), (1, 2.0), (1, "2"), (1,), (1, 2, 3), [1, 2], None, 3, Two(1, 2), (Odd(), Odd()), (True, 2), "ab"):
    print(same(1, 2, c), same(1.0, Odd(), c), same("1", b"2", c))
