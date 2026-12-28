# SPDX-License-Identifier: MIT
"""Random graphs of objects for tests/pickle_test.py: containers and objects that refer to each other, shared and in circles, in typed fields
and in others; and some great, deep and round ones."""
from __future__ import annotations

import pickle
import random
from collections import Counter
from typing import Any

import knots
import loosely


def tangle(r: random.Random, tables: bool, sharing: float) -> Any:
    """One graph; how often a field takes what another has already is `sharing`"""
    ints: list[Any] = []
    free: list[Any] = []   # what a field of type Any may have
    objects: list[Any] = []

    def one(pool: list[Any], make: Any) -> Any:
        if pool and r.random() < sharing:
            return r.choice(pool)
        x = make()
        pool.append(x)
        return x

    def numbers() -> Any:
        return one(ints, lambda: [r.randrange(100, 200) for _ in range(r.randrange(3))])

    def some(depth: int) -> Any:
        """A value for a field of type Any"""
        k = r.randrange(9 if depth > 0 else 3)
        if k == 0:
            return r.choice([None, r.randrange(1000, 2000), 2.5, True])
        if k == 1 and r.random() < sharing:
            return numbers()
        if k <= 2:
            return r.choice(objects) if objects and r.random() < 0.5 else one(free, lambda: [1])
        if k <= 4:
            return one(free, lambda: [some(depth - 1) for _ in range(r.randrange(4))])
        if k == 5:
            return one(free, lambda: {r.choice([i, f"k{i}", loosely.Tag(i)]): some(depth - 1) for i in range(r.randrange(4))})
        if k == 6:
            return one(free, lambda: tuple(some(depth - 1) for _ in range(r.randrange(1, 4))))
        if k == 7:
            return one(free, lambda: {r.randrange(9) for _ in range(3)})
        return knots.Pair(numbers(), some(depth - 1))

    kinds = [knots.Cell, knots.Cell, loosely.Free, knots.Card, knots.Seal] + ([knots.Table] * 3 if tables else [])
    for _ in range(r.randrange(1, 6)):
        cls = r.choice(kinds)
        objects.append(cls() if cls in (knots.Cell, knots.Table, loosely.Free) else cls(numbers(), some(1)))
    grids: list[Any] = []
    lists: list[Any] = []
    for x in objects:
        if isinstance(x, knots.Cell):
            x.xs, x.ys = numbers(), numbers()
            if r.random() < 0.4:
                x.grid = one(grids, lambda: [numbers() for _ in range(r.randrange(3))])
            if r.random() < 0.3:
                x.some = numbers()
            if r.random() < 0.3:
                x.two = (numbers(), r.randrange(1000, 2000))
            if r.random() < 0.3:
                x.set_ = {r.randrange(9)}
            if r.random() < 0.3:
                x.loose = one(free, lambda: [some(1)])
                if not isinstance(x.loose, list):
                    x.loose = []
            cells = [y for y in objects if isinstance(y, knots.Cell)]
            if r.random() < 0.5:
                x.kids = [r.choice(cells) for _ in range(r.randrange(3))]
            if r.random() < 0.4:
                x.link = r.choice(cells)
            x.any, x.more = some(3), some(1)
        elif isinstance(x, knots.Table):
            x.names = one(free, lambda: {"n1": 1, "n2": 2})
            if not (isinstance(x.names, dict) and all(type(k) is str and type(v) is int for k, v in x.names.items())):
                x.names = {"n3": 5}
            x.lists = one(lists, lambda: {f"l{i}": numbers() for i in range(r.randrange(3))})
            if r.random() < 0.4:
                x.deep = {f"d{i}": one(lists, lambda: {"l9": numbers()}) for i in range(r.randrange(3))}
            x.xs = numbers()
            x.any = some(2)
        elif isinstance(x, loosely.Free):
            x.a, x.b, x.c = some(3), some(1), r.choice(objects)
    for x in free:   # (round ones)
        if r.random() < 0.15 and all(x is not o.loose for o in objects if isinstance(o, knots.Cell)):
            if type(x) is list:
                x.append(r.choice(free + objects))
            elif type(x) is dict and all(x is not o.names for o in objects if isinstance(o, knots.Table)):
                x["round"] = r.choice(free + objects)
    return r.choice([objects[0], objects, {"objects": objects, "last": some(1)}])


