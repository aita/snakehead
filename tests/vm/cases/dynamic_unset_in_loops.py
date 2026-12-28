# SPDX-License-Identifier: MIT
# snakehead: dynamic
# A local with a hint, or a def's, that one pass of a loop sets and a later one reads: one variable all through the function
# (Semantic.Unset_locals, Cpp_shape.place), also where nothing outside the loop names it.
from collections.abc import Callable


class Node:
    def __init__(self, x):
        self.x = x
        self.seen = 0

    def more(self) -> int:
        self.seen += 1
        return self.x + self.seen


def lists(rows):
    first = True
    out = []
    for r in rows:
        if first:
            seen: list[str] = []
            first = False
        seen.append(r)
        out.append(len(seen))
    return out


def objects(rows):
    out = []
    for i, r in enumerate(rows):
        if i == 1:
            node: Node = Node(len(r))
        if i >= 1:
            out.append(node.more())
    return out


def ints(texts):
    out = []
    for t in texts:
        try:
            v: int = int(t)
        except ValueError:
            pass
        out.append(v)
    return out


def all_types(n):
    out = []
    for i in range(n):
        if i == 0:
            a: int = 1 << 70
            b: float = 1.5
            c: str = "s" * 3
            d: dict[str, int] = {"k": 1}
            e: tuple[int, str] = (1, "t")
            f: bool = True
            g: bytes = b"by"
            h: Node | None = Node(3)
            s: set[int] = {4}
            o: int | None = None
        d["k"] += 1
        s.add(i)
        out.append((a, b, c, d["k"], e, f, g, h.x if h else 0, sorted(s), o))
        a += 1
        c += "x"
        o = i
    return out


def defs(n):
    out = []
    for i in range(n):
        if i == 0:
            def add(x: int) -> int:
                return x + 10

            call: Callable[[int], int] = lambda x: x * 2
        out.append(add(i) + call(i))
    return out


def whiles(n):
    out = []
    k = 0
    while k < n:
        k += 1
        if k == 2:
            t: str = "at two"
        if k > 2:
            out.append(t + str(k))
    return out


def nested(n):
    out = []
    for i in range(n):
        for j in range(3):
            if i == 0 and j == 1:
                top: list[int] = [i]
            if i + j > 0:
                top.append(i * j)
        while i > 0:
            if i == 1:
                low: str = "low"
            if len(top) > 8:
                out.append(low)
            break
        else:
            out.append("else")
    return out, top


def comps(n):
    out = []
    for i in range(n):
        if i == 0:
            base: int = 5
        out.append([base + k for k in range(2)])
        out.append(sum(base for _ in range(i)))
        base += 1
    return out


def gen(n):
    for i in range(n):
        if i == 0:
            kept: list[int] = []
        kept.append(i)
        yield list(kept)


def closures(n):
    out = []
    fs = []
    for i in range(n):
        if i == 0:
            v: int = 100
        fs.append(lambda: v)
        out.append(fs[0]())
        v += 1
    return out, [f() for f in fs]


def within(n):
    fs = []
    for i in range(n):
        if i == 1:
            w: list[int] = [i]

        def show():
            return len(w)
        fs.append(show)
        if i > 1:
            w.append(i)
    return [f() for f in fs]


def aug(n):
    for i in range(n):
        if i == 0:
            total: int = 1
        total += 2
        if i == n - 1:
            return total
    return None


def caught(n):
    out = []
    for i in range(n):
        try:
            if i == 1:
                late: str = "late"
            out.append(late)
        except UnboundLocalError as e:
            out.append(str(e))
    return out


def with_any(n):
    out = []
    for i in range(n):
        if i == 0:
            x = "any"
        if i == 1:
            x = [x]
        out.append(x)
    return out


def shown(f, *args):
    try:
        print(f.__name__, f(*args))
    except NameError as e:
        print(f.__name__, type(e).__name__, e)


shown(lists, ["a", "b", "c"])
shown(objects, ["a", "bb", "ccc", "d"])
shown(ints, ["1", "x", "3", "y"])
shown(ints, ["x", "1"])
for f in (all_types, defs, whiles, nested, comps, closures, within, aug, caught, with_any):
    shown(f, 3)
    shown(f, 0)
print(list(gen(3)), list(gen(0)))
