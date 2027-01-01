# SPDX-License-Identifier: MIT
"""Random classes with descriptors, without hints, compiled as dynamic code and run against CPython.

Each program has a few descriptor classes, with any of __get__, __set__, __delete__ and __set_name__, of their own or a base's, which keep
their value in the object's __dict__, by setattr() or not at all; classes that have some of them in their bodies, one below another; and
functions that read, store, delete and ask for the attributes by name and by computed names, of an object whose class is known or not.
What the compiler decides of them (Syntax.Descriptors: which class a descriptor is of, whether an object's own value is a field) must not show.

    python tests/descriptors_random_test.py [--seeds A:B] [--cpp]
"""

from __future__ import annotations

import random
import sys

from stored_methods_random_test import main

HEAD = '''# snakehead: dynamic


def tries(what):
    try:
        return what()
    except (AttributeError, KeyError) as e:
        return type(e).__name__ + ": " + str(e)


'''
NAMES = ["a", "b", "c"]
VALUES = ["1", "2.5", "'text'", "[1, 2]", "None"]


def program(seed: int) -> str:
    r = random.Random(seed)
    out: list[str] = []
    ds = [f"D{i}" for i in range(r.randint(2, 4))]
    for i, d in enumerate(ds):
        base = r.choice(ds[:i]) if i and r.random() < 0.4 else None
        out += [f"class {d}({base}):" if base else f"class {d}:"]
        have = [m for m, p in (("get", 0.85), ("set", 0.45), ("delete", 0.25), ("name", 0.4)) if r.random() < p]
        keep = r.choice(["dict", "setattr", "not"])
        if not base:
            out += ["    def __init__(self, n):", "        self.n = n", "        self.name = 'unnamed'", "", "    def __repr__(self):", "        return 'descriptor ' + str(self.n)", ""]
        if "name" in have:
            out += ["    def __set_name__(self, owner, name):", "        self.name = name", ""]
        if "get" in have:
            out += ["    def __get__(self, o, owner=None):", "        if o is None:", f"            return ('{d}', self.n, owner.__name__)"]
            if keep == "dict":
                out += [f"        v = o.__dict__['k' + self.name] = ('{d} kept', self.n)", "        return v"]
            elif keep == "setattr" and "set" not in have:
                out += ["        setattr(o, 'k' + self.name, self.n)", f"        return ('{d} set', self.n, type(o).__name__)"]
            else:
                out += [f"        return ('{d}', self.n, type(o).__name__)"]
            out += [""]
        if "set" in have:
            out += ["    def __set__(self, o, v):", f"        print('{d}.__set__', self.n, self.name, v)", "        o.stored = v", ""]
        if "delete" in have:
            out += ["    def __delete__(self, o):", f"        print('{d}.__delete__', self.n)", ""]
        if out[-1].startswith("class"):
            out += ["    pass"]
        out += [""]
    cs = [f"C{i}" for i in range(r.randint(1, 3))]
    for i, c in enumerate(cs):
        base = r.choice(cs[:i]) if i and r.random() < 0.6 else None
        out += [f"class {c}({base}):" if base else f"class {c}:"]
        for n in r.sample(NAMES, r.randint(1, 3)):
            out += [f"    {n} = {r.choice(ds)}({r.randint(1, 9)})"]
        if not base:
            out += ["", "    def __init__(self):", "        self.stored = 0"]
            if r.random() < 0.3:
                out += ["        try:", f"            self.{r.choice(NAMES)} = {r.choice(VALUES)}", "        except AttributeError as e:", "            print(e)"]
        out += ["", ""]
    asks_order = r.random() < 0.3
    asks_dict, deletes = r.random() < 0.5, r.random() < 0.5
    n = lambda: r.choice(NAMES)  # noqa: E731
    fs = []
    for i in range(r.randint(3, 6)):
        ops = []
        for _ in range(r.randint(2, 6)):
            x = n()
            kinds = ["read", "read", "store", "store", "has", "get", "set", "get_named", "set_named"] + ["dict"] * asks_order + ["in_dict", "in_dict"] * asks_dict + ["delete", "del_named"] * deletes
            ops += {
                "read": [f"    print(tries(lambda: o.{x}))"],
                "store": ["    try:", f"        o.{x} = {r.choice(VALUES)}", "    except AttributeError as e:", "        print(e)"],
                "has": [f"    print(hasattr(o, {x!r}))"],
                "get": [f"    print(getattr(o, {x!r}, 'nothing'))"],
                "set": [f"    print(tries(lambda: setattr(o, {x!r}, {r.choice(VALUES)})))"],
                "get_named": [f"    print(tries(lambda: getattr(o, {x!r} + end)))"],
                "set_named": [f"    print(tries(lambda: setattr(o, {x!r} + end, {r.choice(VALUES)})))"],
                "dict": ["    print(sorted(k for k in o.__dict__))"],
                "in_dict": [f"    print({x!r} in o.__dict__, o.__dict__.get({x!r}))"],
                "delete": ["    try:", f"        del o.{x}", "    except AttributeError as e:", "        print(e)"],
                "del_named": [f"    print(tries(lambda: delattr(o, {x!r} + end)))"],
            }[r.choice(kinds)]
        out += [f"def f{i}(o, end):", *ops, "", ""]
        fs.append(f"f{i}")
    first = [line.split()[0] for line in out if line.startswith("    ") and " = D" in line and "(" in line]
    out += [f"print(tries(lambda: {r.choice(cs)}.{r.choice(first)}))" for _ in range(2)]
    known = r.random() < 0.4
    for c in cs[:1] if known else cs:
        out += [f"o = {c}()", "for i in range(3):", *[f"    {f}(o, '')" for f in r.sample(fs, r.randint(2, len(fs)))]]
    if r.random() < 0.3:
        out += ["for o in [" + ", ".join(f"{r.choice(cs)}()" for _ in range(3)) + "] * 40:", f"    {fs[0]}(o, '')"]
    return HEAD + "\n".join(out) + "\n"


if __name__ == "__main__":
    sys.exit(main(program, __doc__))
