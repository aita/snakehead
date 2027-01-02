# SPDX-License-Identifier: MIT
"""Random programs of python mode whose lists are given to typed code, against CPython.

    python tests/taken_lists_random_test.py [--seeds A:B] [--cpp] [--keep DIR]

Each program makes lists in the ways there are (written, appended, a comprehension, json, sorted(), a parameter without a hint), gives them
to typed functions that read them, change them, keep them or take a list[Any], and goes on with them by every name: with values of the
list's type and of others (docs/design/list-item-types.md). A value of another type is a TypeError while typed code holds the list, where
CPython stores it: the program knows by what it did whether that is so, and asks for it by refused(), which does nothing in the end
under CPython too. So the two print the same. Every few programs are in one file together, as what one does with its lists must not
change what another does.
The register VM runs each; with --cpp the C++ path too.
"""
from __future__ import annotations

import random
import sys

from stored_methods_random_test import main

ITEMS = {"int": ["1", "2", "30", "-7"], "str": ["'a'", "'bc'", "''"], "float": ["0.5", "2.0", "-1.5"], "bool": ["True", "False"],
         "Node": ["lib.Node(1)", "lib.Node(5)"]}
JSON = {"int": "[3, 1, 2]", "str": '["b", "a"]', "float": "[1.5, 0.25]", "bool": "[true, false]"}

LIB = '''# SPDX-License-Identifier: MIT
from collections.abc import Callable
from typing import Any


class Node:
    def __init__(self, n: int) -> None:
        self.n = n

    def __repr__(self) -> str:
        return f"Node({self.n})"


class KeepAny:
    def __init__(self, items: list[Any]) -> None:
        self.items = items

    def size(self) -> int:
        n = 0
        for _ in self.items:
            n += 1
        return n * 100 + len(self.items)

    def put(self, x: Any) -> None:
        self.items.append(x)


def log(xs: list[Any]) -> int:
    return len(xs)

''' + "".join(f'''
class Keep_{t}:
    def __init__(self, items: list[{t}]) -> None:
        self.items = items

    def put(self, x: {t}) -> None:
        self.items.append(x)


def size_{t}(xs: list[{t}]) -> int:
    return len(xs)


def turn_{t}(xs: list[{t}]) -> None:
    xs.reverse()


def put_{t}(xs: list[{t}], x: {t}) -> int:
    xs.append(x)
    return len(xs)


def each_{t}(xs: list[{t}], f: Callable[[], Any]) -> int:
    n = len(xs)
    f()
    return n * 100 + len(xs)


def put_and_call_{t}(xs: list[{t}], x: {t}, f: Callable[[], Any]) -> int:
    xs.append(x)
    f()
    xs.insert(0, x)
    return len(xs)

''' for t in ITEMS)

HEAD = '''# SPDX-License-Identifier: MIT
# snakehead: mode=python
import json

import lib


def tried(f):
    try:
        return f()
    except (TypeError, IndexError, ValueError) as e:
        return type(e).__name__


def refused(xs, x):
    """Typed code holds xs, which takes no x: CPython does"""
    try:
        xs.append(x)
    except TypeError:
        return "refused"
    xs.pop()
    return "refused"


def through(xs):
    return xs


def call(f, *args):
    """f a value of any type"""
    return f(*args)

'''


class Model:
    """A list of the program, as far as the generator follows it: what may be in it, and whether typed code keeps it as one type."""

    def __init__(self, name: str, kind: str) -> None:
        self.name, self.kind = name, kind
        self.kept: str | None = None
        self.pure = True    # (every value is of `kind`)


def value(r: random.Random, kind: str) -> str:
    return r.choice(ITEMS[kind])


def other(r: random.Random, kind: str) -> str:
    return r.choice(["None", "(1, 2)", "[1]"] + [v for k in ITEMS if k != kind and {k, kind} not in ({"int", "bool"}, {"int", "float"}, {"bool", "float"}) for v in ITEMS[k][:1]])


def made(r: random.Random, kind: str) -> str:
    vs = [value(r, kind) for _ in range(r.randint(0, 4))]
    forms = [f"[{', '.join(vs)}]", f"through([{', '.join(vs)}])", f"([{', '.join(vs)}] + [])[:]"]
    if vs:
        forms += [f"list(({', '.join(vs)},))", f"[v for v in ({', '.join(vs)},)]"]
    if kind != "Node":
        forms += [f"json.loads('{JSON[kind]}')", f"sorted(json.loads('{JSON[kind]}'))", "json.loads('[]')"]
    return r.choice(forms)


