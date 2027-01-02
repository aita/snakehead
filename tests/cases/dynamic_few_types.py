# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Names that hold an int or a str, or a few types more: a union, and dynamic code's operation where the union has none."""
def f(n):
    if n > 0:
        return n
    return "neg"


def use(x):
    if isinstance(x, int):
        return x + 1
    if isinstance(x, str):
        return len(x)
    return len(x) * 2


def reuse():
    q = 1
    print(q)
    q = "a"
    return q


class A:
    def __init__(self, v):
        self.v = v


def show(x):
    y = x
    print(y, [y], y == 1)
    return y


def conf(name):
    if name == "size":
        return 3
    if name == "ratio":
        return 0.5
    if name == "on":
        return True
    return "x"


def mix():
    xs = [1, "a", 2.5]
    xs.append("z")
    for x in xs:
        print(x, x * 2)
    d = {"a": 1, "b": "two", "c": 3.5}
    for k, v in d.items():
        print(k, v)
    d["a"] += 1
    print(d["a"] + 1, d["b"].upper(), d)
    return xs


print(f(1), f(0))
r = f(2)
print(r + 1)
print(use(1), use("abc"))
print(reuse())
print(show(1), show("ab"), show(None))
print(conf("size") * 2, conf("ratio") + 1, conf("on"), conf("q") + "y", conf("on") + 1)
print(len(mix()))


def poly(x):
    print(x, repr(x), str(x), f"{x}", x == 1, x == "a", x != 2, hash(x) == hash(x), bool(x))
    print(x + x, x * 2)
    print([x], (x, 1), {x: 1})
    d = {}
    d[x] = 2
    print(d, x in d, type(x), type(x).__name__)
    xs = [x]
    xs.append(3)
    print(xs)
    try:
        print(len(x))
    except TypeError as e:
        print(e)
    try:
        print(x.upper())
    except AttributeError as e:
        print(e)
    try:
        print(x < 3)
    except TypeError as e:
        print(e)
    try:
        for c in x:
            print(c)
    except TypeError as e:
        print(e)
    try:
        print(x[0], x[0:1])
    except TypeError as e:
        print(e)
    print(str(x) + "z")
    if x:
        print("true")
    y = x
    y = 5
    print(y, x is None)
    print("%s %r" % (x, x), max([1, 2]), sorted([str(x)]))



poly(f(3))
poly(f(-1))
g = [1, "a", 2.5, None]
print(g)
