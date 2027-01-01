# SPDX-License-Identifier: MIT
"""Dicts with the types of a hint of the program's (../given_dicts.py): the same object on both sides."""
import given_dicts as api


def attempt(name, f):
    try:
        print(name, f())
    except (TypeError, KeyError) as e:
        print(name, type(e).__name__, e)


def main():
    attempt("total", lambda: api.total({"a": 1, "b": 2}))
    attempt("total made", lambda: api.total(dict(a=1, b=5)))
    attempt("total comp", lambda: api.total({str(i): i for i in range(10)}))
    attempt("empty", lambda: api.total({}))
    attempt("names", lambda: api.names({1: "a", 2: "b"}))
    c = api.counts(["a", "b", "a"])
    print(c, c["a"], c.get("z"), c.get("z", 0), len(c), "a" in c, list(c), sorted(c.items()), c == {"a": 2, "b": 1})
    c["n"] = 7
    c.update({"m": 8})
    c.setdefault("s", 9)
    c |= {"o": 10}
    print(c.pop("a"), c, sum(c.values()), api.total(c))
    del c["n"]
    for k, v in c.items():
        print(k, v)
    print({**c, "e": 1}, c.copy(), bool(c), max(c, key=c.get))
    b = api.by_id()
    print(b[1].name, b[2].price, sorted(b))
    b[3] = api.Item("egg", 0.5)
    print({k: v.name for k, v in b.items()})
    s = api.Store()
    s.stock["tea"] += 1
    s.stock["pie"] = 2
    s.items["x"] = api.Item("x", 1.5)
    s.show()
    mine = {"k": 1}
    s.keep(mine)
    s.bump()
    mine["l"] = 5
    s.bump()
    print(mine, s.kept, s.kept is mine)
    s.show()
    s.tag({"a": ["1", "2"], "b": ["3"]})
    s.tag({"a": ["4"]})
    print(s.tags, s.tags["a"][0])
    s.tags["a"].append("mine")
    s.tags["c"] = ["see"]
    s.show()
    t = {"a": ["0"]}
    s.take_tags(t)
    print(t, s.tags is t)
    s.show()
    d = {}
    api.fill(d)
    print(d)
    print(api.nested({"a": {"x": 1}, "b": {"y": 2, "z": 3}}), api.tabled()["p"]["q"])
    api.prices["jam"] = 4.0
    api.groups["b"] = ["y"]
    api.groups["a"].append("z")
    api.show()
    print(api.prices, api.groups)
