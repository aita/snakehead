# SPDX-License-Identifier: MIT
"""Random namedtuples of dynamic code, whose fields' types the flow of types finds, against CPython.

    python tests/namedtuples_random_test.py [--seeds A:B] [--cpp] [--keep DIR]

Two or three namedtuples, some with defaults or with a class of methods below them, made in each of the ways there are (by place, by name,
of a tuple's items, by _make(), _replace(), map(), copy.copy(), a call of what may be any class), of ints, floats, bools, strs, None, lists and
objects, most fields of one type and some of several. They are read by name, by index, by a slice, by unpacking, in loops, through a place
that holds anything and by a name that is computed, and compared, sorted, hashed and printed (docs/design/flow-types.md, 23). The register VM runs each; with --cpp the C++ path too.
"""

from __future__ import annotations

import random
import sys

from stored_methods_random_test import main

HEAD = '''# snakehead: mode=python
import copy
from collections import namedtuple


class Own:
    def __init__(self, n):
        self.n = n

    def __repr__(self):
        return f"Own({self.n})"


class Any_:
    def __init__(self, v):
        self.v = v


def tries(what):
    try:
        return what()
    except (TypeError, AttributeError, ValueError, IndexError, KeyError) as e:
        return type(e).__name__


def kept(x):
    return [x, 1, "s", None][0]


def add(a, b):
    return a + b


'''
KINDS = {
    "int": ["0", "1", "-7", "len('abc')", "2 ** 3"],
    "float": ["0.5", "-2.0", "3 / 2", "float(3)"],
    "bool": ["True", "False", "1 < 2"],
    "str": ["''", "'a'", "'b' * 2", "str(4)"],
    "None": ["None"],
    "list": ["[1, 2]", "[]", "[3]"],
    "own": ["Own(1)", "Own('x')"],
    "tuple": ["(1, 2)", "(3, 'a')"],
}


