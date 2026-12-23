"""collections.defaultdict from snakehead's standard modules, against CPython's."""

import collections
from collections import defaultdict, deque


class P:
    def __init__(self) -> None:
        self.n = 0


def seven() -> int:
    return 7


def group(words: list[str]) -> defaultdict[int, list[str]]:
    out: defaultdict[int, list[str]] = defaultdict(list)
    for w in words:
        out[len(w)].append(w)
    return out


def main() -> None:
    d: defaultdict[str, int] = defaultdict(int)
    for ch in "hello":
        d[ch] += 1
    print(d, len(d), list(d), "h" in d, "z" in d, d.get("z"), d["z"], "z" in d)
    g = group(["a", "bb", "cc", "ddd"])
    print(g, g[2], g[9], sorted(g), dict(g))
    before = g[1]
    g[1] += ["x"]
    before.append("y")
    print(g[1], before)
    for k, v in g.items():
        print(k, v)
    for k in g:
        print(k, end=" ")
    print(list(g.values()), list(g.items()))
    s: defaultdict[str, set[int]] = defaultdict(set)
    s["a"].add(1)
    s["a"].add(2)
    print(len(s["a"]), len(s["b"]), sorted(s["a"]))
    f: defaultdict[str, int] = defaultdict(seven)
    f["q"] -= 1
    print(f["q"], f["r"], f == {"q": 6, "r": 7}, f != {"q": 6})
    lam: collections.defaultdict[str, float] = collections.defaultdict(lambda: 1.5)
    print(lam["x"] * 2)
    dd: defaultdict[str, defaultdict[str, int]] = defaultdict(lambda: defaultdict(int))
    dd["a"]["b"] += 5
    print(dd["a"], dd["a"]["b"], len(dd["c"]))
    p: defaultdict[int, P] = defaultdict(P)
    p[1].n += 3
    print(p[1].n, p[2].n, p[1] is p[1])
    q: defaultdict[str, deque[int]] = defaultdict(deque)
    q["a"].append(1)
    q["a"].appendleft(0)
    print(q["a"])
    n: defaultdict[str, int] = defaultdict(None, {"a": 1})
    try:
        print(n["a"], n["b"])
    except KeyError as e:
        print("KeyError", e, n)
    m = defaultdict(int, {"a": 1})
    c = m.copy()
    c["b"] += 1
    print(m, c, m == c, c.pop("a"), c.popitem(), c, c.pop("zz", 3))
    m.update({"k": 3})
    m.setdefault("l", 4)
    del m["a"]
    print(m, m.default_factory is None, m | c)
    k2 = defaultdict(int, [("a", 1), ("b", 2)])
    print(k2, defaultdict(int, a=1, b=2) == k2)
    try:
        del m["nope"]
    except KeyError as e:
        print("KeyError", e)
    try:
        for key in m:
            m[key + "!"]
    except RuntimeError as e2:
        print(e2)
    t: defaultdict[tuple[int, int], str] = defaultdict(str)
    t[1, 2] += "ab"
    print(t)


main()
