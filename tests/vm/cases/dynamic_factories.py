# SPDX-License-Identifier: MIT
# snakehead: mode=python
# collections, heapq, bisect, functools, operator and itertools with values of any types: dynamic
# code gets each in a form of its own (compiler/ocaml/src/syntax/twins.ml).
import bisect
import collections
import functools
import heapq
import itertools
import json
import operator
from collections import ChainMap, Counter, OrderedDict, defaultdict
from functools import cache, lru_cache, partial, reduce
from operator import attrgetter, itemgetter, methodcaller


def attempt(f):
    try:
        print(f())
    except (ValueError, KeyError, TypeError, AttributeError, IndexError) as e:
        print(type(e).__name__, e)


def defaults():
    d = defaultdict(int)
    for w in ["a", "b", "a"]:
        d[w] += 1
    print(d, d["z"], len(d), "a" in d, "q" in d, d.get("q"), d == {"a": 2, "b": 1, "z": 0})
    g = defaultdict(list)
    for w in ["apple", "bob", "avocado"]:
        g[w[0]].append(w)
    print(g, dict(g), sorted(g), list(g.items()), g.default_factory)
    n = defaultdict(lambda: defaultdict(set))
    n["x"]["y"].add(1)
    print(n["x"]["y"], len(n["x"]), isinstance(n, dict), isinstance(n, defaultdict), type(g), type(g).__name__)
    e = defaultdict(int, {"a": 1}, b=2)
    e |= {"c": 3}
    print(e | {"d": 4}, {"z": 0} | e, e.pop("a"), e.pop("nope", None), e.setdefault("k", 9), e)
    attempt(lambda: defaultdict(None)["x"])
    attempt(lambda: defaultdict(3))
    print(json.dumps(e), {**e}, e.copy(), [k for k in e], {k: v for k, v in e.items()})
    d.clear()
    print(d, bool(d), collections.defaultdict(list, [(1, [2])]))


def counters():
    c = Counter("abracadabra")
    print(c, c.most_common(2), c["a"], c["zz"], c.total(), sorted(c.elements()))
    c.update("aa")
    c.update({"q": 2}, b=1)
    c.subtract(["a", "b"])
    print(c, len(c), c == Counter(c), c + c, c - Counter("abr"), c & Counter("aab"), c | Counter(x=9))
    print(Counter([1, 1, "x"]), Counter(), Counter(a=2, b=0), +Counter(a=2, b=0), isinstance(c, dict))
    c += Counter("zz")
    del c["nothere"]
    print(c, max(c, key=c.get), Counter("ab") <= Counter("aabb"), Counter("ab") < Counter("ab"))


def ordered():
    o = OrderedDict([("a", 1), ("b", 2)], c=3)
    o.move_to_end("a")
    o.move_to_end("c", last=False)
    print(o, list(o), o.popitem(), o.popitem(last=False), o, OrderedDict())
    print(OrderedDict(a=1, b=2) == OrderedDict(b=2, a=1), OrderedDict(a=1, b=2) == {"b": 2, "a": 1})
    m = ChainMap({"a": 1}, {"a": 2, "b": 3})
    m["z"] = 5
    print(m, m["a"], m["b"], len(m), "b" in m, m.get("q", 0), m.new_child({"a": 0})["a"], m.parents, list(m))
    attempt(lambda: m["q"])


def heaps():
    h = [5, 1, 4, 2]
    heapq.heapify(h)
    heapq.heappush(h, 0)
    print(h, heapq.heappop(h), heapq.heapreplace(h, 9), heapq.heappushpop(h, 0), h)
    print(heapq.nsmallest(2, h), heapq.nlargest(2, h), heapq.nsmallest(2, ["bbb", "a", "cc"], key=len))
    print(list(heapq.merge([1, 4], [2, 3], key=None)), list(heapq.merge(["aa", "b"], ["c"], key=len, reverse=True)))
    p = []
    for item in [(2, "b"), (1, "a"), (3, "c")]:
        heapq.heappush(p, item)
    print([heapq.heappop(p) for _ in range(3)])
    attempt(lambda: heapq.heappop([]))
    a = [1, 3, 5]
    bisect.insort(a, 4)
    bisect.insort_left(a, 3)
    print(a, bisect.bisect(a, 3), bisect.bisect_left(a, 3), bisect.bisect(["a", "bb"], 1, key=len))


@cache
def fib(n):
    return n if n < 2 else fib(n - 1) + fib(n - 2)


@lru_cache(maxsize=2)
def square(n):
    print("square", n)
    return n * n


@functools.lru_cache
def plus(a, b=1):
    return a + b


def functions():
    print(fib(50), fib.cache_info(), [square(n) for n in [1, 2, 1, 3, 2]], square.cache_info())
    square.cache_clear()
    print(square.cache_info(), plus(1), plus(1, b=2), plus.cache_info())
    print(reduce(lambda a, b: a * b, [1, 2, 3, 4]), reduce(operator.add, [[1], [2]], []))
    attempt(lambda: reduce(operator.add, []))
    p = partial(pow, 2)
    q = partial(sorted, reverse=True)
    print(p(5), q([1, 3, 2]), partial(partial(max, 3), 4)(1), p.args)
    print(sorted(["b", "A", "c"], key=functools.cmp_to_key(lambda a, b: -1 if a.lower() < b.lower() else 1)))
    rows = [(1, "b", 3.5), (2, "a", 1.5)]
    print(sorted(rows, key=itemgetter(1)), itemgetter(0, 2)(rows[0]), itemgetter("k")({"k": 1}))
    print(attrgetter("real")(5), attrgetter("real", "imag")(5), methodcaller("split", "-")("a-b"), itemgetter(1))
    print(operator.mul("ab", 2), operator.contains([1, "x"], "x"), operator.not_(0), operator.countOf([1, 1, 2], 1))


def iterators():
    print(list(itertools.chain([1], "ab", (2.5,))), list(itertools.chain.from_iterable([[1], [2]])))
    print(list(itertools.accumulate([1, 2, 3])), list(itertools.accumulate([3, 1, 4], max)), list(itertools.accumulate([1], initial=5)))
    print([(k, list(g)) for k, g in itertools.groupby(["a", "b", "cc"], key=len)], [k for k, _ in itertools.groupby("aabb")])
    print(list(itertools.starmap(pow, [(2, 3), (3, 2)])), list(itertools.zip_longest([1, 2, 3], "a", [None], fillvalue="-")))


defaults()
counters()
ordered()
heaps()
functions()
iterators()