def program(seed: int) -> str:
    r = random.Random(seed)
    out = [HEAD]
    classes: list[tuple[str, list[str], list[str], int]] = []   # the name, the fields, their kinds, how many have a default
    names = ["x", "y", "z", "n"]

    def value(kind: str) -> str:
        # (now and then one of another kind: an int for a float is not to be converted)
        if r.random() < wild:
            kind = r.choice(list(KINDS))
        return r.choice(KINDS[kind])

    def constant(kind: str) -> str:
        return {"int": "3", "float": "1.5", "bool": "True", "str": "'d'"}.get(kind, "None")

    wild = r.choice([0, 0, 0, 0.03, 0.15])
    for c in ["P", "Q", "R"][: r.randint(1, 3)]:
        fields = r.sample(names, r.randint(1, 3))
        kinds = [r.choice([*KINDS, "int", "float", "int", "str"]) for _ in fields]
        n = r.choice([0, 0, 1, len(fields)])
        spec = r.choice([repr(" ".join(fields)), repr(fields), repr(", ".join(fields))])
        made = f"namedtuple('{c}', {spec}" + (f", defaults=({', '.join(constant(k) for k in kinds[len(kinds) - n:])},))" if n else ")")
        if r.random() < 0.3:
            out.append(f"class {c}({made}):\n    def first(self):\n        return self[0]\n\n    def own(self, k):\n        return self.{fields[0]}, k\n\n\n")
        else:
            out.append(f"{c} = {made}\n\n\n")
        classes.append((c, fields, kinds, n))
        if r.random() < 0.15:
            out.append(f"class {c}2({c}):\n    def more(self):\n        return self.{fields[-1]}\n\n\n")
            classes.append((c + "2", fields, kinds, n))

    def made(k: tuple[str, list[str], list[str], int]) -> str:
        c, fields, kinds, n = k
        vs = [value(x) for x in kinds]
        way = r.randint(0, 15)
        if way <= 6:
            few = len(vs) - (r.randint(0, n) if n else 0)
            return f"{c}({', '.join(vs[:few])})"
        if way <= 8:
            at = r.randint(0, len(vs))
            return f"{c}({', '.join(vs[:at] + [f'{f}={v}' for f, v in zip(fields[at:], vs[at:], strict=True)])})"
        whole = f"{c}({', '.join(vs)})"
        i = r.randrange(len(vs))
        rare = {
            9: f"{whole}._replace({fields[i]}={value(kinds[i])})",
            10: f"{c}._make([{', '.join(vs)}])",
            11: f"{c}._make(({', '.join(vs)},))",
            12: f"{c}(*({', '.join(vs)},))",
            13: f"list(map({c}, {', '.join(f'[{v}]' for v in vs)}))[0]",
            14: f"{r.choice(['copy.copy', 'copy.deepcopy'])}({whole})",
            15: r.choice([f"kept({c})({', '.join(vs)})", f"getattr({c}, '_ma' + 'ke')([{', '.join(vs)}])", f"Any_({whole}).v._replace({fields[i]}={value(kinds[i])})",
                          f"{c}(**{{{', '.join(f'{f!r}: {v}' for f, v in zip(fields, vs, strict=True))}}})"]),
        }
        return rare[way]

    for j, k in enumerate(classes):
        c, fields, kinds, _ = k
        f = r.choice(fields)
        i = fields.index(f)
        out.append(f"def make_{j}():\n    return {made(k)}\n\n\n")
        out.append(f"def read_{j}(p):\n    a = p.{f}\n    return a, p[{r.choice([i, i - len(fields)])}], p[{r.choice(['0:1', ':', '1:', '::-1'])}]\n\n\n")
        out.append(f"def parts_{j}(p):\n    {', '.join('abc'[: len(fields)])}{',' if len(fields) == 1 else ''} = p\n    return {'abc'[i]}\n\n\n")
        out.append(f"def twice_{j}(p):\n    return p.{f} + p.{f}\n\n\n")
        loop = f"    for {', '.join('abc'[: len(fields)])}{',' if len(fields) == 1 else ''} in ps:\n        out.append({'abc'[i]})\n"
        out.append(f"def all_{j}(ps):\n    out = []\n    for p in ps:\n        out.append(p.{f})\n{loop}    return out\n\n\n")
        p = f"p{j}"
        out.append(f"{p} = {r.choice([made(k), f'make_{j}()'])}\nps{j} = [{p}, make_{j}(), {made(k)}]\n")
        uses = [
            f"print({p}, read_{j}({p}), parts_{j}({p}))", f"print(tries(lambda: twice_{j}({p})))", f"print(all_{j}(ps{j}))",
            f"print(tries(lambda: sorted(ps{j})))", f"print(tries(lambda: {{{p}: 1}}[make_{j}()]), {p} == make_{j}(), {p} != (1,))",
            f"print(isinstance({p}, tuple), type({p}).__name__, len({p}), {c}._fields, {p}._fields)", f"print([type(x).__name__ for x in {p}])",
            f"print(Any_({p}).v.{f}, kept({p})[{i}])", f"print(getattr({p}, {f[0]!r}), getattr(kept({p}), '{f}'[:1]))",
            f"print({p} + (1, 2.5), {p} * 2, ({value(kinds[i])}) in {p})", f"print({p}._asdict(), tries(lambda: {p}.index({value(kinds[i])})))",
            f"print('%s ' * {len(fields)} % {p}, f'{{{p}.{f}!r}}')", f"print(tries(lambda: add(*{p})), add({p}.{f}, {p}.{f}) if not isinstance({p}.{f}, (Own, type(None))) else 0)",
            f"print({made(k)}, {made(k)})", f"print(tries(lambda: {c}()), tries(lambda: {p}._replace(q=1)))", f"{p} = {made(k)}\nprint({p}.{f})",
            f"print([({f}_, type({f}_).__name__) for {f}_, *rest in ps{j}])", f"print(max(ps{j}, key=lambda p: str(p.{f})), list(zip(*ps{j})))",
        ]
        if " first(" in "".join(x for x in out if x.startswith(f"class {c}(")):
            uses.append(f"print({p}.first(), {p}.own(1))")
        out += [u + "\n" for u in r.sample(uses, r.randint(4, 8))]
    return "".join(out)


if __name__ == "__main__":
    sys.exit(main(program, __doc__))
