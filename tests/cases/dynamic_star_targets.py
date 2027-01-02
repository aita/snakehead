# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What a starred target takes, spread into calls and used as the list it is (Semantic.Flow.only_spread)."""


class Pair:
    def __init__(self, a, b):
        self.a = a
        self.b = b


def rows(loops, n):
    return [n] * loops


def words(loops, text):
    return text * loops


def pair(loops, a, b, make):
    p = make(a, b)
    return p.a * loops, p.b


TABLE = {"rows": (rows, 8), "words": (words, "ab"), "pair": (pair, 1.5, "x", Pair)}


def named(name):
    func, *args = TABLE[name]
    return func(3, *args)


def crossed(one, two):
    f, *a = TABLE[one]
    g, *b = TABLE[two]
    try:
        return f(1, *b), g(1, *a)
    except TypeError as e:
        return str(e)


def again(names):
    out = []
    for name in names:
        func, *args = TABLE[name]
        out.append(func(1, *args))
        func = len
        out.append(func(args))
    return out


def inside(name):
    func, *args = TABLE[name]

    def call(loops):
        return func(loops, *args)

    return call(2)


# a list like another where anything else is done with it
def changed(name):
    func, *args = TABLE[name]
    args.append(1)
    args[0], last = args[0] * 2, args.pop()
    return func(last, *args), args[:1], type(args).__name__


def middle(t):
    first, *rest, last = t
    return first, rest, last


def too_few(t):
    a, b, *rest = t
    return a + b, rest


def show(a, b, *more):
    return a, b, more


def spread(t):
    a, *b = t
    return show(0, *b), show(a, *b, 9)


for key in ("rows", "words", "pair"):
    print(named(key), inside(key))
print(crossed("rows", "words"), crossed("rows", "pair"))
print(again(["rows", "pair", "words"]))
print(changed("rows"), changed("words"))
print(middle((1, "a", 2.5, None)), middle([1, 2]))
print(spread((1, 2)), spread((1.5, "x", 2)))
for t in ((1,), [], (1, 2), (1, 2, 3)):
    try:
        print(too_few(t))
    except ValueError as e:
        print("ValueError:", e)
try:
    print(spread((1,)))
except TypeError as e:
    print("TypeError:", e)
