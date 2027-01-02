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
         "Node": ["lib.Node(1)", "lib.Node(5)"], "pair": ["(1, 'a')", "(2, 'b')"], "maybe": ["4", "None", "5"],
         "row": ["[1]", "[2, 3]", "[]"]}
TYPES = {"pair": "tuple[int, str]", "maybe": "int | None", "row": "list[int]"}    # (the others: themselves)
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

    def act(self, what: int, x: Any, f: Callable[[], Any]) -> Any:
        return act(self.items, what, x, f)


def log(xs: list[Any]) -> int:
    return len(xs)


def text(v: Any) -> str:
    if isinstance(v, bool):
        return "yes" if v else "no"
    if isinstance(v, int):
        return str(v)
    if isinstance(v, str):
        return v
    if isinstance(v, float):
        return str(v)
    return "other"


def act(xs: list[Any], what: int, x: Any, f: Callable[[], Any]) -> Any:
    """An operation of typed code on a list of any values, which other typed code may have as a list of one type; f may give it to such"""
    if what == 0:
        return xs.pop()
    if what == 1:
        xs.insert(1, x)
    elif what == 2:
        xs.reverse()
    elif what == 3:
        return xs[1:], xs[::-1], xs[:-1]
    elif what == 4:
        xs[1:2] = [x, x]
    elif what == 5:
        del xs[0]
    elif what == 6:
        xs.extend([x])
        xs += xs[:1]
    elif what == 7:
        xs.append(xs[0])
        xs.append(xs.pop(0))
    elif what == 8:
        a, *rest = xs
        return a, rest, [*xs, x, *xs]
    elif what == 9:
        xs[len(xs):] = xs
        xs[:0] = [x]
    elif what == 10:
        texts: list[Any] = [text(v) for v in xs]
        return texts
    elif what == 11:
        xs.sort(key=lambda v: (f(), len(text(v)))[1])
    elif what == 12:
        return sorted(xs, key=lambda v: (f(), text(v))[1], reverse=True)
    elif what == 13:
        return min(xs, key=lambda v: (f(), text(v))[1]), max(xs, key=lambda v: text(v))
    elif what == 14:
        out: list[Any] = []
        for v in xs:
            out.append(v)
            if len(out) == 1:
                f()
        return out
    elif what == 15:
        xs[0] = x
        f()
        xs[-1] = x
        return xs[0], xs[len(xs) - 1]
    elif what == 16:
        ys = xs.copy()
        f()
        return ys is xs, xs * 2, xs + ys, tuple(xs), list(xs)
    elif what == 17:
        f()
        xs.append(x)
        f()
        return len(xs), bool(xs), not xs
    elif what == 18:
        xs.clear()
    elif what == 19:
        both: list[Any] = [(i, v) for i, v in enumerate(xs)]
        both.extend([(v, w) for v, w in zip(xs, xs[1:])])
        back: list[Any] = [v for v in reversed(xs)]
        return both, back
    elif what == 20:
        del xs[1:]
    elif what == 21:
        xs *= 2
    elif what == 22:
        n = 0
        while n < len(xs):
            if n == 1:
                f()
            n += 1
        return n, xs[n - 1]
    elif what == 23:
        d = {"a": xs}
        t = (xs, 1)
        f()
        inside: list[Any] = [xs, xs]
        return d["a"] is xs, t[0] is xs, inside
    elif what == 24:
        return any(v is None for v in xs), all(v is not None for v in xs), sum(1 for v in xs if v is not None)
    return None

''' + "".join(f'''
class Keep_{t}:
    def __init__(self, items: list[{T}]) -> None:
        self.items = items

    def put(self, x: {T}) -> None:
        self.items.append(x)


def size_{t}(xs: list[{T}]) -> int:
    return len(xs)


def turn_{t}(xs: list[{T}]) -> None:
    xs.reverse()


def put_{t}(xs: list[{T}], x: {T}) -> int:
    xs.append(x)
    return len(xs)


def each_{t}(xs: list[{T}], f: Callable[[], Any]) -> int:
    n = len(xs)
    f()
    return n * 100 + len(xs)


def put_and_call_{t}(xs: list[{T}], x: {T}, f: Callable[[], Any]) -> int:
    xs.append(x)
    f()
    xs.insert(0, x)
    return len(xs)

''' for t in ITEMS for T in [TYPES.get(t, t)])

HEAD = '''# SPDX-License-Identifier: MIT
# snakehead: mode=python
import json
import sys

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


def denied(f, xs):
    """xs held a value that f's list does not take, be it there or not: CPython calls f"""
    try:
        f(xs)
    except TypeError:
        return "denied"
    return "denied" if sys.implementation.name == "cpython" else "TAKEN"


def fits(kind, v):
    """v is a value of the kind"""
    if kind == "pair":
        return type(v) is tuple and len(v) == 2 and type(v[1]) is str
    return type(v) in {"int": [int], "str": [str], "float": [float], "bool": [bool], "Node": [lib.Node], "maybe": [int, type(None)], "row": [list]}[kind]


def through(xs):
    return xs


def call(f, *args):
    """f a value of any type"""
    return f(*args)

