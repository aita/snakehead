# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""What loops call most, by the short way and by what the short way leaves alone: list(chain), a list's pop, a bound __next__,
o.m(*xs), slice(), attrgetter, partial, `in` of a set, and strs sorted by their first bytes."""

import functools
import itertools
import operator


def shown(f, *args):
    try:
        return f(*args)
    except Exception as e:
        return f"{type(e).__name__}: {e}"


def numbers(n):
    for i in range(n):
        if i == 3:
            raise ValueError("three")
        yield i


def chains():
    chain = itertools.chain
    print(list(chain([1, 2], (3,), "ab", {4: 5}, range(2), [], numbers(2))))
    print(list(chain.from_iterable([[1, 2], (), (3, 4)])))
    print(shown(list, chain([1], 5, [2])))
    c = chain([1, 2], numbers(9), [7])
    print(next(c), shown(list, c))
    c = chain([1, 2, 3], [4])
    print(next(c), next(c), list(c), list(c))
    one = [1]
    c = chain(one, one)
    next(c)
    one.append(2)
    print(list(c), sum(chain(one, one)), sorted(chain([3, 1], (2,))), tuple(chain([1], [2])))

    def growing(one):
        yield one
        one.append(9)
        yield one
    print(list(chain.from_iterable(growing([1, 2]))))


def pops():
    xs = [1, 2, 3]
    print(xs.pop(), xs.pop(), xs, xs.pop(), xs, shown(xs.pop))
    try:
        xs.pop()
    except IndexError as e:
        print(e)
    s = {5}
    print(s.pop(), s, shown(s.pop))

    class Own(list):
        def pop(self, i=-1):
            return "own"
    print(Own([1]).pop())


def bound(it):
    return it.__next__


def steps():
    n = bound(iter([1, 2]))
    print(n(), n(), shown(n), shown(n))
    g = bound(numbers(9))
    print(g(), g(), g(), shown(g), shown(g))

    def ends():
        yield 1
        return 8
    e = bound(ends())
    e()
    try:
        e()
    except StopIteration as stop:
        print("ended with", stop.value)


class Calls:
    def plain(self, a, b):
        return a, b

    def default(self, a, b=7):
        return a, b

    def rest(self, a, *more):
        return a, more

    def named(self, a, *, k=1, **others):
        return a, k, others


def spreads():
    o = Calls()
    for xs in ([], [1], (1, 2), [1, 2, 3], "xy", {3: 4}, range(2), list(range(20))):
        print(shown(lambda: o.plain(*xs)), shown(lambda: o.default(*xs)), shown(lambda: o.rest(*xs)), shown(lambda: o.rest(0, *xs)))
        print(shown(lambda: o.named(*xs)))
    print(shown(lambda: o.rest(1, *5)))
    o.rest = lambda *a: ("own", a)
    print(o.rest(*[1, 2]))

    def given(o):
        yield o.default(*[4])
        yield o.default(*(4, 5), **{})
        yield o.named(*(4,), **{"k": 5, "j": 6})
        yield o.rest(*[1])
    print(list(given(o)))


def slices():
    xs = list(range(10))
    print(xs[slice(3)], xs[slice(2, 5)], xs[slice(None, None, 3)], slice(1, None), slice(None), slice(1, 2, 3))
    print(shown(slice), shown(slice, 1, 2, 3, 4), slice(1, 2) == slice(1, 2, None), slice(5).indices(3))


class Node:
    def __init__(self, name, n):
        self.name = name
        self.n = n

    @property
    def twice(self):
        return self.n * 2


def lookups():
    nodes = [Node("b", 2), Node("a", 3), Node("ab", 1)]
    print([o.name for o in sorted(nodes, key=operator.attrgetter("name"))], [o.n for o in sorted(nodes, key=operator.attrgetter("twice"))])
    nodes[0].later = 5
    print(operator.attrgetter("later")(nodes[0]), shown(operator.attrgetter("later"), nodes[1]), shown(operator.attrgetter("name", "n"), nodes[2]))
    f = functools.partial(pow, 2)
    print(f(5), f(5, 7), f(exp=3), functools.partial(Calls().default, 1)(), functools.partial(Calls().rest, 1, 2)(3, 4, 5))
    print(issubclass(Node, object), issubclass(Node, Node), issubclass(Node, Calls), issubclass(bool, int), shown(lambda: issubclass(1, Node)))


def finds():
    s = {1, "a", 2.0, (3,), True, 10**30}
    print([x in s for x in (1, 2, 3, "a", "b", 1.0, True, False, (3,), 10**30, None, -1)])
    print([x not in s for x in (1, 2, "a", "c")], shown(lambda: [] in s), 1 in frozenset([1]), "x" in set())


def orders():
    texts = ["b", "", "a\0", "a", "a\0\0", "abcdefgh", "abcdefg", "abcdefghi", "abcdefgh\0", "é", "日本", "z", "\U0001f600", "\uffff", "abcdefgha", "abcdefghb"]
    print(sorted(texts), sorted(texts, reverse=True) == sorted(texts)[::-1])
    print(sorted(texts, key=lambda t: t[1:]), max(texts), min(texts))
    texts.sort(key=len, reverse=True)
    print(texts)
    pairs = [("same", i) for i in range(20)] + [("same text of some length", i) for i in range(20)]
    pairs.sort(key=lambda p: p[0])
    print([i for _, i in pairs] == list(range(20)) * 2)


for part in (chains, pops, steps, spreads, slices, lookups, finds, orders):
    print(part.__name__)
    part()
