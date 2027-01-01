# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Dynamic code compiled to C++, stage 2 (docs/design/microcontroller.md 9.8): tuples, dicts of
# any key, sets in CPython's order, dict views, ranges and iterators through snakehead::dyn.


def pairs():
    t = (1, "a", 2.5)
    a, b, c = t
    print(t, a, b, c, len(t), t[1], t[-1], t[0:2], t + (None,), t * 2, (7,), ())
    print("b" in t, t.count(1), t.index(2.5), t == (1, "a", 2.5), (1, 2) < (1, 3), (2,) > (1, 9))
    x, y = y, x = 3, 4
    print(x, y, "%s-%d" % ("k", 9), divmod(17, 5), divmod(-7.5, 2), isinstance(t, tuple))
    q, r = divmod(23, 4)
    first, second = "hi"
    print(q, r, first, second, round(2.675, 2), round(7.5), round(-3))
    try:
        u, v = [1, 2, 3]
    except ValueError as e:
        print("ValueError:", e)
    try:
        u, v, w = (1,)
    except ValueError as e:
        print("ValueError:", e)


def tables():
    d = {1: "a", (2, 3): "b", 4.0: "c", None: "d", True: "e"}
    print(d, d[1], d[(2, 3)], d[4], d[None], len(d), 1.0 in d, (2, 3) in d)
    d["k"] = [1]
    del d[None]
    print(d.get((9,)), d.pop(4.0), d.setdefault("z", 26), list(d), list(d.values()))
    for k, v in d.items():
        print(k, v, end="; ")
    print()
    keys = d.keys()
    d[5] = 5
    print(keys, len(keys), 5 in keys, d.items(), sorted(["b", "a"], reverse=True))
    counts = {}
    for w in "a b a c b a".split():
        counts[w] = counts.get(w, 0) + 1
    print(counts, {w: n for w, n in counts.items() if n > 1}, dict(zip("xy", [1, 2])), counts == {"a": 3, "b": 2, "c": 1})
    try:
        print({[1]: 2})
    except TypeError as e:
        print("TypeError:", e)
    try:
        print(d[(5, 6)])
    except KeyError as e:
        print("KeyError:", e)


def groups():
    s = {5, 1, 9, 1, 33, 17}
    s.add(2)
    s.discard(9)
    print(s, len(s), 33 in s, 4 not in s, sorted(s), set(), set("aa"), {x % 3 for x in range(10)})
    a = {1, 2, 3, 4}
    b = {3, 4, 5}
    print(a | b, a & b, a - b, a ^ b, a <= b, {3} < a, a.union([10, 11]), a.intersection(b, {4}))
    c = set(range(20))
    c -= {0} if False else set()
    c.difference_update(range(0, 20, 2))
    print(c, c.pop(), c, c.issubset(range(30)), hash((1, 2)) == hash((1, 2)), hash(-1), hash(None) != 0)
    try:
        {[]}
    except TypeError as e:
        print("TypeError:", e)


def walks():
    r = range(2, 20, 3)
    print(r, len(r), r[1], r[-1], 8 in r, 9 in r, list(r), list(range(5, 0, -2)), sum(range(101)))
    for i, ch in enumerate("abc", 1):
        print(i, ch, end=" ")
    for p, q in zip([1, 2, 3], "xy"):
        print(p, q, end=" ")
    print(list(reversed([1, 2, 3])), list(reversed("ab")))
    it = iter([10, 20])
    print(next(it), next(it), next(it, "done"), list(enumerate(["a", "b"])), max([3, 8, 1]), min("bca"))
    n = 0
    if n:
        late = 1
    try:
        print(late)
    except UnboundLocalError as e:
        print("UnboundLocalError:", e)
    words = "to be or not".split()
    print(" ".join(words), ",".join(w.upper() for w in words), [w for w in words if len(w) == 2])


pairs()
tables()
groups()
walks()