'''


ACTS = 25    # (what lib.act has)


class Model:
    """A list of the program, as far as the generator follows it: what may be in it, and whether typed code keeps it as one type."""

    def __init__(self, name: str, kind: str) -> None:
        self.name, self.kind = name, kind
        self.kept: str | None = None
        self.pure = True    # (every value is of `kind`)


def value(r: random.Random, kind: str) -> str:
    return r.choice(ITEMS[kind])


def other(r: random.Random, kind: str) -> str:
    near = ({"int", "bool"}, {"int", "float"}, {"bool", "float"}, {"maybe", "int"}, {"maybe", "bool"}, {"maybe", "float"})
    return r.choice((["None"] if kind != "maybe" else []) + ["(1, 2)", "(3,)", "b'x'"] + [v for k in ITEMS if k != kind and {k, kind} not in near for v in ITEMS[k][:1]])


def made(r: random.Random, kind: str) -> str:
    vs = [value(r, kind) for _ in range(r.randint(0, 4))]
    forms = [f"[{', '.join(vs)}]", f"through([{', '.join(vs)}])", f"([{', '.join(vs)}] + [])[:]"]
    if vs:
        forms += [f"list(({', '.join(vs)},))", f"[v for v in ({', '.join(vs)},)]"]
    if kind in JSON:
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
            how = r.choice(["size", "turn", "put", "each", "put_and_call", "keep", "keep any", "log", "by a value", "act", "act", "act"])
            inside = r.choice([f"lib.turn_{k}({x})", f"lib.size_{k}({x})", f"lib.log({x})", f"{x}.append({value(r, k)})", f"refused({x}, {other(r, k)})", f"len({x})",
                               f"(lib.act({x}, {r.choice([1, 2, 6, 15, 17])}, {value(r, k)}, lambda: None), refused({x}, {other(r, k)}))[0]"])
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
            elif how == "act":
                what = r.randrange(ACTS)
                if "refused" in inside and m.kept is None:    # (a list[Any] holds nothing: the list takes it, and has held it from then on)
                    inside = f"lib.turn_{k}({x})"
                if what in (11, 13) and ("refused" in inside or "act" in inside or "append" in inside):    # (a sort's key that appends is an error, be it refused or not; min() never ends)
                    inside = f"lib.size_{k}({x})"
                line = f"print(tried(lambda: lib.act({x}, {what}, {value(r, k)}, lambda: {inside})), {x})"
            elif how == "log":
                line = f"print(lib.log({x}))"
            else:
                line = f"print(call(lib.put_{k}, {x}, {value(r, k)}), call(lib.size_{k}, {x}), {x})"
        elif holders and r.random() < 0.3:
            h, m, any_ = r.choice(holders)
            x, k = m.name, m.kind
            line = (f"print({h}.put({value(r, k)}), {h}.items, {x}, {h}.items is {x}, id({h}.items) == id({x}))" if not any_
                    else f"print({h}.put({value(r, k)}), {h}.size(), {x}, {h}.items is {x})")
            if any_ and r.random() < 0.6:
                f = r.choice([f"lib.size_{k}({x})", f"lib.turn_{k}({x})", f"len({x})"] if m.pure else [f"len({x})"])
                line = f"print(tried(lambda: {h}.act({r.randrange(ACTS)}, {value(r, k)}, lambda: {f})), {x})"
            if not any_ and m.kept is None:
                continue
        elif r.random() < 0.25:    # a value of another type
            v = other(r, k)
            if m.kept is not None:
                line = f"print(refused({x}, {v}), {x})"
            else:
                first = r.random() < 0.5
                put = r.choice([f"{x}.insert(0, {v})", f"{x}[0:0] = [{v}]"] if first else [f"{x}.append({v})", f"{x}.extend([{value(r, k)}, {v}])", f"{x} += [{v}]"])
                out.append(f"    {put}\n    print({x})")
                m.pure = False
                if first and r.random() < 0.7:    # ... and out again, one way or another
                    out.append("    " + r.choice([f"{x}.pop(0)", f"del {x}[0]", f"{x}[0] = {value(r, k)}", f"{x}[0:1] = []", f"{x}.clear()", f"{x}.remove({x}[0])", f"del {x}[:1]",
                                                  f"{x}[:] = [v for v in {x} if fits('{k}', v)]", f"{x}.reverse()\n    {x}.pop()", f"{x}[0], {x}[-1] = {value(r, k)}, {value(r, k)}"]))
                if r.random() < 0.35 and not any(h[1] is m for h in holders):    # a new list of what it has: that may be given
                    line = f"{x} = [v for v in {x} if fits('{k}', v)]"
                    m.pure = True
                else:
                    line = f"print(denied(lib.size_{k}, {x}), denied(lib.Keep_{k}, {x}), len({x}), {x})"
        else:
            v = value(r, k)
            line = r.choice([f"{x}.append({v})", f"{x} += [{v}]", f"{x}.extend([{v}, {v}])", f"{x}.extend(v for v in [{v}])", f"{x}.insert(1, {v})", f"tried(lambda: {x}.pop())",
                             f"print(tried(lambda: {x}.pop(0)), {x})", f"{x}.reverse()", f"print([v for v in {x}], len({x}), {x} == list({x}), {x}[1:])", f"{x}[1:2] = [{v}, {v}]",
                             f"del {x}[2:]", f"print(tried(lambda: {x}.__setitem__(0, {v})), {x})", f"print(tried(lambda: {x}[-1]), {x}[::-1], {x} + [{v}])", f"print({x} * 2, bool({x}), str({x}))",
                             f"for v in {x}:\n        if len({x}) < 6:\n            {x}.append(v)", f"print(next(iter({x}), None), list(zip({x}, {x})), tuple({x}))", f"{x}.clear()", f"{x} *= 2",
                             *([f"{x}.sort()", f"{x}.sort(reverse=True)", f"print(sorted({x}), min({x}, default=None), {v} in {x}, {x}.count({v}))", f"print(tried(lambda: {x}.remove({v})), {x})"]
                               if m.pure and k not in ("Node", "maybe") else [])])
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
