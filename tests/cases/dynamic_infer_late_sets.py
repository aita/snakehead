# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""Names without hints: what sorted(), min() and max() take of a str, a dict and a set, a method as their key, a
table of None for translate(), a set or a dict put where None was; the mean of floats, an int
raised to a power that is known when it runs."""
import statistics
from statistics import stdev


def text_f(s):
    return s.translate({ord("a"): None, 98: None})


def text_k(w):
    return "".join(sorted(w))


def text_g(w):
    return sorted(w, reverse=True), sorted(w, key=lambda c: c.lower()), sorted(w, key=str.lower, reverse=True)


def text_h(ws):
    s = set(ws)
    return sorted(s, reverse=True), sorted(s, reverse=False), sorted(s)


print(text_f("abcab"), text_k("hello"), sorted("añb"), sorted(""))
print(text_g("bAc"))
print(text_h(["bb", "a"]))


def keys_f(c):
    return max(c, key=lambda k: c[k])


def keys_g(c):
    return max(c, key=lambda k: c[k]), min(c, key=lambda k: c[k])


def keys_h(c):
    return max(c.keys(), key=lambda k: c[k]), max(c.items(), key=lambda kv: kv[1]), max(c.values())


def keys_i(s):
    return max(s), min(s), max(s, key=lambda x: -ord(x)), max(sorted(set(s)), key=s.count)


def keys_j(c):
    return max(c, key=lambda k: c[k], default="none"), max(c, default="z"), sorted(c, key=lambda k: c[k], reverse=True)


keys_d = {"a": 2, "b": 5}
print(keys_f(keys_d), keys_g(keys_d), keys_h(keys_d), keys_i("hello"), keys_j(keys_d))


class KeysA:
    def __init__(self, w):
        self.w = w

    def score(self, x):
        return x * self.w

    def best(self, xs):
        return sorted(xs, key=self.score), max(xs, key=self.score)


keys_a = KeysA(-1)
print(keys_a.best([1, 3, 2]), sorted([1, 3], key=keys_a.score))


def keys_m(ws):
    freq = {}
    for w in ws:
        freq[w] = freq.get(w, 0) + 1
    return sorted(freq, key=lambda k: freq[k], reverse=True)[:2]


print(keys_m("a b b c c c".split()))


def late_f(xs):
    return statistics.mean(xs)


def late_g(seen=None):
    if seen is None:
        seen = set()
    seen.add("a")
    return len(seen)


def late_d(cache=None):
    if cache is None:
        cache = dict()
    cache["k"] = 1
    return cache["k"]


class LateA:
    def __init__(self):
        self.s = None

    def put(self, x):
        if self.s is None:
            self.s = set()
        self.s.add(x)
        return len(self.s)


def late_h():
    out = None
    for i in range(3):
        if out is None:
            out = set()
        out.add(i)
    return out


late_a = LateA()
print(late_f([1.0, 2.0]), stdev([1.0, 2.0, 4.0]), statistics.median([3.5, 1.0]), late_g(), late_d(), late_a.put(3), late_a.put(3), late_h())


def power_f(n):
    t = 0
    t += 2 ** n
    return t


def power_g(ds):
    t = 0
    for i, d in enumerate(ds):
        t += d * 2 ** i
    return t


class PowerA:
    def __init__(self):
        self.n = 0

    def up(self, k):
        self.n += 2 ** k
        return self.n


print(power_f(3), power_f(-1), power_g([1, 0, 1]))
power_a = PowerA()
print(power_a.up(3), power_a.up(0))


def by_get(d):
    return max(d, key=d.get), sorted(d, key=d.get, reverse=True)


print(by_get(keys_d))