def one(r: random.Random, at: int) -> str:
    """A function that does this and that with a few lists"""
    out = [f"def go{at}():"]
    lists: list[Model] = []
    for i in range(r.randint(1, 3)):
        kind = r.choice(list(ITEMS))
        m = Model(f"x{i}", kind)
        out.append(f"    {m.name} = {made(r, kind)}")
        if r.random() < 0.3:
            out.append(f"    for v in [{value(r, kind)}, {value(r, kind)}]:\n        {m.name}.append(v)")
        lists.append(m)
    holders: list[tuple[str, Model, bool]] = []    # (its name, the list, whether by a list[Any])
    for step in range(r.randint(5, 14)):
        m = r.choice(lists)
        x, k = m.name, m.kind
        line = ""
        if r.random() < 0.45 and m.pure:    # given to typed code
            how = r.choice(["size", "turn", "put", "each", "put_and_call", "keep", "keep any", "log", "by a value"])
            inside = r.choice([f"{x}.append({value(r, k)})", f"refused({x}, {other(r, k)})", f"len({x})"])
            if how == "size":
                line = f"print(lib.size_{k}({x}), {x})"
            elif how == "turn":
                line = f"print(lib.turn_{k}({x}), {x})"
            elif how == "put":
                line = f"print(lib.put_{k}({x}, {value(r, k)}), {x})"
            elif how == "each":
                line = f"print(lib.each_{k}({x}, lambda: {inside}), {x})"
            elif how == "put_and_call":
                line = f"print(lib.put_and_call_{k}({x}, {value(r, k)}, lambda: {inside}), {x})"
            elif how == "keep":
                line = f"h{step} = lib.Keep_{k}({x})"
                m.kept = k
                holders.append((f"h{step}", m, False))
            elif how == "keep any":
                line = f"h{step} = lib.KeepAny({x})"
                holders.append((f"h{step}", m, True))
            elif how == "log":
                line = f"print(lib.log({x}))"
            else:
                line = f"print(call(lib.put_{k}, {x}, {value(r, k)}), call(lib.size_{k}, {x}), {x})"
        elif holders and r.random() < 0.3:
            h, m, any_ = r.choice(holders)
            x, k = m.name, m.kind
            line = f"print({h}.put({value(r, k)}), {h}.items, {x}, {h}.items is {x})" if not any_ else f"print({h}.put({value(r, k)}), {h}.size(), {x})"
            if not any_ and m.kept is None:
                continue
        elif r.random() < 0.25:    # a value of another type
            v = other(r, k)
            if m.kept is not None:
                line = f"print(refused({x}, {v}), {x})"
            else:
                put = r.choice([f"{x}.append({v})", f"{x}.insert(0, {v})", f"{x}.extend([{value(r, k)}, {v}])", f"{x}[0:0] = [{v}]"])
                out.append(f"    {put}\n    print({x})")
                if r.random() < 0.7:    # ... and out again: it may be given as before
                    line = f"{x}[:] = [v for v in {x} if type(v) is type({value(r, k)})]"
                else:
                    m.pure = False
                    line = f"print(len({x}), {x}[-1:])"
        else:
            v = value(r, k)
            line = r.choice([f"{x}.append({v})", f"{x} += [{v}]", f"{x}.extend([{v}, {v}])", f"{x}.extend(v for v in [{v}])", f"{x}.insert(1, {v})", f"tried(lambda: {x}.pop())",
                             f"print(tried(lambda: {x}.pop(0)), {x})", f"{x}.reverse()", f"print([v for v in {x}], len({x}), {x} == list({x}), {x}[1:])", f"{x}[1:2] = [{v}, {v}]",
                             f"del {x}[2:]", f"print(tried(lambda: {x}.__setitem__(0, {v})), {x})", f"print(tried(lambda: {x}[-1]), {x}[::-1], {x} + [{v}])", f"print({x} * 2, bool({x}), str({x}))",
                             f"for v in {x}:\n        if len({x}) < 6:\n            {x}.append(v)", f"print(next(iter({x}), None), list(zip({x}, {x})), tuple({x}))", f"{x}.clear()", f"{x} *= 2",
                             *([f"{x}.sort()", f"{x}.sort(reverse=True)", f"print(sorted({x}), min({x}, default=None), {v} in {x}, {x}.count({v}))", f"print(tried(lambda: {x}.remove({v})), {x})"]
                               if m.pure and k != "Node" else [])])
        out.append("    " + line)
    for m in lists:
        out.append(f"    print({m.name})")
    return "\n".join(out) + "\n\n\n"


def program(seed: int) -> dict[str, str]:
    r = random.Random(seed)
    n = r.choice([1, 1, 4])
    return {"main.py": HEAD + "\n" + "".join(one(r, i) for i in range(n)) + "".join(f"go{i}()\n" for i in range(n)), "lib.py": LIB}


if __name__ == "__main__":
    sys.exit(main(program, __doc__))
