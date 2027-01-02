# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A dict of python mode whose lists' types are not known when the program is built, given to typed code that changes one of them: the change is seen on both sides,
as CPython has it, or the call is a TypeError and the dict is what it was. Never is it lost without a word."""
import json

import takes


def check(name, f, d, change):
    before = repr(d)
    want = json.loads(json.dumps(d)) if name != "keyed" else {1: list(d[1])}
    n = change(want)
    try:
        got = f(d)
    except TypeError:
        print(name, "ok" if repr(d) == before else "refused, and changed: " + repr(d))
        return
    print(name, "ok" if got == n and repr(d) == repr(want) else "lost: " + repr((got, n, d, want)))


def append(*path):
    def change(d):
        xs = d
        for k in path[:-1]:
            xs = xs[k]
        xs.append(path[-1])
        return len(xs)
    return change


def main():
    for way in ("by name", "as a value"):
        def of(name):
            return getattr(takes, name) if way == "as a value" else None
        print(way)
        if way == "by name":
            check("ints", lambda d: takes.ints(d), json.loads('{"a": [1]}'), append("a", 9))
            check("floats", lambda d: takes.floats(d), json.loads('{"a": [1.5]}'), append("a", 9.0))
            check("strs", lambda d: takes.strs(d), json.loads('{"a": ["q"]}'), append("a", "z"))
            check("nested", lambda d: takes.nested(d), json.loads('{"a": {"b": [1]}}'), append("a", "b", 9))
            check("back", lambda d: takes.back(d), json.loads('{"a": [1]}'), append("a", 9))
            check("keyed", lambda d: takes.keyed(d), {1: json.loads("[1]")}, append(1, 9))
            check("method", lambda d: takes.Takes().ints(d), json.loads('{"a": [1]}'), append("a", 9))
            check("empty", lambda d: takes.ints(d), json.loads('{"a": []}'), append("a", 9))
        else:
            check("ints", of("ints"), json.loads('{"a": [1]}'), append("a", 9))
            check("floats", of("floats"), {"a": [1.5]}, append("a", 9.0))
            check("maybe", of("maybe"), json.loads('{"a": [1]}'), append("a", 9))
            check("either", of("either"), json.loads('{"a": [1]}'), append("a", 9))
            print(of("maybe")(None))
    d = json.loads('{"a": [1, 2]}')
    print("only read:", takes.total(d), takes.copied(d), d)

    def more(d):
        d["a"] += 1
        return d["a"]
    check("numbers", getattr(takes, "one_more"), json.loads('{"a": 1}'), more)


main()
