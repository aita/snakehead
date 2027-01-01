# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Calls of function values and methods in dynamic code: keywords, defaults, CPython's TypeErrors;
# attributes added after __init__ (docs/design/microcontroller.md 9.8).
def f(a, b=2):
    return a * 10 + b
def calls():
    g = f
    print(g(1), g(1, 3))
    print(g(1, b=5), g(a=4))
    h = lambda x, y=100: x + y
    print(h(1), h(1, 2), h(x=3))
    try:
        g()
    except TypeError as e:
        print("TE", e)
calls()

class C:
    def __init__(self, k=3):
        self.k = k
    def m(self, a, b=10, c="s"):
        return f"{self.k} {a} {b} {c}"
def f3(a, b, c=0):
    return a + b + c
def methods():
    o = C()
    print(o.m(1), o.m(1, c="z"), o.m(a=2, b=3))
    bm = o.m
    print(bm(5, b=6))
    g = f3
    for call in (lambda: g(1, 2, 3, 4), lambda: g(1, z=2), lambda: g(1, a=2), lambda: g(), lambda: g(1)):
        try:
            print(call())
        except TypeError as e:
            print("TE", e)
    try:
        o.m()
    except TypeError as e:
        print("TE", e)
    print(C(k=9).k)
methods()

class P2:
    def __init__(self, x):
        self.x = x
    def later(self):
        self.z = self.x * 2
class Q(P2):
    pass
def attrs():
    p = P2(1)
    p.y = 5
    print(p.x, p.y, hasattr(p, "y"), hasattr(p, "w"), getattr(p, "y", 0))
    p.y += 1
    print(p.y)
    q = Q(3)
    q.tag = "t"
    q.later()
    print(q.tag, q.z)
    try:
        print(p.w)
    except AttributeError as e:
        print("AE", e)
attrs()

# a function with keyword-only parameters as a value
def fk(a, b=2, *, c=3):
    return a + b * c
def kwonly():
    g = fk
    print(g(1), g(1, c=10), g(a=1, b=1))
kwonly()

# a local read before its assignment: UnboundLocalError
def fu(flag):
    if flag:
        x = 1
    return x
def unbound():
    print(fu(True))
    try:
        print(fu(False))
    except UnboundLocalError as e:
        print("ULE", e)
    except NameError as e:
        print("NE", e)
unbound()

def unbound2():
    try:
        print(y)
    except UnboundLocalError as e:
        print("UB", e)
    y = 1
    print(y)

unbound2()

# calls the dispatch loop makes itself (docs/design/microcontroller.md, 9.8): constant defaults
# filled in, a closure's captures, a bound method's object; a nested def returned and called
# with its defaults
def fd(a, b=2, c="x", d=None, e=1.5, t=True):
    return str(a) + str(b) + c + str(d) + str(e) + str(t)
def made(k):
    def inner(v, w=10):
        return v * k + w
    return inner
class Base:
    def __init__(self, base):
        self.base = base
    def m(self, x, y=5):
        return self.base + x + y
def down(n, acc=0):
    if n == 0:
        return acc
    return down(n - 1, acc + 1)
def in_loop():
    h = fd
    print(h(1), h(1, 3), h(1, 3, "z", 4, 2.5, False))
    inn = made(3)
    print(inn(2), inn(2, 0))
    o = Base(100)
    bm = o.m
    print(bm(1), bm(1, 1), o.m(2), o.m(2, 0))
    d = down
    print(d(50))   # (under the 64 frames of a 32-bit VM)
    try:
        h()
    except TypeError as e:
        print("TypeError", e)
in_loop()
# calls with keywords, pushed by the loop as well: bound by name, a closure's and a bound
# method's included; a deep recursion of them (under the VM's 64 frames on 32 bits)
def down_kw(n, step=1, acc=0):
    if n == 0:
        return acc
    f = down_kw
    return f(acc=acc + 1, n=n - step)
def keywords():
    print(down_kw(n=50), down_kw(n=6, step=2))
    inn = made(4)
    print(inn(w=1, v=3), inn(3, w=0))
    o = Base(10)
    bm = o.m
    print(bm(y=0, x=1), o.m(x=2), o.m(1, y=7))
    g = down_kw
    for bad in [lambda: g(m=1), lambda: g(1, n=2), lambda: bm(y=1)]:
        try:
            bad()
        except TypeError as e:
            print("TypeError", e)
keywords()
