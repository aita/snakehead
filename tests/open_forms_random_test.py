# SPDX-License-Identifier: MIT
"""Random programs of dynamic code that read and store attributes in the less usual ways, or through a library, against CPython.

    python tests/open_forms_random_test.py [--seeds A:B] [--cpp] [--keep DIR]

`setattr(C, n, v)` of a class by a computed name, `o.__setattr__(n, v)`, `o.__getattribute__(n)` and `object.`'s, `getattr(*a)`, `locals()`: each was a
program that the flow of types did not follow at all (docs/design/flow-types.md, 22). Some go through dataclasses, pickle, copy and functools. Now each reaches the classes that it may be asked of. The classes have
fields, class attributes and methods of one type each, and most objects stay where they are followed, so that a store that is missed is a type
too narrow: a TypeError or another value here. The register VM runs each; with --cpp the C++ path too.
"""

from __future__ import annotations

import random
import sys

from stored_methods_random_test import main

HEAD = '''# snakehead: mode=python
import copy
import functools
import operator
import pickle
from dataclasses import dataclass, field


@dataclass
class Rec:
    size: object
    text: str = "r"
    items: list = field(default_factory=list)

    def both(self):
        return [self.size, self.text]


@dataclass(order=True, frozen=True)
class Pair:
    size: int
    rate: float = 0.5


def joined(*parts):
    return "".join(parts)


def passes(x):
    return x


def add(x, y):
    try:
        return x + y
    except TypeError:
        return "no sum"


'''
VALUES = ["1", "2.5", "'s'", "None", "True", "[1]"]
FIT = {"int": "3", "float": "1.5", "str": "'t'", "list": "[1, 2]"}


