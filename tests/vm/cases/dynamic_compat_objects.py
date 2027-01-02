# SPDX-License-Identifier: MIT
# snakehead: mode=python
# with and an untyped __exit__, the order of evaluation, a KeyError's key, dataclasses, __format__,
# iteration ended by an operation's IndexError: found as dynamic_compat_sequences.py's
import math
import sys
from dataclasses import dataclass, field
def a(x): return x
def t(name, f):
    try:
        print(name, repr(f()))
    except Exception as e:
        print(name, type(e).__name__, e)
class W:
    def __init__(self, r): self.r = r
    def __enter__(self): return self
    def __exit__(self, t, v, tb):
        print("exit", v)
        return self.r
def w(r):
    with W(r) as x:
        raise KeyError("k")
    return "swallowed"
for r in [True, False, None, 1, 0, "", "x", [], [0]]:
    t("with", lambda: w(r))
class W2:
    def __enter__(self): pass
    def __exit__(self, t, v, tb): return True
def w2():
    with W2():
        1 / 0
    return "ok"
t("with2", w2)
def w3():
    try:
        raise TypeError("foo")
    except TypeError:
        with W2():
            raise KeyError("c")
        raise
t("with3", w3)
def order():
    calls = []
    def add(p, v):
        calls.append((p, v))
        return v
    print({add("k", k): add("v", v) for k, v in zip("ab", "cd")})
    print({add("k", 1): add("v", 2), add("k", 3): add("v", 4)})
    add("l", 1) + add("r", 2)
    d = {}
    d[add("sk", 1)] = add("sv", 2)
    [add("x", 1), add("x", 2)]
    add("a", 1) < add("b", 2) < add("c", 3)
    print(calls)
t("order", order)
def keyerr():
    s = a({5})
    for v in [(1,), "Q", (1, (2, "x"))]:
        try:
            s.remove(v)
        except KeyError as e:
            print(e.args[0] == v, e, repr(e))
    try:
        a({})[(1, 2)]
    except KeyError as e:
        k = e.args[0]
        print(k == (1, 2), k)
t("keyerr", keyerr)
@dataclass
class D:
    x: int
    y: str = "s"
@dataclass(frozen=True)
class F:
    x: int
    y: str
@dataclass(order=True, unsafe_hash=True)
class O:
    x: int
    y: float = 0.5
t("dc eq", lambda: (a(D(1)) == D(1), a(D(1)) == D(2), a(D(1)) != D(1), D(1) == D(1), a(D(1)) == 1))
t("dc repr", lambda: (a(D(1)), [a(F(1, "a"))], str(a(O(1)))))
t("dc hash", lambda: (hash(a(F(1, "a"))) == hash((1, "a")), hash(a(O(1))) == hash((1, 0.5)), len({a(F(1, "a")), a(F(1, "a"))}), {a(F(1, "a")): 5}[a(F(1, "a"))]))
t("dc unhash", lambda: hash(a(D(1))))
t("dc unhash2", lambda: {a(D(1)): 1})
t("dc order", lambda: (a(O(1)) < O(2), a(O(1)) >= O(1), sorted(a([O(3), O(1)]))))
t("dc order2", lambda: a(D(1)) < a(D(2)))
t("dc in", lambda: (a(D(1)) in a([D(1)]), a([D(1)]) == [D(1)], a([D(1)]).index(D(1)), a([D(1)]).count(D(1))))
t("sign", lambda: (math.copysign(1, a(-0.0)), a(-0.0), -a(0.0), [-0.0], a([-0.0])))
def sign(x):
    return math.copysign(1, x)
t("sign2", lambda: (sign(-0.0), sign(0.0)))
class Fm:
    def __format__(self, spec): return "fmt" + spec

class St:
    def __str__(self): return "str"
t("format", lambda: (f"{a(Fm())}", f"{a(Fm()):abc}", format(a(Fm())), format(a(Fm()), "q"), f"{a(St())}"))
t("format st", lambda: f"{a(St()):>5}")
class All:
    def __eq__(self, o): return True
t("range", lambda: (len(a(range(-sys.maxsize, sys.maxsize, 2))) == sys.maxsize, a(range(10)).count(All()), a(range(10)).index(All()), a(range(10)).count("x"), a(range(5)).count(2.0)))
class Mp:
    def __init__(self, d): self.d = d
    def keys(self): return self.d.keys()
    def __getitem__(self, i): return self.d[i]
def upd():
    d = a({})
    d.update(Mp({1: 2, 3: 4}))
    print(d, dict(a(Mp({5: 6}))))
t("update", upd)
class Sq:
    def __init__(self, d): self.d = d
    def __getitem__(self, i): return self.d[i]
t("seq fault", lambda: (list(a(Sq([1, 2]))), 2 in a(Sq([1, 2])), 5 in a(Sq([1, 2])), sum(a(Sq([1, 2])))))
class Pr:
    @property
    def p(self): return [][1]
    @property
    def q(self): return a(5).foo
t("prop", lambda: getattr(a(Pr()), "p", 7))
t("prop2", lambda: (getattr(a(Pr()), "q", 7), hasattr(a(Pr()), "q")))
class Nx:
    def __init__(self): self.it = iter([1, 2])
    def __iter__(self): return self
    def __next__(self): return next(self.it)
t("next", lambda: (list(a(Nx())), next(a(Nx())), [x for x in a(Nx())]))
t("float half", lambda: float(a("123\u00bd")))
t("float uni", lambda: (float(a("\u0661\u0662")), int(a("\u0661\u0662"))))
class Bm:
    def f(self): return 1
    def __eq__(self, o): return self is o
    def __hash__(self): return 5
t("hash method", lambda: (lambda m: hash(m.f) == hash(m.f))(a(Bm())))
class W3:
    def __enter__(self): return self
    def __exit__(self, t, v, tb):
        print(v, t is None, v is None)
        if v is not None:
            print(type(v).__name__, isinstance(v, KeyError), str(v))
        self.v = v
        return True
def w4():
    with W3() as x:
        raise KeyError("k")
    print(repr(x.v))
    with W3():
        pass
w4()
