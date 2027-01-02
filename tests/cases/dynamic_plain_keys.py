# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Keys of bytes and of tuples of plain values, in dicts and Counters, beside keys that are equal to them without being of
their type: floats, bools, big ints, named tuples, objects with an __eq__ of their own; and == of such tuples."""
from collections import Counter, namedtuple

Point = namedtuple("Point", "x y")


class Same:
    def __init__(self, n):
        self.n = n

    def __hash__(self):
        return hash(self.n)

    def __eq__(self, other):
        return self.n == (other.n if isinstance(other, Same) else other)


keys = [(1, 2), (1.0, 2), (True, 2), Point(1, 2), (1, "2"), ("1", 2), (b"1", 2), (b"", ""), ("", b""), ((1, 2), 3), ((1, 2.0), 3),
        (2**70, 1), (2.0**70, 1), (-1, -2), (-2, -1), (), ((),), b"", b"a", b"ab", "a", b"abc" * 9, (1, 2, 3), (((((1,),),),),),
        (((((1.0,),),),),), (None, 1), (Same(1), 2), Same((1, 2)), Same(b"a"), 1, 1.0]
d = {}
for i, k in enumerate(keys):
    d[k] = d.get(k, ()) + (i,)
print(list(d.values()))
print([d[k] for k in keys], [k in d for k in keys])
counts = Counter()
for k in keys * 3:
    counts[k] += 1
print(list(counts.values()), counts[(1, 2)], counts[(5, 5)], counts[b"zz"])
print([[1 if a == b else 0 for b in keys] for a in keys][:12])
print((1, 2) != (1, 2), (1, 2) != (1, 2.0), (1, (2, b"x")) == (1, (2, b"x")), (1,) == (1, 2), (b"a",) == ("a",), (float("nan"),) == (1,))
nan = float("nan")
print((nan,) == (nan,), {(nan, 1): 5}[(nan, 1)])
for bad in ((1, [2]), ([],), ({}, 1), bytearray(b"a")):
    try:
        d[bad]
    except TypeError as e:
        print(e)
del d[(1, 2)], d[b"ab"]
print((1.0, 2) in d, b"ab" in d, len(d), d.pop((b"1", 2)), {(1, b"a")} & {(1, b"a"), (2, b"a")})
words = [bytes([i % 7, i % 5]) for i in range(100)]
print(sorted(Counter(zip(words[:-1], words[1:])).items())[:3], max(Counter(words), key=lambda w: (words.count(w), w)))