def program(seed: int) -> str:
    r = random.Random(seed)
    names = ["size", "side", "rate", "text", "items"]
    kinds = {n: r.choice(list(FIT)) for n in names}
    lines: list[str] = []
    fields: list[list[str]] = []
    bodies: list[list[str]] = []
    for i in range(3):
        base = f"(K{r.randrange(i)})" if i and r.random() < 0.4 else ""
        own = r.sample(names, r.randint(1, 3))
        fields.append(own)
        at_class = [n for n in names if r.random() < 0.3]
        bodies.append(at_class)
        lines.append(f"class K{i}{base}:")
        lines += [f"    {n} = {FIT[kinds[n]]}" for n in at_class]
        lines += ["    def __init__(self):"] + (["        super().__init__()"] if base else [])
        lines += [f"        self.{n} = {FIT[kinds[n]]}" for n in own]
        lines += [f"    def of_{n}(self):\n        v = self.{n}\n        return v" for n in own]
        lines += [f"    def more_{n}(self):\n        self.{n} = add(self.{n}, self.{n})\n        return self.{n}" for n in own if kinds[n] != "list"]
        lines += ["    def show(self):"]
        for n in names:
            if n in own:
                lines.append(f"        print('K{i}', {n!r}, type(self.{n}).__name__, self.{n}, self.of_{n}())")
            else:
                lines.append(f"        if hasattr(self, {n!r}): print('K{i} has', {n!r}, self.{n})")
    lines += [f"k{i} = K{i}()" for i in range(3)] + [f"j{i} = K{i}()" for i in range(3)]
    for step in range(r.randint(1, 4)):
        i = r.randrange(3)
        n = r.choice(names if r.random() < 0.3 else fields[i])
        cut = r.randint(0, len(n))
        name = r.choice([f"joined({n[:cut]!r}, {n[cut:]!r})", f"{n[:cut]!r} + passes({n[cut:]!r})", repr(n)])
        v = FIT[kinds[n]] if r.random() < 0.5 else r.choice(VALUES)
        o = r.choice([f"k{i}", f"k{i}", f"j{i}", f"passes(k{i})", f"[k{i}, 1][0]"])
        # (a new attribute of a class, one that its body does not give, is a TypeError of Snakehead's own)
        on_class = [f"setattr(K{i}, {name}, {v})", f"setattr(type(k{i}), {name}, {v})", f"setattr(passes(K{i}), {name}, {v})"]
        form = r.choice([
            *(on_class * 2 if n in bodies[i] else []),
            f"{o}.__setattr__({name}, {v})", f"object.__setattr__({o}, {name}, {v})", f"setattr(*({o}, {name}, {v}))", f"setattr(*[{o}, {name}, {v}])",
            f"print({o}.__getattribute__({name}))", f"print(object.__getattribute__({o}, {name}))", f"print(getattr(*({o}, {name})))", f"print(getattr(*({o}, {name}, 7)))",
            f"print(hasattr(*[{o}, {name}]))",
            f"K{i}.__setattr__({o}, {name}, {v})", f"stored = object.__setattr__\n    stored({o}, {name}, {v})", f"vars({o})[{name}] = {v}", f"{o}.__dict__[{name}] = {v}",
            f"print(sorted(vars({o}).items(), key=str))", f"print({o}.__dict__.get({name}))", f"x{step} = {o}.__getattribute__({name})\n    if isinstance(x{step}, list): x{step}.append(5)",
            f"x{step} = getattr(*({o}, {name}))\n    if isinstance(x{step}, list): x{step}.append('five')",
            f"rec = Rec(k{i})\n    rec.size.{n} = {v}\n    print(rec.text, rec.both()[0] is k{i})", f"rec = Rec({v}, 'q', [k{i}])\n    rec.items[0].{n} = {v}\n    print(rec.both())",
            f"print(Pair(1, 2.5) < Pair(2), Pair(3) == Pair(3, 0.25))", f"print(Rec({v}), repr(Pair(4)))", f"setattr(passes(Rec(k{i})).size, {name}, {v})",
            f"c{step} = copy.copy({o})\n    setattr(c{step}, {name}, {v})\n    c{step}.show()", f"c{step} = pickle.loads(pickle.dumps({o}))\n    setattr(c{step}, {name}, {v})\n    c{step}.show()",
            f"print(pickle.loads(pickle.dumps(Rec({v}, 'p'))))", f"print(operator.attrgetter({name})({o}))", f"x{step} = operator.attrgetter({name})({o})\n    if isinstance(x{step}, list): x{step}.append('got')",
            f"print(operator.methodcaller(joined('of_', {n!r}))({o}))", f"functools.partial(setattr, {o}, {name})({v})", f"functools.reduce(lambda a, b: setattr(a, b, {v}) or a, [{name}], k{i})",
            f"print(add(k{i}.__getattribute__('of_' + {n!r})(), 1))", f"print(names{step}(k{i}, {v}))", f"print(names{step}(4, 2))",
        ])
        if "names" in form:
            lines += [f"def names{step}(a, b):", "    c = add(a, b) if not hasattr(a, 'show') else b", "    got = locals()", f"    return sorted(got), got['c'], got.get('b')"]
        lines += ["try:", "    " + form, "except (AttributeError, TypeError) as e:", "    print(type(e).__name__)"]
        lines += [f"{r.choice(['k', 'j'])}{i}.show()"]
        if r.random() < 0.3:
            m = r.choice(fields[i])
            if kinds[m] != "list":
                lines.append(f"print(k{i}.more_{m}())")
        if r.random() < 0.3:
            lines.append(f"if hasattr(K{i}, {n!r}): print(K{i}.{n})")
    for i in range(3):
        lines += [f"k{i}.show()", f"j{i}.show()"]
        m = r.choice(fields[i])
        lines += [f"def sum{i}(k):", f"    t = k.{m}", "    for _ in range(2):", f"        t = add(t, k.{m})", "    return t", f"print(sum{i}(k{i}), sum{i}(j{i}))"]
    return HEAD + "\n".join(lines) + "\n"


if __name__ == "__main__":
    sys.exit(main(program, __doc__))
