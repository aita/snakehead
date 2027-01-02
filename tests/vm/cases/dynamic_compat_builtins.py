# SPDX-License-Identifier: MIT
# snakehead: mode=python
# math functions, format specs, slices, dicts, sets and big ints of dynamic code: found as
# dynamic_compat_sequences.py's
import math


def a(x):
    return x


def t(name, f):
    try:
        print(name, repr(f()))
    except Exception as e:
        print(name, type(e).__name__, e)


big = 2**100

def setslice():
    l = a([1, 2, 3, 4, 5])
    l[1:3] = [9]
    print(l)
    l[::2] = [0, 0]
    print(l)
    del l[0]
    print(l)
    del l[-1:]
    print(l)
    l[5:5] = a((7, 8))
    print(l)
    l[0:0] = 'ab'
    print(l)
    l[::2] = [1]


def dictops():
    d = a({})
    d['a'] = 1
    d[1] = 2
    d[1, 2] = 3
    print(d, len(d), d.get('a'), d.get('z', 5), 'a' in d, (1, 2) in d)
    d.setdefault('q', []).append(1)
    print(d)
    print(d.pop('q'), d.pop('zz', None), d.popitem(), d)
    del d['a']
    print(d)
    print(list(d.items()), list(d.values()), list(d), d == {1: 2})
    d.update({'x': 1}, y=2)
    print(d)
    d.update(z=3)
    print(d)
    for k in d:
        print(k, end=' ')
    for k, v in d.items():
        print(k, v, end=';')
    print()
    d.pop('nope')


def setops():
    s = a({3, 1, 2})
    print(s, len(s), 1 in s, s | {5}, s & {1, 9}, s - {1}, s ^ {1, 7}, s <= {1, 2, 3, 4}, s == {1, 2, 3}, s > {1})
    s.add(10)
    s.discard(99)
    s.update([7], (8,))
    print(sorted(s))
    print(s.isdisjoint([100]), s.issubset(range(20)), s.issuperset([1]))
    print(s.union([1], [44]) >= s, s.intersection([1, 2]), sorted(s.difference([1])), {1, 2}.symmetric_difference([2, 3]))
    s.remove(77)


def lam():
    try:
        raise ValueError('x', 2)
    except ValueError as e:
        a({})['k']
    except KeyError as e:
        a([])[1]
    except (IndexError, KeyError) as e:
        print(e, repr(e))
    try:
        try:
            1 // a(0)
        finally:
            print('fin')
    except ArithmeticError as e:
        print(type(e).__name__, e)


t("log big", lambda: math.log(10**1000))
t("log10 big", lambda: math.log10(10**1000))
t("log2 big", lambda: math.log2(2**2000))
t("log2 bigA", lambda: math.log2(a(2**2000)))
t("logA big", lambda: math.log(a(10**1000)))
t("log b", lambda: math.log(32, 2))
t("log b A", lambda: math.log(a(32), a(2)))
t("log inf", lambda: math.log(float("inf")))
t("log infA", lambda: math.log(a(float("inf"))))
t("log -1", lambda: math.log(a(-1)))
t("log 0", lambda: math.log(a(0)))
t("sqrt -1", lambda: math.sqrt(a(-1)))
t("sqrt big", lambda: math.sqrt(a(10**400)))
t("floor", lambda: (math.floor(a(2.5)), math.ceil(a(2.5)), math.trunc(a(-2.5)), math.floor(a(3)), math.floor(a(1e30))))
t("floor inf", lambda: math.floor(a(float("inf"))))
t("fact", lambda: math.factorial(a(20)))
t("fact -", lambda: math.factorial(a(-1)))
t("gcd", lambda: (math.gcd(a(12), 18), math.lcm(a(4), 6), math.gcd(), math.gcd(a(big), 2**70)))
t("isqrt", lambda: (math.isqrt(a(17)), math.isqrt(a(big))))
t("hypot", lambda: (math.hypot(a(3), 4), math.dist(a([1, 2]), [4, 6])))
t("fsum", lambda: math.fsum(a([0.1] * 10)))
t("comb", lambda: (math.comb(a(5), 2), math.perm(a(5), 2), math.perm(a(5))))
t("copysign", lambda: math.copysign(a(1), -0.0))
t("isnan", lambda: (math.isnan(a(1.0)), math.isinf(a(1)), math.isfinite(a(2)), math.isclose(a(1.0), 1.0)))
t("fmod", lambda: math.fmod(a(-10), 3))
t("modf", lambda: (math.modf(a(2.5)), math.frexp(a(8))))
t("pow", lambda: (math.pow(a(2), 0.5), math.exp(a(1)), math.degrees(a(1))))
t("split sp", lambda: a("  a b ").split())
t("empty", lambda: (a("a").strip("a"), a("").upper(), a("a").replace("a", ""), a("")[0:], a("a")[5:], a("a").removeprefix("a"), "" + a("")))
t("fmt", lambda: (f"{a(5):>4}|{a(2.5):.2f}|{a('x'):^3}|{a(True)}|{a(True):d}|{a(5):b}|{a(1234567):,}|{a(0.5):%}"))
t("fmt e", lambda: f"{a('x'):d}")
t("fmt l", lambda: f"{a([1]):5}")
t("fmt l2", lambda: f"{a([1])}")
t("fmt n", lambda: f"{a(None):5}")
t("format", lambda: (format(a(5), "x"), format(a("s"), ">3")))
t("type", lambda: (type(a(1)).__name__, type(a("")).__name__, type(a([])).__name__, type(a(None)).__name__, type(a({})).__name__, type(a(set())).__name__))
t("cmp mix", lambda: (a(1) == a("1"), a(None) == a(0), a(1) != a("1"), a([]) == a(()), a(1) == a(1.0), a(True) == a(1)))
t("chain", lambda: 1 < a(2) < 3)
t("slice step", lambda: (a([1, 2, 3, 4])[::-1], a("abcd")[::-2], a((1, 2, 3))[-2:], a([1, 2])[::0]))
t("setslice", setslice)
t("dictops", dictops)
t("setops", setops)
t("minmax", lambda: (min(a(3), 1, 2), max(a([1, 5, 2])), min(a("hello")), max(a([1, 2]), key=lambda v: -v), min(a([]), default=0)))
t("sorted", lambda: (sorted(a([3, 1, 2]), reverse=True), sorted(a(["b", "A"]), key=lambda s: s.lower())))
t("cond", lambda: a(0) or a([]) or "x")
t("bigops", lambda: (big + 1, big - big, -big, big // 3, big % 7, big * big, big >> 90, big & 0xff, big | 1, big == big + 0, ~big, big / 2, big ** 2 > big, bool(big), hash(big), float(big), int(float(big))))
t("float repr", lambda: (0.1 + a(0.2), a(1e100), a(1.0), a(1e-7), 1 / a(3)))
t("str idx", lambda: (a("héllo")[1], a("héllo")[-1], len(a("héllo")), a("a") < a("b"), a("ab") * 2, a("abc").find("c")))
