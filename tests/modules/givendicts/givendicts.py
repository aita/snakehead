# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A dict of dynamic code that typed code takes as a dict[str, Any]: one dict for both."""

import givendicts_typed as t


def called(f, d):
    """f a value of any type"""
    return f(d)


def main():
    d = {"a": 1, "gone": 2, "t": "text"}
    print(t.total(d), d)
    t.fill(d, "b")
    print(d, len(d), "b" in d, d["b"])
    d["c"] = 3
    print(t.total(d), t.maybe(d), t.maybe(None), d)
    print(t.missing(d))
    t.ops(d)
    print(d)

    e = {}
    box = t.Box(e)
    box.put("k", e)
    print(e, box.d is e, e["k"] is e)
    e["later"] = 1
    box.put("more", 2)
    del e["k"]
    print(e, box.d, len(box.d), box.d == e)
    print(t.same(e) is e, id(t.same(e)) == id(e))

    f = {"x": 1}
    print(t.meanwhile(f, lambda: f.update(y=2)), f)
    g = f.get
    t.fill(f, "z")
    print(g("z"), f.keys(), list(f.items()), [k for k in reversed(f)])

    # given while it is walked, with a hole before the place
    h = {"p": 1, "q": 2, "r": 3, "s": 4}
    del h["p"]
    seen = []
    for k in h:
        t.same(h)
        seen.append(k)
        h[k] = 0
    print(seen, h)
    it = iter(h.items())
    print(next(it))
    t.same(h)
    print(list(it))

    n = {"s": {"n": 1}}
    print(t.nested(n), n)

    # typed code that only reads leaves the dict as it is
    k = {"a": 1}
    t.total(k)
    k[2] = "two"
    print(k)
    read = {"r": 1}
    print(called(t.total, read))
    read[2] = "two"
    print(read)
    print(t.total({"q": 1}), t.same({"q": 1}))
    m = [d, d]
    t.fill(d, "both")
    print(m[0] is m[1], m[1]["both"], d in m, m.index(d), {**d} == d, d == {**d}, d | {"new": 1} == d)
    s = t.same(e)
    s["from s"] = 1
    e.clear()
    p = {"in": 1}
    box.d = p
    box.put("field", 1)
    p["back"] = 2
    print(p, box.d, t.pair((p, 1)), p)
    print(s, e, bool(e), e.setdefault("a", 1), s, e.pop("a"), s)


main()
