# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Lists of Any sorted by keys of one plain type and of several: ints of a small range and of a large one, floats with a nan,
strs, and the order of equal keys, forwards and in reverse."""


class Key:
    def __init__(self, n):
        self.n = n

    def __lt__(self, other):
        return self.n < other.n


def pairs(keys, reverse=False):
    given = [(k, i) for i, k in enumerate(keys)]
    given.sort(key=lambda p: p[0], reverse=reverse)
    return given


def summed(given):
    total = 0
    for at, (_, i) in enumerate(given):
        total = (total * 31 + at * i) % 1000003
    return total


ints = [(i * 7919) % 13 - 6 for i in range(200)]
print(sorted(ints)[::20], sorted(ints, reverse=True)[::20])
print(summed(pairs(ints)), summed(pairs(ints, True)))
wide = [(i * 7919) % 10007 * 10**9 for i in range(100)]
print(sorted(wide)[:3], summed(pairs(wide)), summed(pairs(wide, True)))
print(sorted([2**62, -(2**62), 0] * 12)[::9], sorted([2**70, 3, -(2**80), 3]), sorted([True, 0, 2, False]))
print(sorted([1.5, -0.0, 0.0, 1e300, -2.5]), sorted([3, 1.5, 2]))
nan = float("nan")
print(sorted([3.0, nan, 1.0, 2.0, nan, 0.5]), sorted([1.0, nan, 0.0], reverse=True))
text = "the quick brown fox jumps over the lazy dog \u00e9t\u00e9 \U0001f600 \uffff Z"
words = text.split(" ")
print(sorted(words), sorted(words, key=len), sorted(words, reverse=True)[:3])
print(summed(pairs(words)), summed(pairs(words, True)))
print([k.n for k in sorted([Key(3), Key(1), Key(2)])], sorted([[2], [1, 5], [1]]), sorted([]), sorted([4]))
print(sorted(bytes([5, 3, 200, 3] * 10))[::8], sorted([b"b", b"a", b""]))
for bad in ([1, "a"], ["a", 1], [1.5, None], [None, 1]):
    try:
        print(sorted(bad))
    except TypeError as e:
        print(e)
