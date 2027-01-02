# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Pairs of lists whose items have a type, counted (Simplify.lent_pairs): the loop lends one pair, which a dict that keeps it copies."""
from collections import Counter, defaultdict


def count(words: list[list[bytes]]):
    stats = Counter()
    for piece in words:
        for pair in zip(piece[:-1], piece[1:]):
            stats[pair] += 1
    return stats


def spread(xs: list[int], ys: list[str]):
    d = defaultdict(int)
    for pair in zip(xs, ys):
        d[pair] += 2
    for pair in zip(xs[1:3], ys[-2:]):
        d[pair] += 10
    for pair in zip(xs[5:], ys):
        d[pair] += 100
    return dict(d)


class Loud(dict):
    def __missing__(self, key):
        lists[0].append(len(self))
        return 0


lists: list[list[int]] = [[1, 2, 3]]


def changed(xs: list[int]):
    d = Loud()
    for pair in zip(xs, xs[1:]):
        d[pair] += 1
        if len(d) > 6:
            break
    return list(d.items())


def plain(xs: list[int]):
    d = {}
    try:
        for pair in zip(xs, xs):
            d[pair] += 1
    except KeyError as e:
        return repr(e)


words = [[bytes([b]) for b in w.encode()] for w in ("hello", "yellow", "", "a", "lol")]
stats = count(words)
print(sorted(stats.items()), max(stats, key=lambda p: (stats[p], p)))
print(spread([1, 2, 3, 1], ["a", "b", "c", "a"]))
print(changed(lists[0]), lists)
print(plain([4, 5]))
