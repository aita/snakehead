# SPDX-License-Identifier: MIT
# snakehead: mode=python
# isinstance(x, dict) of a dict of any keys, the exception a generator sees, an iterator that ended,
# hasattr() of built-in values, containers changed inside their loop or sort, errors in __eq__, find()
# in a text that nearly matches: found as dynamic_compat_sequences.py's
import sys
def a(x): return x
def t(name, f):
    try:
        print(name, repr(f()))
    except Exception as e:
        print(name, type(e).__name__, e)
def f1():
    d = a({1: 2})
    if isinstance(d, dict):
        print(d[1], len(d), d)
        d[3] = 4
        for k, v in d.items():
            print(k, v)
    print(d)
    e = a({"a": 2})
    if isinstance(e, dict) and "a" in e:
        e["b"] = 1
        e[5] = 6
    print(e)
t("isinstance dict", f1)
def f2(x):
    match x:
        case dict(z):
            z["new"] = 1
            return ("dict", z)
        case dict():
            return "never"
        case str():
            return "str"
        case int(n):
            return n + 1
        case _:
            return "other"
for v in [{}, {1: 2}, {"k": 5}, [1], "s", 5, None]:
    t("match", lambda: f2(v))
def gen():
    try:
        raise KeyError("caught")
    except KeyError:
        yield repr(sys.exception())
        yield repr(sys.exception())
    yield repr(sys.exception())
    yield 3
def f4():
    g = gen()
    print(next(g), repr(sys.exception()), next(g), next(g))
    try:
        raise TypeError("foo")
    except TypeError:
        h = gen()
        print(next(h), repr(sys.exception()), next(h), repr(sys.exception()), next(h), next(h), repr(sys.exception()))
    print(repr(sys.exception()))
t("gen exc", f4)
def g2():
    yield 1
    raise
def f5():
    try:
        try:
            print(1 // a(0))
        except ZeroDivisionError:
            for x in g2():
                print(x)
    except ZeroDivisionError as e:
        print("reraised", e)
t("raise in gen", f5)
def f6():
    l = [1, 2]
    it = iter(a(l))
    print(list(it))
    l.append(3)
    print(list(it), next(it, "end"))
    it = iter(a((1, 2)))
    print(list(it), list(it))
t("exhaust", f6)
def f7():
    for v in [[1], a((1,)), "a", a({}), a({1}), 1, 1.5, None, True, a(range(3))]:
        print([hasattr(v, n) for n in ["append", "add", "__len__", "__iter__", "keys", "upper", "real", "foo", "__add__", "__hash__", "index", "is_integer", "start"]])
t("hasattr", f7)
t("getattr", lambda: getattr(a([1]), "foo", 5))
t("getattr2", lambda: getattr(a([1]), "foo"))
def f8():
    l = a([3, 1, 2])
    def key(x):
        l.append(5)
        return x
    l.sort(key=key)
t("sort mod", f8)
def f10():
    s = a({1, 2, 3})
    for x in s:
        s.add(x + 10)
t("set change", f10)
def f11():
    s = a({1: 1, 2: 2, 3: 3})
    for x in s:
        s[x + 10] = 1
t("dict change", f11)
def f12():
    d = a({1: 1, 2: 2, 3: 3})
    for k, v in d.items():
        d[k] = v + 1
    print(d)
    for v in d.values():
        if v == 4:
            del d[3]
t("dict change values", f12)
def f13():
    d = a({1: 1})
    for k in d:
        d[2] = 2
        break
    for k in list(d):
        d[k + 5] = 1
    return d
t("dict no change", f13)
class M:
    def f(self): return 1
    def g(self): return 1
    def __eq__(self, o): return True
def f14():
    m = M()
    return (m.f == m.f, m.f == m.g, m.f != m.f, M().f == M().f)
t("method eq", f14)
class B1:
    def __hash__(self): return 1
    def __eq__(self, o): raise RuntimeError("cmp")
t("badcmp", lambda: {a(B1()), a(B1())})
t("badcmp2", lambda: a(B1()) in {a(B1())})
t("badcmp3", lambda: {a(B1()): 1}[a(B1())])
t("badcmp5", lambda: a([a(B1())]) == [a(B1())])
t("badcmp6", lambda: {1: a(B1())} == {1: a(B1())})
t("badcmp7", lambda: a([1, B1()]).index(5))
t("list kw", lambda: list(sequence=[1]))
t("tuple kw", lambda: tuple(sequence=[1]))
t("set kw", lambda: set(sequence=[1]))
t("list 2", lambda: list(a([1]), 2))
t("enumerate 3", lambda: enumerate([1], 2, 3))
t("sum kw", lambda: sum([1], start=2))
t("sorted 2", lambda: sorted([1], 2))
t("s1", lambda: a({1}).intersection_update([[]]))
t("s2", lambda: a({1}).intersection([[]]))
t("s3", lambda: a({1}).difference([[]]))
t("s4", lambda: a({1}).issubset([[]]))
def f15():
    s = "abcab" * 200000 + "da"
    n = "abcab" * 100000 + "da"
    print(s.find(n), s[:-1].find(n), s.rfind(n), s.count(n), n in s[:-1], len(s.split(n)), len(s.replace(n, "x")), s.rfind("b" + n), s.rfind("abcab" * 100000), s.find("ab" * 40), (n[::-1] + s).rfind(n[::-1]))
t("find long", f15)
