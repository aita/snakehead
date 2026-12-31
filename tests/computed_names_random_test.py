# SPDX-License-Identifier: MIT
"""Random programs of dynamic code that name attributes as they run, against CPython.

    python tests/computed_names_random_test.py [--seeds A:B] [--cpp] [--keep DIR]

setattr(), getattr() and hasattr() with a computed name, vars(o) and o.__dict__, of objects that come in many ways: made there, a
parameter with or without a hint, `self`, an item of a list of one class or of several, a field, what a function gives, an
object of a dataclass. The compiler takes the attributes of the classes that such an object may be of for ones that may hold anything,
and those of every other class for what the program's text shows (Flow.of_any_name, Dynamic.know_names): a class left out by mistake
gives another text here, or a TypeError. The names are fields, of one class or of several, methods and new ones. The register VM runs each; with --cpp the
C++ path too.
"""

from __future__ import annotations

import random
import sys

from stored_methods_random_test import main

HEAD = '''# snakehead: dynamic
from dataclasses import dataclass


def tries(what):
    try:
        return what()
    except (TypeError, AttributeError) as e:
        return type(e).__name__


class Stored:
    def __call__(self, x=1):
        return "stored", x

    def __repr__(self):
        return "Stored"


def joined(*parts):
    return "".join(parts)


'''

FIELDS = ["size", "rate", "label", "next_one", "items"]
METHODS = ["step", "total", "show"]
VALUES = {
    "size": ["1", "7", "40"],
    "rate": ["0.5", "2.25"],
    "label": ["'a'", "'long label'"],
    "next_one": ["None"],
    "items": ["[1, 2]", "[]", "[5]"],
}
ANY = ["3", "1.5", "'text'", "None", "True", "[7]", "(1, 2)"]


def computed(r: random.Random, name: str) -> str:
    k = r.randint(1, len(name) - 1)
    return r.choice([f"joined({name[:k]!r}, {name[k:]!r})", f"{name[:k]!r} + {name[k:]!r}", f"{(name + 'zz')!r}[:{len(name)}]"])


def program(seed: int) -> str:
    r = random.Random(seed)
    out: list[str] = []
    classes: dict[str, list[str]] = {}
    plain: list[str] = []
    hints = r.random() < 0.5
    for name in "ABCD"[: r.randint(2, 4)]:
        base = r.choice(plain) if plain and r.random() < 0.4 else None
        own = r.sample(FIELDS, r.randint(1, 3))
        if base is None and r.random() < 0.2:
            types = {"size": "int", "rate": "float", "label": "str"}
            own = [f for f in own if f in types] or ["size"]
            out += ["@dataclass", f"class {name}:", *(f"    {f}: object = {r.choice(VALUES[f])}" for f in own), ""]
        else:
            out += [f"class {name}({base}):" if base else f"class {name}:", "    def __init__(self):"]
            out += ["        super().__init__()"] if base else []
            out += [f"        self.{f} = {r.choice(VALUES[f])}" for f in own]
            out += [""]
            plain.append(name)
        have = [*(classes[base] if base else []), *own]
        for m in METHODS:
            if r.random() < 0.6:
                f = r.choice(have)
                gives = r.choice([f"self.{f}", f"(self.{f}, x)", f"tries(lambda: self.{f} + x)", f"'{name}.{m}'"])
                out += [f"    def {m}(self, x=1):", f"        return {gives}", ""]
        if r.random() < 0.4:
            out += ["    def put(self, n, v):", "        setattr(self, n, v)", ""]
        out += ["    def last(self):", "        return 0", "", ""]
        classes[name] = have
    names = list(classes)

    # what does something by a computed name, to one parameter
    makers = []
    for i in range(r.randint(1, 3)):
        c = r.choice(names)
        n = r.choice([*FIELDS, *METHODS, "fresh"])
        what = r.choice(["set", "set", "set", "get", "has", "vars", "dict_set", "update"])
        value = r.choice([*ANY, "Stored()", *(["lambda x=1: ('stored', x)"] * 4 if n in METHODS else [])])
        # (a method's name in the object's own dict is not looked at by a call yet)
        d = r.choice([*FIELDS, "fresh"])
        body = {
            "set": [f"    setattr(o, {computed(r, n)}, {value})"],
            "get": [f"    v = getattr(o, {computed(r, n)}, 'nothing')", "    print(tries(v) if callable(v) else v)"],
            "has": [f"    print(hasattr(o, {computed(r, n)}))"],
            "vars": ["    print(sorted(vars(o)))"],
            "dict_set": [f"    o.__dict__[{computed(r, d)}] = {r.choice(ANY)}"],
            "update": [f"    vars(o).update({{{computed(r, d)}: {r.choice(ANY)}}})"],
        }[what]
        hint = f": {c}" if r.random() < 0.3 else ""
        out += [f"def by_name{i}(o{hint}):", *body, "", ""]
        makers.append((f"by_name{i}", c if hint else None))

    for c, have in classes.items():
        out += [f"def use_{c}(o{': ' + c if hints else ''}):"]
        uses = [f"o.{f}" for f in have] + [f"tries(lambda: o.{f} * 2)" for f in have if f != "next_one"]
        uses += [f"tries(lambda: o.{m}({r.choice(['', '2', 'len([1])'])}))" for m in METHODS] + ["tries(lambda: o.fresh)"]
        out += [f"    print({repr(c)}, {', '.join(r.sample(uses, min(len(uses), 5)))})", "", ""]

    out += ["def start():"]
    made = []
    for i in range(r.randint(3, 6)):
        c = r.choice(names)
        out += [f"    o{i} = {c}()"]
        made.append((f"o{i}", c))
    out += [f"    mixed = [{', '.join(o for o, _ in made)}, 1, 'text']"]
    one = r.choice(names)
    alike = [o for o, c in made if c == one]
    out += [f"    alike = [{', '.join(alike)}]"]
    for _ in range(r.randint(1, 3)):
        f, need = r.choice(makers)
        fits = [o for o, c in made if need in (None, c)]
        way = r.choice(["one", "one", "one", "alike", "mixed", "held", "self"])
        if way == "one" and fits:
            out += [f"    {f}({r.choice(fits)})"]
        elif way == "alike" and need in (None, one):
            out += ["    for x in alike:", f"        {f}(x)"]
        elif way == "mixed" and need is None:
            out += [f"    {f}(mixed[{r.randrange(len(made))}])"]
        elif way == "held" and fits:
            o = r.choice(fits)
            out += [f"    held = {{'k': {o}}}", f"    {f}(held['k'])"]
        elif way == "self":
            o, c = r.choice(made)
            out += [f"    if hasattr({o}, 'put'):", f"        {o}.put({computed(r, r.choice([*FIELDS, *METHODS]))}, {r.choice(ANY)})"]
        out += [f"    use_{c}({o})" for o, c in made]
    out += ["", "", "start()"]
    return HEAD + "\n".join(out) + "\n"


if __name__ == "__main__":
    sys.exit(main(program, __doc__))
