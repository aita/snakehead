# SPDX-License-Identifier: MIT
# get() and pop() of a dict whose values are tuples, held in it as typed words: what they give, a
# tuple or None, and the same of next(), setdefault(), a list's items and nested tuples.
from dataclasses import dataclass


@dataclass(frozen=True)
class P:
    x: int
    y: int


S: dict[int, tuple[int, bool]] = {1: (2, True)}


def main() -> None:
    s = S.get(1)
    if s is not None:
        print(s[0])
    print(S.get(1), S.get(2), S.get(3, (0, False)))
    t: dict[str, tuple[str, float]] = {"a": ("x", 1.5)}
    u = t.get("a")
    if u is not None:
        a, b = u
        print(a, b, u[1] + 1)
    v = t.pop("a", None)
    print(v, t, t.pop("q", None))
    if v is not None:
        print(v[1])
    print(t.setdefault("z", ("s", 2.5))[1], t)
    it = iter([(1, True), (2, False)])
    n = next(it, None)
    if n is not None:
        print(n[0], n[1], n)
    print(next(it, None), next(it, None))
    w: dict[int, int | str] = {1: 5, 2: "b"}
    print(w.get(2, "q"), w.get(3, 9))
    y: dict[int, tuple[int, str] | None] = {1: (1, "a"), 2: None}
    z = y[1]
    if z is not None:
        print(z[1], z[0] + 1)
    print(y[2], y[1], y)
    k: dict[int, tuple[int, tuple[bool, float]]] = {1: (1, (True, 2.5))}
    m = k.get(1)
    if m is not None:
        print(m[1][1], m[1][0], m)
    p: dict[str, P] = {"p": P(1, 2)}
    q = p.get("p")
    if q is not None:
        print(q.x + q.y, q)
    print(p.get("r"), p.pop("p", None))
    l: dict[int, list[tuple[int, bool]]] = {1: [(3, True)]}
    o = l.get(1)
    if o is not None:
        o.append((4, False))
        print(o[0][0] + 1, o[1][1], l)
    d: dict[tuple[int, bool], tuple[bool, int]] = {(1, True): (False, 7)}
    e = d.get((1, True))
    if e is not None:
        print(e[0], e[1] + 1)
    print(d.get((2, True)))
    f: list[tuple[int, bool] | None] = [(1, True), None]
    g = f[0]
    if g is not None:
        print(g[1], g[0], f)
    h: dict[int, float | None] = {1: 1.5, 2: None}
    print(h[1], h[2], h.pop(1))
    aa: dict[int, tuple[list[int], str]] = {1: ([1, 2], "x")}
    bb = aa.get(1)
    if bb is not None:
        bb[0].append(3)
        print(bb[0], aa[1][0], aa)
    cc = aa.pop(1, None)
    if cc is not None:
        print(cc[0][0] + 1, cc)
    print(S.get(1) == (2, True), S.get(9) == None, [S.get(i) for i in (1, 7)])
    for i in (1, 2):
        if (ee := S.get(i)) is not None:
            print(ee[0] + ee[1], ee)


main()
