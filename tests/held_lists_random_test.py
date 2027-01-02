# SPDX-License-Identifier: MIT
"""Random programs of dynamic code whose lists are held under names of other types too, against CPython.

    python tests/held_lists_random_test.py [--seeds A:B] [--cpp] [--keep DIR]

A list that the flow of types finds to hold one type alone is a typed one, and an Any made of it, or of a union with it, holds that very
list (Semantic.Types.held_as_it_is; docs/design/flow-types.md, 17). So what is put into it by any of its names has to fit, or the list is
one of Anys from the start. The programs make lists, keep them in names, fields, lists and dicts beside other values, give them to
functions that ask what they are, change them there, sometimes with a value of another type, and print every one of them after each step.
The register VM runs each; with --cpp the C++ path too.
"""

from __future__ import annotations

import random
import sys

from stored_methods_random_test import main

ITEMS = {"int": ["1", "2", "30"], "str": ["'a'", "'bc'"], "float": ["0.5", "2.0"], "obj": ["Cell(1)", "Cell(5)"],
         "tuple": ["(1, 'a')", "(3, 'zz')", "(2, 'a')"], "nested": ["((1, 2.5), b'x')", "((0, 0.5), b'')"]}
OTHER = ["None", "7", "'text'", "2.5", "(1, 2)", "'zz'", "Cell(9)"]

HEAD = """# snakehead: mode=python
class Cell:
    def __init__(self, n):
        self.n = n

    def __repr__(self):
        return "Cell(%r)" % (self.n,)

    def __eq__(self, other):
        return isinstance(other, Cell) and self.n == other.n


class Box:
    def __init__(self, held):
        self.held = held

    def get(self):
        return self.held


"""

# (what a function without hints does with the value x, and the item or the other value v)
BODIES = [
    "    x.append(v)\n    return x",
    "    if isinstance(x, list):\n        x.append(v)\n        return len(x)\n    return x",
    "    x += [v]\n    return x",
    "    x += v\n    return x",
    "    x[0] = v\n    return x[0]",
    "    x.insert(0, v)\n    return x[-1]",
    "    x.extend([v, v])\n    return x",
    "    y = x\n    y.append(v)\n    return x is y",
    "    return [i for i in x] + [v]",
    "    return x.pop()",
    "    x[1:1] = [v]\n    return x",
    "    return v in x",
    "    return x == [v]",
    "    return x * 2",
    "    b = Box(x)\n    b.get().append(v)\n    return b.held is x",
    "    d = {'k': x, 'other': v}\n    d['k'].append(v)\n    return d",
    "    return x[0] if x else v",
    "    if not x:\n        return v\n    return x",
    "    x.sort()\n    return x",
    "    x[-1] = v\n    return x[0][0]",
    "    return sorted(x), x[0][:1]",
    "    for i in x:\n        if i == v:\n            return i\n    return None",
]


def tried(call: str, pad: str = "") -> str:
    """A statement of its own: a call through a function that takes any arguments would hide the lists from the flow of types"""
    return (f"{pad}try:\n{pad}    print({call})\n"
            f"{pad}except (AttributeError, TypeError, IndexError, ValueError) as e:\n{pad}    print(type(e).__name__)")


def program(seed: int) -> str:
    r = random.Random(seed)
    kinds = r.sample(list(ITEMS), r.randint(1, 3))
    out = [HEAD]
    fns = []
    for i in range(r.randint(2, 6)):
        fns.append(f"f{i}")
        out.append(f"def f{i}(x, v):\n{r.choice(BODIES)}\n\n\n")
    # a function that gives a list or something else
    k = r.choice(kinds)
    out.append(f"def pick(n):\n    if n > 0:\n        return [{', '.join(r.choices(ITEMS[k], k=2))}]\n    return {r.choice(OTHER)}\n\n\n")
    # classes that make their own lists, which the flow of types keeps apart by the object
    for i in range(2):
        out.append(f"class Maker{i}:\n    def __init__(self):\n        self.own = [{', '.join(r.choices(ITEMS[kinds[0]], k=2))}]\n\n"
                   f"    def give(self):\n        return self.own\n\n    def put(self, v):\n        self.own.append(v)\n\n\n")
    names: list[tuple[str, str]] = []
    body = []
    if r.random() < 0.6:
        # each function with each list, made anew, and each value: the shape of a table of cases
        makes = ["lambda: Maker0().own", "lambda: Maker1().give()", "lambda: Box([]).held", f"lambda: {r.choice(OTHER)}", "lambda: pick(1)", "lambda: [Maker0().own, 'q'][0]"]
        body.append(f"for v in [{', '.join([*r.choices(ITEMS[kinds[0]], k=2), *r.sample(OTHER, r.randint(0, 2))])}]:")
        body.append(f"    for make in ({', '.join(r.sample(makes, r.randint(2, 4)))}):")
        body.append(f"        for f in ({', '.join(r.sample(fns, r.randint(1, len(fns))))},):")
        body.append("            x = make()\n" + tried("f(x, v), x", " " * 12) + "\n            print(x)")
    for i in range(r.randint(2, 4)):
        k = r.choice(kinds)
        body.append(f"a{i} = [{', '.join(r.choices(ITEMS[k], k=r.randint(0, 3)))}]")
        names.append((f"a{i}", k))
    first = names[0][0]
    body.append(f"held = Box({first})")
    body.append(f"mixed = [{first}, {r.choice(OTHER)}, {names[-1][0]}]")
    body.append(f"p = pick({r.randint(0, 1)})")
    body.append("q = pick(1)")
    body.append("m0 = Maker0()\nm1 = Maker1()\nm2 = Maker0()")
    names += [("m0.own", kinds[0]), ("m1.give()", kinds[0]), ("m2.own", kinds[0])]
    if r.random() < 0.5:
        body.append(f"either = {r.choice([n for n, _ in names])} if len({first}) > {r.randint(0, 3)} else {r.choice(OTHER)}")
        names.append(("either", r.choice(kinds)))
    names += [("held.held", names[0][1]), ("mixed[0]", names[0][1]), ("p", k), ("q", k), ("held.get()", names[0][1])]
    shown = "print(" + ", ".join(n for n, _ in names[: r.randint(2, 4)]) + ", held.held, mixed, p, q, m0.own, m1.own, m2.own)"
    odd = r.random() < 0.5
    for _ in range(r.randint(4, 12)):
        n, k = r.choice(names)
        v = r.choice(OTHER) if odd and r.random() < 0.15 else r.choice(ITEMS[k])
        what = r.random()
        if what < 0.7:
            body.append(tried(f"{r.choice(fns)}({n}, {v})"))
        elif what < 0.85 and n.isidentifier():
            body.append(tried(f"{n}.append({v})"))
        else:
            m, _ = r.choice(names)
            body.append(f"print({n} is {m}, {n} == {m})")
        body.append(shown)
    return "".join(out) + "\n".join(body) + "\n"


if __name__ == "__main__":
    sys.exit(main(program, __doc__))
