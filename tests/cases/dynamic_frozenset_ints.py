# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Frozensets of small ints: &, -, the order tests, min() and max(), and the order of the elements, which a copy keeps."""


class Dice(object):
    def __init__(self, seed):
        self.seed = seed

    def roll(self, n):
        self.seed = (self.seed * 1103515245 + 12345) % 2147483648
        return self.seed // 65536 % n


def some(d, n, top):
    return [d.roll(top) for _ in range(n)]


def told(a, b):
    out = [list(a & b), list(a - b), list(b - a), list(b & a), a <= b, a < b, a >= b, a > b, a == b, a.issubset(b), a.issuperset(b), a.isdisjoint(b)]
    c = a - b
    e = c - (a & b)
    out += [list(c & e), list(c | b), list(frozenset(c)), list(set(c) | {70, 3}), len(c), len(e), e == c, hash(c) == hash(frozenset(list(c)))]
    out += [min(c), max(c), sorted(c)[:3]] if c else ["empty"]
    return out


d = Dice(7)
total = 0
for top in (8, 20, 40, 50, 64, 70, 200):
    for n in (0, 1, 3, 4, 5, 6, 12, 18, 19, 25, 37, 38, 50, 64):
        a = frozenset(some(d, n, top))
        b = frozenset(some(d, d.roll(12), top))
        first = told(a, b)
        again = told(a, b)
        text = repr(first)
        if first != again:
            print("not the same twice", a, b)
        for ch in text:
            total = (total * 31 + ord(ch)) % 1000000007
        if n in (5, 19) and top in (8, 50, 70):
            print(first)
print(total)
whole = frozenset(range(50))
left = whole
for k in range(0, 50, 7):
    left = left - frozenset(range(k, k + 5))
    print(list(left), min(left), max(left), len(left))
for odd in (frozenset([True, 2]), frozenset([1.0, 2]), frozenset(["a", 1]), frozenset([-1, 5]), frozenset([64]), frozenset([1 << 70, 3]), frozenset([None, 0])):
    print([sorted(map(repr, odd & whole)), sorted(map(repr, odd - whole)), len(whole - odd), odd <= whole, whole >= odd, odd < whole])
s = {1, 2, 3}
f = frozenset(s)
s.add(60)
s.discard(1)
print(f <= s, f & s, f - s, s - f, f <= frozenset(s), min(f), min(s))
f &= frozenset([2, 9])
print(f, f - frozenset([2]), f & f, f - f)
try:
    print(min(f - f))
except ValueError as e:
    print("ValueError", e)
print(frozenset([1, 2]) <= frozenset([1, 2, 3]) <= frozenset(range(9)), {frozenset([1, 2]): 5}[frozenset([1, 2, 3]) - frozenset([3])])
