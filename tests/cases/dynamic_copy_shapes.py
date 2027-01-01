# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""copy.deepcopy() of what programs hold: what is shared stays shared, and what a class or an object says of its copy goes first."""
import collections
import copy
from dataclasses import dataclass, field


@dataclass
class Data:
    name: str
    items: list
    flag: bool = False
    more: dict = field(default_factory=dict)


class Plain:
    def __init__(self, x):
        self.x = x


class Deep(Plain):
    def __deepcopy__(self, memo):
        return Deep(("deep", self.x, isinstance(memo, dict)))


class Below(Deep):
    pass


class Reduced:
    def __init__(self, a, b=0):
        self.a = a
        self.b = b

    def __reduce__(self):
        return (Reduced, (self.a,), {"b": self.b})


class Itself:
    def __deepcopy__(self, memo):
        return self


class States:
    def __getstate__(self):
        return {}


Point = collections.namedtuple("Point", "x y")


def refused(x):
    try:
        copy.deepcopy(x)
    except Exception as e:
        return type(e).__name__
    return "copied"


def shared():
    inner = [1, 2]
    pair = (inner, inner)
    whole = {"a": inner, "b": [inner, pair], ("k", 1): pair}
    made = copy.deepcopy(whole)
    print(made == whole, made["a"] is made["b"][0], made["a"] is made["b"][1][0], made["a"] is inner, made[("k", 1)] is made["b"][1])
    made["a"].append(3)
    print(made, whole)
    flat = (1, "a", None, 2.5, True)
    held = (1, [2], (3, 4))
    print(copy.deepcopy(flat) is flat, copy.deepcopy(held) is held, copy.deepcopy(held) == held, copy.deepcopy(held)[2] is held[2])


def circles():
    a = [1]
    a.append(a)
    b = copy.deepcopy(a)
    print(b[0], b[1] is b, b is a, len(b))
    d = {}
    d["self"] = (d, [d])
    e = copy.deepcopy(d)
    print(e["self"][0] is e, e["self"][1][0] is e, e is d)
    p = Plain(None)
    p.x = [p]
    q = copy.deepcopy(p)
    print(q.x[0] is q, q is p)


def objects():
    d = Data("n", [1, [2]], True, {"k": [3]})
    e = copy.deepcopy(d)
    print(e == d, e.items is d.items, e.items[1] is d.items[1], e.more["k"] is d.more["k"], type(e) is Data)
    print(copy.deepcopy(Deep(1)).x, copy.deepcopy(Below(2)).x, copy.deepcopy([Deep(3), Plain(4)])[1].x)
    r = copy.deepcopy(Reduced([1], [2]))
    print(r.a, r.b, copy.deepcopy([r, r])[0].a)
    i = Itself()
    print(copy.deepcopy(i) is i, copy.deepcopy([i])[0] is i)
    p = Plain([1])
    p.later = {"set": [2]}
    q = copy.deepcopy(p)
    print(q.x, q.later, q.later["set"] is p.later["set"], hasattr(q, "none"))
    p = Point([1], Point(2, 3))
    q = copy.deepcopy(p)
    print(q, q == p, q.x is p.x, type(q).__name__)


def own_memo():
    memo = {}
    x = [1, [2]]
    y = copy.deepcopy(x, memo)
    print(memo[id(x)] is y, memo[id(x[1])] is y[1], copy.deepcopy(x, memo) is y, len(memo), [len(v) for v in [memo[id(memo)]]])
    print(copy.deepcopy(x, {id(x[1]): "given"}), copy.deepcopy(x, {id(x[1]): None}))


def others():
    print(copy.deepcopy({1, 2}) == {1, 2}, copy.deepcopy(frozenset([1])), copy.deepcopy(range(3)), copy.deepcopy(bytearray(b"ab")))
    print(copy.deepcopy(len) is len, copy.deepcopy(int) is int, copy.deepcopy(shared) is shared, copy.deepcopy(1 << 90), copy.deepcopy(b"x"))
    print(refused(i for i in [1]), copy.copy(Deep(5)).x, copy.copy([1, [2]]), copy.copy(Point(1, 2)))
    c = copy.deepcopy(collections.OrderedDict([("a", [1])]))
    print(c, copy.deepcopy(collections.defaultdict(list, {"a": [1]}))["a"], copy.deepcopy(collections.deque([[1], 2])))


def main():
    shared()
    circles()
    objects()
    own_memo()
    others()


main()


class Asked:
    def __init__(self, x):
        self.x = x

    def __getattr__(self, name):
        if name == "__deepcopy__":
            return lambda memo: "asked for " + name
        raise AttributeError(name)


class BelowAsked(Asked):
    pass


print(copy.deepcopy(Asked(1)), copy.deepcopy([BelowAsked(1)]), hasattr(Asked(1), "__copy__"), hasattr(Asked(1), "__deepcopy__"), getattr(Asked(2), "__setstate__", 4))
