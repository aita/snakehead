# snakehead: mode=python
from dataclasses import dataclass
import plugin_lists
from typing import NamedTuple
class Shape:
    def __init__(self, name, sides=4):
        self.name = name
        self.sides = sides
        self.tags = []
    def area(self, k, scale=1, *more, unit="cm"):
        return (self.sides * k * scale + sum(more), unit)
    @property
    def title(self):
        return self.name.upper()
    @title.setter
    def title(self, v):
        self.name = v.lower()
    def __repr__(self):
        return f"<Shape {self.name}>"
    def __eq__(self, other):
        return isinstance(other, Shape) and other.name == self.name
    def __hash__(self):
        return hash(self.name)
class Plain:
    pass
def add(a, b=10):
    return a + b
def fill(xs):
    xs.append(len(xs))
    xs[0] = "first"
    xs.extend([1, [2, 3]])
    return xs
def same(a, b):
    return (a is b, a == b, type(a) is list, id(a) == id(b))
def use(o):
    o.total += 5
    o.add(7)
    o.extra = o.total
    return (o.total, o.name, repr(o), o.items, [x for x in o.items])
def walk(xs):
    out = []
    for x in xs:
        out.append(x)
    return out
def fail(x):
    raise ValueError("no " + str(x))
def catch(f):
    try:
        return f()
    except KeyError as e:
        return ("caught", e.args, str(e))
def call_back(f, xs):
    return [f(x) for x in xs]
def cycle():
    xs = [1, 2]
    xs.append(xs)
    return xs
kept = []
def keep(x):
    kept.append(x)
    return kept
def rec(f, n):
    return 0 if n == 0 else 1 + f(rec, n - 1)
def compare(a):
    return (a == [1, "a", 2.5], [1, "a", 2.5] == a, a != [1], a + [3], [0] + a, 2.5 in a, a[1:], sorted([3, 1, 2]), len(a), str(a), bool(a), f"{a}", hash((1, "a", 2.5)))
def churn(make, n):
    held = []
    for i in range(n):
        o = make(str(i))
        o.items.append([i, (i, str(i))])
        if i % 100 == 0:
            held.append(o)
    return held
class Limits:
    top = 7
    def __init__(self):
        self.low = 1


@dataclass(order=True)
class Point:
    x: int
    y: int = 2


@dataclass(frozen=True)
class Frozen:
    a: str


class Pair(NamedTuple):
    left: int
    right: str = "r"


def make_dict(n):
    d = {i: str(i) for i in range(n)}
    del d[1]
    d["s"] = [1]
    d[(1, "t")] = {"in": d}
    return d


def make_set(n):
    s = {str(i) for i in range(n)}
    s.discard("3")
    s.add("x")
    return s


def walk_dict(d, f):
    out = []
    for k in d:
        out.append((k, f(d, k)))
    for k, v in d.items():
        out.append(f(d, k) == v)
    return out


def walk_set(s, f):
    out = []
    for k in s:
        out.append(f(s, k))
    return out


def change(d, s):
    d["added"] = len(d)
    d.pop(0)
    s |= {"more"}
    s.remove("x")
    return (len(d), "added" in d, d.get("nothing", 5), sorted(s), d == dict(d), s == set(s), s - {"more"}, d["s"])


def look(d, keys):
    return [d.get(k) for k in keys]


def numbers(n):
    got = yield 0
    for i in range(n):
        got = yield (i, got)
    return "done"


def total(it):
    t = 0
    for x in it:
        t += x
    return t


def kwargs(**kw):
    return kw


def closing(f):
    kept = [0]
    def inner(x):
        kept[0] += x
        return f(kept[0])
    return inner


def frozen():
    return frozenset([1, (2, "x")])


class Calls:
    def __init__(self, f, xs):
        self.f = f
        self.xs = xs
    def __eq__(self, other):
        self.f(self.xs)
        return False
    def __hash__(self):
        return 1


def bad_eq(f, xs):
    return Calls(f, xs) in {Calls(f, xs): 1}


def lists():
    d = {"b": 1, "a": 2}
    return ("a b".split(), sorted(d), list(d.items()), [x for x in d], "x".join(["1", "2"]).split("x"), list(range(3)), [1] * 2, list("ab"),
            list(map(str, [1, 2])), [1.5, 2][:1], bytes([1, 2]), 1.5, None, True, 2**70)


def walk_own(f):
    xs = ["a", ["b"], 3]
    out = []
    for i, x in enumerate(xs):
        out.append((x, f(xs, i)))
    ys = [3, 1, 2]
    it = iter(ys)
    first = next(it)
    f(ys, 5)
    return (out, xs, first, list(it), [f(ys, 9) for y in ys], [(a, b) for a, b in zip(ys, [f(ys, 9), 1])], sorted(ys, key=lambda y: f(ys, 9) + y))


def append_while(xs, n):
    if len(xs) < n:
        xs.append(len(xs))
    return len(xs)


def more():
    return (walk_own, append_while, lists, Limits, Point, Frozen, Pair, make_dict, make_set, walk_dict, walk_set, change, look, numbers, total, kwargs, closing, frozen, bad_eq, plugin_lists.exports)
def exports():
    return (add, fill, same, Shape("sq"), use, walk, fail, catch, call_back, cycle, keep, rec, compare, Shape, churn, more)
