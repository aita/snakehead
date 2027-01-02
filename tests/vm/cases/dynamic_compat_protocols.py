# SPDX-License-Identifier: MIT
# snakehead: mode=python
# x op= v changing a list, a set or a dict in place, its target evaluated once; __iter__ and __next__,
# __int__, __float__, __round__, __reversed__; % formatting; str methods: found as dynamic_compat_sequences.py's
def a(x):
    return x


def t(name, f):
    try:
        print(name, repr(f()))
    except Exception as e:
        print(name, type(e).__name__, e)


def alias():
    l = [1, 2]
    m = l
    l *= 2
    print(m)
    s = {1, 2}
    q = s
    s |= {3}
    print(q)
    s &= {1, 3}
    print(q)
    s -= {1}
    print(q)
    s ^= {3, 4}
    print(q)
    d = {1: 2}
    e = d
    d |= {3: 4}
    print(e)
    d |= [(5, 6)]
    print(e)
    x = (1, 2)
    y = x
    x *= 2
    print(y, x)
    z = 'ab'
    z *= 2
    print(z)
    n = 5
    n -= 1
    n *= 3
    n //= 2
    n %= 4
    n **= 3
    n <<= 2
    n >>= 1
    n |= 3
    n &= 6
    n ^= 5
    n /= 2
    print(n)


calls = []

def k(i):
    calls.append(i)
    return i


class C:

    def __init__(self):
        self.items = [1]
        self.n = 0

    def __isub__(self, o):
        self.n -= o
        return self


def attrs():
    c = C()
    i = c.items
    c.items += [2]
    print(i)
    c.n += 3
    c -= 1
    print(c.n)
    xs = [1, 2, [3]]
    inner = xs[2]
    xs[k(0)] += 5
    xs[k(2)] += [4]
    xs[k(2)] *= 2
    print(xs, inner, calls)
    d = {'a': [1]}
    d['a'] += [2]
    d['b'] = 1
    d['b'] -= 3
    print(d)

    def get():
        calls.append('get')
        return c
    get().n += 1
    get().items[k(0)] += 1
    print(c.n, c.items, calls)


def err1():
    x = a(1)
    x += 'a'


def err2():
    x = a({1})
    x |= [2]


def err3():
    x = a(1)
    x **= 'a'


def err4():
    x = a([1])
    x *= 1.5


def err5():
    x = a([1])
    x += 1


def err6():
    x = a({1: 2})
    x |= 1


def err7():
    x = a('a')
    x -= 1


class It:

    def __init__(self, n):
        self.n = n

    def __iter__(self):
        return self

    def __next__(self):
        if self.n == 0:
            raise StopIteration
        self.n -= 1
        return self.n


class Gen:

    def __iter__(self):
        yield 1
        yield 2


class Bad:

    def __iter__(self):
        return 5


class BadSeq:

    def __getitem__(self, i):
        return 1 // (2 - i)


def unp(v):
    x, y = v
    return (x, y)


def ext(v):
    l = [0]
    l.extend(v)
    l += a(Gen())
    l[1:2] = a(Gen())
    return l


class F:

    def __float__(self):
        return 2.5

    def __int__(self):
        return 7

    def __round__(self, n=0):
        return n

    def __reversed__(self):
        return iter([3, 2])


alias()
attrs()
for i, f in enumerate([err1, err2, err3, err4, err5, err6, err7]):
    t("err" + str(i + 1), f)
