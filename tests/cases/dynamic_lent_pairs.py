# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""for pair in zip(a[:-1], a[1:]): d[pair] += 1, a loop that is lent one pair and reads the lists where they are: keys that are kept, a
__missing__ and a __setitem__ that change the lists meanwhile, items without a plain hash, other sequences than lists."""

import collections


def count(words):
    stats = collections.Counter()
    for piece in words:
        for pair in zip(piece[:-1], piece[1:]):
            stats[pair] += 1
    return stats


def twice(words):
    d = collections.defaultdict(int)
    for w in words:
        for p in zip(w, w[1:]):
            d[p] += 2
        for q in zip(w[-3:], w):
            d[q] -= 0.5
    return d


class Odd(dict):
    def __init__(self, items):
        super().__init__()
        self.items_ = items
        self.lost = []

    def __missing__(self, key):
        self.lost.append(key)
        self.items_.append(9)
        self.items_[1] = "changed"
        return count([self.items_[:3], [7, 8, 7, 8]])[7, 8]


class Same:
    """equal to any other, and says so"""

    def __init__(self, n, items):
        self.n = n
        self.items = items

    def __eq__(self, other):
        self.items.clear()
        return isinstance(other, Same)

    def __hash__(self):
        return 5

    def __repr__(self):
        return "S%d" % self.n


def odd(items):
    d = [Odd(items), None][0]
    for pair in zip(items[:-1], items[1:]):
        d[pair] += 1
    return dict(d), d.lost, items


def same(items):
    items.extend([Same(1, items), Same(2, items), Same(3, items), Same(4, items)])
    d = {}
    d[items[0], items[1]] = 0
    for pair in zip(items, items[1:]):
        d[pair] += 1
    return d, items


def live(items, d):
    for pair in zip(items, items[:]):
        d[pair] += 1
    for other in zip(items, items):
        d[other] += 1
    return d, items


class Grows(dict):
    def __missing__(self, key):
        if len(self.list_) < 9:
            self.list_.append(len(self.list_))
        return 0


def growing(items):
    d = [Grows(), None][0]
    d.list_ = items
    for pair in zip(items, items):
        d[pair] += 1
    n = len(d)
    for other in zip(items[1:], items):
        d[other] += 1
    return n, dict(d), items


def known(a, b, c):
    n = {}
    for x in a:
        for y in b:
            n[x, y] = 0
    for q in zip(a[1:], b[:-1]):
        n[q] += 1
    for s in zip(a[-2:], b[c:]):
        n[s] -= 0.5
    return n


def nested(a):
    d = collections.Counter()
    for _ in range(3):
        for pair in zip(a, a[1:]):
            d[pair] += 1
        first = list(d)
    return first, d


def attempt(f, *args):
    try:
        print(f(*args))
    except Exception as e:
        print(type(e).__name__, e)


attempt(count, [b"hello", "abcab", [1, 2, 1, 2], (1, 2), [], [5]])
attempt(count, [[[], []]])
attempt(count, [3])
attempt(twice, [[1, 2, 1, 2], ["a", "b", "a", "b"], [3], [None, True, 1, 1.0, float("inf"), (1, (2, None))]])
attempt(odd, [1, 2, 3, 1, 2])
attempt(same, [])
attempt(live, [1, 2, 3], collections.defaultdict(int))
attempt(growing, [0])
attempt(known, [1, 1, 1], [1, 1, 1], 0)
attempt(known, [1, 1, 1], [1, 1, 2], -5)
attempt(known, "aaa", "aaa", 1)
attempt(known, [1, 2.0, 2], (1, 2, 2, 2), 1)
attempt(known, [1], [2], None)
attempt(known, [1, 2], [3, 4], "x")
attempt(nested, ["x", b"y", "x", b"y", b"y"])
