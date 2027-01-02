# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A walk over a dict or a set that typed code takes, or that changes, meanwhile"""


def keep(d: dict[str, int]) -> None:
    d["z"] = 9


def grow(s: set[int]) -> None:
    s.add(77)


def show(it):
    out = []
    try:
        for x in it:
            out.append(x)
    except RuntimeError as e:
        out.append(str(e))
    print(out)


def main():
    d = {"a": 1, "b": 2}
    it = iter(d)
    print(next(it))
    keep(d)
    show(it)
    e = {}
    it = iter(e)
    keep(e)
    show(it)
    s = {1, 2, 3}
    it = iter(s)
    print(next(it))
    grow(s)
    show(it)
    t = set()
    it = iter(t)
    grow(t)
    show(it)
    d = {1: 2, 3: 4}
    show(d.items())
    show(d.values())
    show(reversed(d))
    it = iter(d)
    next(it)
    del d[1]
    d[5] = 6
    show(it)
    it = iter(d)
    d.clear()
    show(it)
    show(frozenset({4}))
    for k in {"p": 1, 2: 3}:
        print(k)


main()
