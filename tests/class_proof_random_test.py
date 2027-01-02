# SPDX-License-Identifier: MIT
"""Random programs that try to make a proof of an object's class wrong, against CPython.

    python tests/class_proof_random_test.py [--seeds A:B] [--cpp] [--keep DIR]

Where one class of the program has an attribute, code that has read it takes the object for one of that class and uses its fields with
no test (Check_attributes.prove): a wrong proof reads another object's memory. Here classes of other layouts below one base share functions that read
such a name and then use other fields, and something of the program may give the name to an object of another class: a store by another
function, by setattr() with the name or a computed one, into the object's __dict__, on its class, on what a copy is made of, before or after the reads were seen, in the same module, in one
it imports or in one that imports it; a class that comes later; a class attribute or a property. The register VM runs each; with --cpp
the C++ path too.
"""

from __future__ import annotations

import random
import sys

from stored_methods_random_test import main

OWN = {
    "A": ["only_a", "deep_a"],
    "B": ["only_b", "deep_b"],
    "C": ["only_c", "deep_c"],
}
SHARED = ["size", "label", "next_one"]
VALUES = {
    "only": ["1", "2", "7"],
    "deep": ["0.5", "2.5"],
    "size": ["3", "11"],
    "label": ["'s'", "'long label'"],
    "next": ["None", "self"],
}

LIB = """# snakehead: mode=python
class Record:
    def kind(self):
        return type(self).__name__


def named(x):
    return x.kind() if isinstance(x, Record) else x


"""

HELPERS = """class Holder:
    def __init__(self, data, other, fn):
        self.data = data
        self.other = other
        self.fn = fn

    def run(self, x):
        try:
            self.fn(x, self.data, self.other)
        except AttributeError as e:
            print(e)


"""


def value(r: random.Random, name: str) -> str:
    v = r.choice(VALUES[name.split("_")[0]])
    return "None" if v == "self" else v


def a_class(r: random.Random, name: str, base: str) -> list[str]:
    out = [
        f"class {name}({base}):",
        "    def __init__(self):",
        "        super().__init__()",
    ]
    # (other fields in another order in each: a field read through a wrong class is another one)
    fields = [*r.sample(SHARED, r.randint(0, 3)), *OWN[name]]
    r.shuffle(fields)
    out += [f"        self.{n} = {value(r, n)}" for n in fields]
    out += ["", f"    def act_{name.lower()}(self, x):"]
    out += [
        f"        self.{OWN[name][0]} = {value(r, OWN[name][0])}",
        f"        return self.{r.choice(fields)}",
        "",
    ]
    return [*out, ""]


def a_use(r: random.Random, k: int) -> list[str]:
    """A function that reads a class's own name, somewhere, and then uses more of the object."""
    c = r.choice("ABC")
    only, deep = OWN[c]
    proof = r.choice(
        [
            [f"v = d.{only}"],
            [f"v = d.{only} + 1"],
            [f"d.{only} += 1", f"v = d.{only}"],
            [f"d.{only} = d.{only} * 2", f"v = d.{only}"],
            [f"v = d.act_{c.lower()}(x)"],
            [f"if d.{only}:", "    v = 'yes'"],
            [f"if x and d.{only}:", "    v = 'both'"],
            [f"v = x or d.{only}"],
            [f"v = d.{only} if x else 0"],
            ["for _ in range(x):", f"    v = d.{only}"],
            ["try:", f"    v = d.{only}", "except AttributeError:", "    v = 'none'"],
            [f"v = [d.{only} for _ in range(x)]", "v = len(v)"],
            [f"v = (lambda: d.{only})() if x else x"],
            [f"while d.{only} > 5:", f"    d.{only} -= 3"],
        ]
    )
    after = r.sample(
        [
            [f"w = d.{deep}"],
            [f"d.{deep} = {value(r, deep)}", f"w = d.{deep}"],
            [f"d.{only} = {value(r, only)}", f"w = d.{only}"],
            [f"w = d.{r.choice(['size', 'label'])}"],
            [f"d.label = {value(r, 'label')}", "w = d.label"],
            ["d.next_one = d", "w = d.next_one"],
            ["d = other", f"w = d.{deep}"],
            [f"d = other if d.{only} else d", f"w = d.{deep}"],
            [f"d, v = other, d.{only}", "d.label = 'x'", f"w = d.{deep}"],
            ["for d in [other, d]:", f"    w = d.{deep}"],
            [f"w = d.act_{c.lower()}(1)"],
        ],
        r.randint(1, 3),
    )
    body = ["v = w = x", *proof, *(line for lines in after for line in lines)]
    return [
        f"def use{k}(x, d, other):",
        *("    " + line for line in body),
        "    print(named(v), named(w))",
        "",
        "",
    ]


