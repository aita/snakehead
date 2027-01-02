# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Dicts of any keys in dynamic code: hashed and compared as CPython's (docs/design/microcontroller.md 9.8).
def main():
    d = {1: "a", 2: "b"}
    d[3] = "c"
    print(d, d[1], 2 in d, len(d), list(d.items()), d.get(9, "none"))
    counts = {}
    for c in "abca":
        counts[c] = counts.get(c, 0) + 1
    print(counts, sorted(counts), max(counts, key=counts.get) if False else 0)
    grid = {(0, 0): "x", (1, 2): "y"}
    print(grid[(1, 2)], (0, 0) in grid, {1.0: "f"}[1], {True: 1, 1: 2})
    sq = {n: n * n for n in range(4)}
    print(sq, dict(a=1, b=2), dict([(1, 2), (3, 4)]), dict(sq) == sq)
    del sq[0]
    sq.update({9: 81})
    print(sq, sq.pop(1), sq.setdefault(5, 25), sq, list(sq.keys()), list(sq.values()))
    for k, v in sq.items():
        print(k, v)
    try:
        print(d[99])
    except KeyError as e:
        print("KE", e)
    try:
        bad = {[1]: 2}
    except TypeError as e:
        print("TE", e)
main()
def more():
    g = {(1, 2): 3}
    try:
        g[(5, 6)]
    except KeyError as e:
        print("KE", e)
    try:
        {}["k"]
    except KeyError as e:
        print("KE", e)
more()

# views: keys(), values(), items()
def views():
    d = {"a": 1, "b": 2}
    k = d.keys()
    v = d.values()
    it = d.items()
    print(k, v, it, len(k), "a" in k, 2 in v, ("b", 2) in it, ("b", 3) in it)
    d["c"] = 3
    print(k, len(v), list(it), sorted(k, reverse=True))
    e = {1: "x", (2, 3): "y"}
    print(e.keys(), e.items(), bool({}.keys()))
    for key, val in e.items():
        print(key, val)
    a, b = d.values() if False else (1, 2)
    x, y, z = d.keys()
    print(x, y, z, a, b)
    try:
        hash(k)
    except TypeError as err:
        print("TE", err)
views()