def held_twice(root: Any) -> bool:
    """Whether a list that typed code holds in a form of its own (list[int]), or a tuple with one, is anywhere else too: what
    Snakehead may refuse"""
    places: Counter[int] = Counter()
    fields: Counter[int] = Counter()   # those that are a field list[int] or list[int] | None of an object: they share one
    typed: set[int] = set()
    keep: list[Any] = []
    todo: list[Any] = [root]
    seen: set[int] = set()

    def put(x: Any, form: bool) -> None:
        keep.append(x)
        if isinstance(x, (list, tuple)):
            places[id(x)] += 1
        if form:
            typed.add(id(x))
        todo.append(x)

    while todo:
        x = todo.pop()
        if id(x) in seen:
            continue
        seen.add(id(x))
        if isinstance(x, knots.Pair):
            put(x.xs, True)
            put(x.of, False)
        elif isinstance(x, (list, tuple, set)):
            for y in x:
                put(y, id(x) in typed and isinstance(y, (list, dict)))
        elif isinstance(x, dict):
            for k, v in x.items():
                put(k, False)
                put(v, id(x) in typed and isinstance(v, (list, dict)))
        elif hasattr(x, "__dict__"):
            for name, v in vars(x).items():
                fields[id(v)] += name in ("xs", "ys", "some")
                put(v, name in ("xs", "ys", "grid", "some", "two", "kids", "names", "lists", "deep"))
    return any(places[i] > 1 and places[i] != fields[i] for i in typed)


def great() -> list[Any]:
    """A registry that many objects share, nests and rings: each in the time that its size asks for"""
    out: list[Any] = []
    registry: Any = {i: i for i in range(4000)}
    for shared in (registry, [registry], (registry, 1), {"cfg": registry}):
        objects = []
        for _ in range(4000):
            x = loosely.Free()
            x.a = shared
            objects.append(x)
        out.append(objects)
    cell = knots.Cell()
    cell.xs = [1]
    out.append([cell, [{"cfg": registry, "i": i} for i in range(4000)]])
    out.append([knots.Card([1], registry) for _ in range(4000)])
    names = {f"n{i}": i for i in range(4000)}
    tables = []
    for _ in range(4000):
        t = knots.Table()
        t.names = names
        tables.append(t)
    out.append(tables)
    nest: Any = []
    down: Any = {}
    for i in range(300):   # (CPython writes no deeper ones without its recursion limit)
        nest = [nest]
        down = {"d": down}
    for x in (nest, down):
        f = loosely.Free()
        f.a = x
        out.append(f)
        c = knots.Card([1], x)
        out.append(c)
    ring: Any = {"n": 1}
    ring["me"] = ring
    f = loosely.Free()
    f.a = ring
    out += [f, [knots.Card([1], None), ring], knots.Card([1], ring)]
    turn: Any = [1]
    turn.append(turn)
    c = knots.Card([1], turn)
    c.rest = turn
    out.append(c)
    return out


def deep(n: int) -> bytes:
    """A Free whose a is a dict in a dict, n of them"""
    head = b"\x80\x02cloosely\nFree\n)\x81}(U\x01a"
    return head + b"}U\x01d" * n + b"N" + b"s" * n + b"U\x01b]U\x01cK\x01ub."


def tangles(n: int, seed: int) -> tuple[list[bytes], list[bool]]:
    """The streams, and for each whether Snakehead must read it"""
    streams, must = [], []
    for x in great():
        streams.append(pickle.dumps(x))
        must.append(not held_twice(x))
    # (the deepest that CPython's dumps() writes again)
    streams.append(deep(900))
    must.append(True)
    r = random.Random(seed)
    for _ in range(n):
        x = tangle(r, r.random() < 0.3, r.choice([0.0, 0.1, 0.3]))
        streams.append(pickle.dumps(x, r.randrange(6)))
        must.append(not held_twice(x))
    return streams, must
