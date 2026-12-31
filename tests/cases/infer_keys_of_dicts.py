# SPDX-License-Identifier: MIT
"""Names without hints: what sorted(), min() and max() take of a str, a dict and a set, a method as their key, a
table of None for translate(), a set or a dict put where None was."""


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