def a_giver(r: random.Random) -> tuple[str, list[str]]:
    """What may give a class's own name to an object of another: the kind, and a function give(o)."""
    n = OWN[r.choice("ABC")][r.randint(0, 1)]
    good = value(r, n)
    v = r.choice([good, good, "'other'", "None"])
    by_dict = r.choice(
        [
            f"o.__dict__['{n}'] = {v}",
            f"vars(o)['{n}'] = {v}",
            f"o.__dict__.update({n}={v})",
            f"o.__dict__.update({{'{n}': {v}}})",
            f"vars(o).setdefault('{n}', {v})",
            f"getattr(o, '__dict__')['{n}'] = {v}",
            f"o.__dict__.pop('{n}', None)",
        ]
    )
    by_class = r.choice(
        [
            f"Record.{n} = {v}",
            f"setattr(Record, '{n}', {v})",
            f"type(o).{n} = {v}",
        ]
    )
    match r.randint(0, 10):
        case 0 | 1:
            return "none", ["def give(o):", "    return o"]
        case 8:
            return "dict", ["def give(o):", f"    {by_dict}", "    return o"]
        case 9:
            return "class", ["def give(o):", f"    {by_class}", "    return o"]
        case 10:
            made = r.choice(["copy.copy(o)", "copy.deepcopy(o)"])
            return "copy", [
                "def give(o):",
                "    import copy",
                "",
                f"    o.{n} = {v}",
                f"    return {made}",
            ]
        case 2 | 3:
            return "store", ["def give(o):", f"    o.{n} = {v}", "    return o"]
        case 4:
            return "setattr", [
                "def give(o):",
                f"    setattr(o, '{n}', {v})",
                "    return o",
            ]
        case 5:
            first, rest = n.split("_")
            return "computed", [
                "def give(o):",
                f"    setattr(o, '{first}' + '_{rest}', {v})",
                "    return o",
            ]
        case 6:
            return "held", [
                "def give(o):",
                f"    Holder(o, o, None).data.{n} = {v}",
                "    return o",
            ]
        case _:
            m = OWN[r.choice("ABC")][0]
            return "read first", [
                "def give(o):",
                "    try:",
                f"        o.{m}",
                "    except AttributeError:",
                f"        o.{n} = {v}",
                "    return o",
            ]


def a_late_class(r: random.Random) -> list[str]:
    """A class below the base, or below another, that has another's name in its own way."""
    n = OWN[r.choice("ABC")][r.randint(0, 1)]
    base = r.choice(["Record", "Record", "A", "B"])
    if any(n in OWN[c] for c in OWN if c == base):
        base = "Record"
    match r.randint(0, 3):
        case 0:
            return [
                f"class Late({base}):",
                "    def __init__(self):",
                "        super().__init__()",
                f"        self.{n} = {value(r, n)}",
                "",
            ]
        case 1:
            return [f"class Late({base}):", f"    {n} = {value(r, n)}", ""]
        case 2:
            return [
                f"class Late({base}):",
                "    @property",
                f"    def {n}(self):",
                f"        return {value(r, n)}",
                "",
            ]
        case _:
            return [f"class Late({base}):", "    pass", ""]


def program(seed: int) -> str | dict[str, str]:
    r = random.Random(seed)
    classes = [
        line
        for c in "ABC"
        for line in a_class(
            r,
            c,
            "Record"
            if c == "A" or r.random() < 0.7
            else r.choice("AB"[: "ABC".index(c)]),
        )
    ]
    count = r.randint(2, 4)
    uses = [line for k in range(count) for line in a_use(r, k)]
    _, giver = a_giver(r)
    late = a_late_class(r)
    objects = [f"{c}()" for c in ["A", "B", "C", "Record", "Late"]]
    run = ["def rounds():", "    kept = []"]
    for _ in range(r.randint(3, 6)):
        o = r.choice(objects)
        o = f"give({o})" if r.random() < 0.4 else o
        run += [
            f"    kept.append(Holder({o}, {r.choice(objects)}, use{r.randrange(count)}))"
        ]
    run += [
        "    for h in kept:",
        "        print(h.data.kind())",
        f"        h.run({r.randint(0, 2)})",
        "        h.run(1)",
        *(["        give(h.data)", "        h.run(1)"] if r.random() < 0.5 else []),
        "",
        "",
        "rounds()",
        "",
    ]
    parts = {
        "classes": classes,
        "uses": uses,
        "giver": [*giver, "", ""],
        "late": [*late, ""],
        "run": run,
    }
    text = {k: "\n".join(v) + "\n" for k, v in parts.items()}
    if r.random() < 0.4:
        return (
            LIB
            + HELPERS
            + text["classes"]
            + text["late"]
            + text["giver"]
            + text["uses"]
            + text["run"]
        )
    # the readers in a module that knows nothing of who gives the name, or of the class that comes later
    here = "# snakehead: mode=python\n"
    base = LIB + HELPERS + text["classes"]
    names = "from base import A, B, C, Holder, Record\n"
    files = {
        "base.py": base,
        "uses.py": here + "from base import named\n\n\n" + text["uses"],
    }
    main_text = (
        here
        + names
        + f"from uses import {', '.join(f'use{k}' for k in range(count))}\n"
    )
    if r.random() < 0.5:
        files["gives.py"] = here + "from base import Holder\n\n\n" + text["giver"]
        main_text += "from gives import give\n\n\n"
    else:
        main_text += "\n\n" + text["giver"]
    files["main.py"] = main_text + text["late"] + text["run"]
    return files


if __name__ == "__main__":
    sys.exit(main(program, __doc__))
