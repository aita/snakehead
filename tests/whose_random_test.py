# SPDX-License-Identifier: MIT
"""Random programs of dynamic code that read, store and call attributes through values of no known class, against CPython.

    python tests/whose_random_test.py [--seeds A:B] [--cpp] [--keep DIR]

A few classes, some below a common one, share a few names: fields of one type or of several, methods with overrides, a class attribute
or a property now and then. Objects of them, and values of built-in types, go through a field of a holder beside a function without
hints, which uses the names on what it is given (semantic/whose.ml, and the groups of functions of semantic/implicit.ml). The register VM
runs each; with --cpp the C++ path too.
"""

from __future__ import annotations

import random
import sys

from stored_methods_random_test import main

NAMES = ["num", "text", "link", "count", "flag", "rate"]
METHODS = ["step", "take", "pair_up"]
KINDS = {
    "num": ["0", "7", "-3"],
    "text": ["'a'", "'bc'"],
    "link": ["None"],
    "count": ["1", "2"],
    "flag": ["True", "False"],
    "rate": ["0.5", "2.0"],
}
OTHER = ["None", "'other'", "1.25", "[1]", "(1, 2)", "True", "10 ** 20"]

HEAD = """# snakehead: mode=python
class Holder:
    def __init__(self, link, data, fn):
        self.next_one = link
        self.data = data
        self.fn = fn

    def run(self, x):
        return self.fn(x, self.data)


def shown(x):
    if x is None or isinstance(x, (int, float, str, list, tuple)):
        return repr(x)
    return type(x).__name__


def tries(f, *args):
    try:
        return shown(f(*args))
    except (AttributeError, TypeError) as e:
        return type(e).__name__ + ": " + str(e)


"""


def a_class(r: random.Random, name: str, base: str, odd: bool) -> list[str]:
    out = [f"class {name}({base}):" if base else f"class {name}:"]
    fields = r.sample(NAMES, r.randint(0, 4))
    if odd and r.random() < 0.3:
        n = r.choice([n for n in NAMES if n not in fields] or ["extra"])
        if r.random() < 0.5:
            out += [f"    {n} = {r.choice(OTHER)}", ""]
        else:
            out += ["    @property", f"    def {n}(self):", "        return 'got'", ""]
    out += ["    def __init__(self):"]
    out += ["        super().__init__()"] if base else []
    for n in fields:
        value = r.choice(OTHER if odd and r.random() < 0.25 else KINDS[n])
        out += [f"        self.{n} = {value}"]
    out += [] if fields or base else ["        pass"]
    out.append("")
    for m in r.sample(METHODS, r.randint(0, 2)):
        gives = r.choice(["x", "self", "None", "1", *(f"self.{n}" for n in fields)])
        does = r.choice([f"self.{n} = {r.choice(KINDS[n])}" for n in fields] or ["pass"])
        out += [f"    def {m}(self, x, y=2):", f"        {does}", f"        return {gives}", ""]
    return [*out, ""]


def a_use(r: random.Random) -> list[str]:
    n = r.choice(NAMES)
    match r.randint(0, 8):
        case 0 | 1:
            return [f"v = d.{n}"]
        case 2:
            return [f"d.{n} = {r.choice(KINDS[n])}"]
        case 3:
            return ["d.link = x"]
        case 4:
            return [f"d.count {r.choice(['+=', '-=', '*='])} 2"]
        case 5:
            return [f"v = d.{r.choice(METHODS)}(x)"]
        case 6:
            return [f"d.{r.choice(METHODS)}({r.choice(['x', '1', 'd'])}, y=d.{n})"]
        case 7:
            return [f"if d.{n}:", f"    v = d.{r.choice(NAMES)}"]
        case _:
            return [f"d.{n} = d.{r.choice(NAMES)}"]


def program(seed: int) -> str:
    r = random.Random(seed)
    odd = r.random() < 0.5
    out: list[str] = []
    classes: list[str] = []
    if r.random() < 0.6:
        out += ["class Record:", "    pass", "", ""]
        classes.append("Record")
    for name in "ABCD"[: r.randint(2, 4)]:
        base = r.choice([*classes, classes[0], classes[0]]) if classes and r.random() < 0.8 else ""
        out += a_class(r, name, "" if base == "Record" and r.random() < 0.1 else base, odd)
        classes.append(name)
    uses = []
    for k in range(r.randint(2, 5)):
        body = [line for _ in range(r.randint(1, 4)) for line in a_use(r)]
        out += [f"def use{k}(x, d):", "    v = x", *("    " + line for line in body)]
        out += [f"    return {r.choice(['v', 'v', 'd', 'x', f'd.{r.choice(NAMES)}'])}", "", ""]
        uses.append(f"use{k}")
    others = ["1", "None", "'s'", "[1]"] if r.random() < 0.4 else []
    out += ["def all_of():", "    held = None", "    first = " + classes[-1] + "()"]
    for _ in range(r.randint(3, 7)):
        data = r.choice([f"{c}()" for c in classes] * 3 + others)
        out += [f"    held = Holder(held, {data}, {r.choice(uses)})"]
    out += [
        "    while held is not None:",
        f"        print(tries(held.run, first), tries(held.run, {r.choice(['None', 'first', 'first'])}))",
    ]
    out += [f"        print(tries(lambda: held.data.{n}))" for n in r.sample(NAMES, 3)]
    out += ["        held = held.next_one", "", "", "all_of()", ""]
    return HEAD + "\n".join(out)


if __name__ == "__main__":
    sys.exit(main(program, __doc__))