t("it", lambda: list(a(It(3))))
t("it for", lambda: [x for x in a(It(3))])
t("it next", lambda: next(a(It(3))))
t("it next d", lambda: next(a(It(0)), 7))
t("it next stop", lambda: next(a(It(0))))
t("it in", lambda: 1 in a(It(3)))
t("it unpack", lambda: unp(a(It(2))))
t("it unpack3", lambda: unp(a(It(3))))
t("it unpack2", lambda: unp(a(It(1))))
t("it sum", lambda: sum(a(It(4))))
t("it zip", lambda: list(zip(a(It(4)), a(Gen()))))
t("it enum", lambda: list(enumerate(a(It(4)), 5)))
t("it sorted", lambda: sorted(a(It(4))))
t("it max", lambda: max(a(It(4))))
t("it tuple", lambda: tuple(a(It(4))))
t("it set", lambda: set(a(It(4))))
t("it dict", lambda: dict(a([Gen()])))
t("it join", lambda: "-".join(a(It(4))))
t("it extend", lambda: ext(a(It(3))))
t("gen", lambda: list(a(Gen())))
t("any", lambda: any(a(It(3))))
t("bad", lambda: list(a(Bad())))
t("badseq", lambda: list(a(BadSeq())))
t("iter none", lambda: list(a(C())))
t("unpack none", lambda: unp(a(C())))
t("join none", lambda: ",".join(a(C())))
t("in none", lambda: 1 in a(C()))
t("float", lambda: float(a(F())))
t("int", lambda: int(a(F())))
t("round", lambda: (round(a(F())), round(a(F()), 3)))
t("reversed", lambda: list(reversed(a(F()))))
t("%s", lambda: "%s %r" % (a([1, "a"]), {"b": 1}))
t("%(x)", lambda: "%(x)5.1f|%(y)-4s|%%" % {"x": 2.25, "y": "é"})
t("%(x) missing", lambda: "%(x)s" % {"y": 1})
t("%(x) incomplete", lambda: "%(x" % {"y": 1})
t("% flags", lambda: "%#x %#o %#X %08d %-8d| %+d % d %08.3d %8.3x|" % (255, 8, 255, -42, 42, 5, 5, 7, 10))
t("% neg", lambda: "%x %o %5d %05d" % (-255, -8, -3, -3))
t("% floats", lambda: "%e %E %g %G %010.2f %-10.2f| %+.1f" % (1.5, 1.5, 1e20, 1e-10, 3.14159, 2.5, 2.25))
t("% too few", lambda: "%s %s" % 1)
t("% too many", lambda: "%s" % (1, 2))
t("% wrong", lambda: "%d" % "a")
t("% wrongx", lambda: "%x" % 1.5)
t("% wrongf", lambda: "%f" % "a")
t("% c2", lambda: "%c" % "ab")
t("% c3", lambda: "%c" % 1.5)
t("% z", lambda: "%z" % 1)
t("% star", lambda: "%*d|%-*d|%.*f" % (5, 42, 5, 42, 1, 2.55))
t("% star s", lambda: "%*d" % ("a", 42))
t("% end", lambda: "abc %" % 1)
t("% width", lambda: "%99999999999999999999d" % 1)
t("% prec", lambda: "%.99999999999999999999d" % 1)
t("% list", lambda: "%s" % a([1]))
t("% dict plain", lambda: "abc" % {})
t("% list plain", lambda: "abc" % [])
t("% nan", lambda: "%d" % float("nan"))
t("% inf", lambda: "%d" % float("inf"))
t("split", lambda: (a("a,b,c").split(","), a("a,b,c").split(",", 1), a("a,b,c").rsplit(",", 1), a("a b").split(maxsplit=0)))
t("split e", lambda: a("a").split(""))
t("split 1", lambda: a("a").split(1))
t("split 3", lambda: a("a").split("a", 1, 2))
t("split k", lambda: a("a").split(foo=1))
t("split kp", lambda: a("a").split("a", sep="b"))
t("split n", lambda: a("a").split(",", "a"))
t("replace", lambda: (a("aaa").replace("a", "b"), a("aaa").replace("a", "b", 2), a("aaa").replace("a", "b", count=1)))
t("replace 1", lambda: a("a").replace("a"))
t("replace t", lambda: a("a").replace("a", 1))
t("replace k", lambda: a("a").replace("a", "b", foo=1))
t("strip", lambda: (a(" a ").strip(None), a("xax").strip("x"), a("xax").lstrip("x"), a("xax").rstrip("x")))
t("strip t", lambda: a("a").strip(1))
t("strip 2", lambda: a("a").strip("a", "b"))
t("find t", lambda: a("a").find(1))
t("find 0", lambda: a("a").find())
t("count t", lambda: a("a").count(1))
t("starts", lambda: (a("abc").startswith(("x", "ab")), a("abc").endswith(("x", "c")), a("abc").startswith("b", 1)))
t("starts t", lambda: a("a").startswith(1))
t("starts tt", lambda: a("a").startswith((1,)))
t("center", lambda: (a("a").center(4), a("a").ljust(4, "*"), a("a").rjust(4, "é"), a("7").zfill(3)))
t("center f", lambda: a("a").center(4, "ab"))
t("center t", lambda: a("a").center(4, 1))
t("center s", lambda: a("a").center("a"))
t("partition", lambda: (a("a.b.c").partition("."), a("a.b.c").rpartition("."), a("abc").partition("."), a("abc").rpartition(".")))
t("partition e", lambda: a("a").partition(""))
t("partition t", lambda: a("a").partition(1))
t("prefix", lambda: (a("abc").removeprefix("a"), a("abc").removesuffix("bc")))
t("prefix t", lambda: a("abc").removeprefix(1))
t("lines", lambda: (a("a\nb").splitlines(), a("a\nb").splitlines(True), a("a\nb").splitlines(keepends=True)))
t("tabs", lambda: (a("a\tb").expandtabs(), a("a\tb").expandtabs(4), a("a\tb").expandtabs(tabsize=2)))
t("tabs 2", lambda: a("a").expandtabs(1, 2))
t("upper 1", lambda: a("a").upper(1))
t("is", lambda: (a("1").isdecimal(), a("1").isnumeric(), a("a").isidentifier(), a("A b").istitle(), a("a").isascii(), a("a").isprintable(), a("a1").isalnum()))
t("casefold", lambda: a("Aß").casefold())
t("index t", lambda: a("abc").index("z"))
t("join i", lambda: ",".join(a(5)))
t("join s", lambda: ",".join(a("abc")))
