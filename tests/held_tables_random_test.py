# SPDX-License-Identifier: MIT
"""Random programs of dynamic code whose dicts and sets are held under names of other types too, against CPython.

    python tests/held_tables_random_test.py [--seeds A:B] [--cpp] [--keep DIR]

As tests/held_lists_random_test.py of lists: a dict or a set that the flow of types finds to hold one type alone keeps it, and an Any made of it
holds that very one (Semantic.Types.held_as_it_is). On the register VM such a dict is one of dynamic code's (Vmgen.shared_dicts).
"""

from __future__ import annotations

import random
import sys

from held_lists_random_test import tried
from stored_methods_random_test import main

KEYS = {"int": ["1", "2", "30", "-4"], "str": ["'a'", "'bc'", "'d'"], "float": ["0.5", "2.5"], "tuple": ["(1, 'a')", "(2, 'b')"], "bytes": ["b'x'", "b''"]}
VALUES = {"int": ["1", "7"], "str": ["'s'", "'tt'"], "float": ["1.5", "3.0"], "tuple": ["(1, 2.5)", "(0, 0.5)"], "bool": ["True", "False"], "cell": ["Cell(1)", "Cell(2)"],
          "inner": ["{1: 2}", "{3: 4}"], "list": ["[1, 2]", "[3]"]}
OTHER = ["None", "7", "'a'", "2.0", "True", "(1, 'a')", "b'x'", "1"]

HEAD = """# snakehead: mode=python
class Cell:
    def __init__(self, n):
        self.n = n

    def __repr__(self):
        return "Cell(%r)" % (self.n,)


class Box:
    def __init__(self, held):
        self.held = held


def shown(x):
    return sorted(x, key=repr) if isinstance(x, (set, frozenset)) else x


"""

# (d the dict, k a key, v a value, o some other value)
DICTS = [
    "d[{k}]", "d.get({k})", "d.get({o})", "{o} in d", "d[{o}]", "d.get({o}, 'none')", "d.pop({k})", "d.pop({k}, None)", "d.setdefault({k}, {v})", "len(d)", "sorted(d, key=repr)",
    "list(d.items())", "list(d.values())", "[x for x in d]", "d == {d}", "d is {d}", "{{**d}}", "d.update({{{k}: {v}}})", "bool(d)", "d.copy()", "list(reversed(d))",
]
DICT_STATEMENTS = ["d[{k}] = {v}", "del d[{k}]", "d.clear()", "d[{k}] = {v}"]
SETS = ["{o} in d", "{k} in d", "len(d)", "d.add({k})", "d.discard({k})", "d.discard({o})", "d.remove({k})", "shown(d)", "d == {d}", "d is {d}", "shown(d | {{{k}}})", "shown(d & {{{k}}})",
        "d.update([{k}])", "d.issuperset([{k}])", "shown(d.copy())", "bool(d)"]


def program(seed: int) -> str:
    r = random.Random(seed)
    out = [HEAD]
    names: list[tuple[str, str, str, bool]] = []
    for i in range(r.randint(2, 4)):
        k, v = r.choice(list(KEYS)), r.choice(list(VALUES))
        is_set = r.random() < 0.3
        n = f"a{i}"
        if is_set:
            parts = r.sample(KEYS[k], r.randint(1, 2))
            out.append(f"{n} = {{{', '.join(parts)}}}\n")
        else:
            parts = [f"{x}: {r.choice(VALUES[v])}" for x in r.sample(KEYS[k], r.randint(0, 2))]
            out.append(f"{n} = {{{', '.join(parts)}}}\n")
        # under a name that holds something else too, or the field of an object, or an item
        way = r.random()
        if way < 0.35:
            out.append(f"h{i} = [{n}, {r.choice(OTHER)}]\n")
            names.append((f"h{i}[0]", k, v, is_set))
        elif way < 0.6:
            out.append(f"b{i} = Box({n})\nBox({r.choice(OTHER)})\n")
            names.append((f"b{i}.held", k, v, is_set))
        elif way < 0.8:
            out.append(f"def f{i}(x):\n    return {n} if x else {r.choice(OTHER)}\n\n\n")
            names.append((f"f{i}(1)", k, v, is_set))
        names.append((n, k, v, is_set))
    odd = r.random() < 0.3
    out.append(f"keys = [{', '.join(r.sample(OTHER, 4))}]\n")
    for i in range(r.randint(6, 16)):
        n, k, v, is_set = r.choice(names)
        key = r.choice(KEYS[k]) if not (odd and r.random() < 0.15) else r.choice(OTHER)
        value = r.choice(VALUES[v]) if not (odd and r.random() < 0.15) else r.choice(OTHER)
        o = r.choice([*OTHER, f"keys[{r.randint(0, 3)}]"])
        what = {"k": key, "v": value, "o": o, "d": n}
        if is_set or r.random() < 0.65:
            code = r.choice(SETS if is_set else DICTS).format(**what)
            if code.startswith("d"):
                code = n + code[1:]
            code = code.replace("(d ", f"({n} ").replace("(d)", f"({n})").replace("(d,", f"({n},").replace("in d", f"in {n}").replace("**d", f"**{n}").replace("(d.", f"({n}.")
            out.append(tried(code).replace("IndexError,", "IndexError, KeyError,") + "\n")
        else:
            code = r.choice(DICT_STATEMENTS).format(**what).replace("del d", f"del {n}")
            if code.startswith("d"):
                code = n + code[1:] if not code.startswith("del ") else code
            out.append(f"try:\n    {code}\nexcept (KeyError, TypeError) as e:\n    print(type(e).__name__)\n")
        out.append("print(" + ", ".join(f"shown({m[0]})" for m in names) + ")\n")
    return "".join(out)


if __name__ == "__main__":
    sys.exit(main(program, __doc__))
