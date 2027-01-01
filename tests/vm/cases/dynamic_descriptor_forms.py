# SPDX-License-Identifier: MIT
# snakehead: dynamic
# Descriptors whose class is known when compiled, and those whose class is not (Syntax.Descriptors.exact)
import traceback
class Get:
    def __init__(self, n=0): self.n = n
    def __get__(self, o, c=None): return ("get", self.n, None if o is None else type(o).__name__, c.__name__)
class GetSet(Get):
    def __set__(self, o, v): o.log.append(("set", self.n, v))
class SetOnly:
    def __set__(self, o, v): o.log.append(("only", v))
class DeleteOnly(Get):
    def __delete__(self, o): o.log.append("deleted")
class All(GetSet, object):
    def __delete__(self, o): o.log.append(("all", self.n))

class C:
    a = Get(1)
    b = GetSet(2)
    s = SetOnly()
    d = DeleteOnly(3)
    e = All(4)
    def __init__(self): self.log = []
class E(C): pass

def attempt(f, *a):
    try: return f(*a)
    except (AttributeError, TypeError) as x: return type(x).__name__ + ": " + str(x)
def delete(o, n):
    if n == "a": del o.a
    elif n == "b": del o.b
    elif n == "s": del o.s
    elif n == "d": del o.d
    else: del o.e
for o in (C(), E()):
    print(o.a, o.b, type(o.s).__name__, o.d, o.e)
    o.b = 5; o.s = 6; o.e = 7
    print(attempt(setattr, o, "d", 8), attempt(delete, o, "b"), attempt(delete, o, "s"), attempt(delete, o, "a"))
    del o.d; del o.e
    print(o.log, sorted(o.__dict__))
    # a value of the object's own goes before one without __set__ and __delete__, until it is deleted
    o.a = "own"; print(o.a, hasattr(o, "a"), getattr(o, "a"), sorted(o.__dict__))
    del o.a; print(o.a, attempt(delete, o, "a"))
    setattr(o, "a", None); print(o.a); o.a = 2; o.a += 1; print(o.a)
    o.a = [1]; o.a.append(2); print(o.a)
print(C.a, E.b, C.e)

# a value stored by __get__, which is called once for each object
class Lazy:
    calls = 0
    def __init__(self, f): self.f = f; self.name = f.__name__
    def __get__(self, o, c=None):
        if o is None: return self
        Lazy.calls += 1
        v = o.__dict__[self.name] = self.f(o)
        return v
class Named:
    def __set_name__(self, c, n): self.n = n
    def __get__(self, o, c=None):
        Lazy.calls += 1
        setattr(o, self.n, c.__name__)
        return "first"
class L:
    def __init__(self, k): self.k = k
    @Lazy
    def twice(self): return self.k * 2
    who = Named()
def total(xs):
    t = 0
    for x in xs: t += x.twice
    return t
xs = [L(i) for i in range(50)]
for i, x in enumerate(xs):   # (other attributes before it, in some)
    if i % 3 == 0: x.one = 1
    if i % 7 == 0: x.two = x.three = x.four = x.five = x.six = x.seven = 2
print(total(xs), total(xs), total(xs), Lazy.calls)
print([x.who for x in xs[:3]], [x.who for x in xs[:3]], Lazy.calls)
for x in xs: x.twice = x.k
print(total(xs), total(xs), xs[21].seven, xs[21].twice, vars(xs[1]))
for x in xs[::2]: del x.twice
print(total(xs), Lazy.calls)

# a base's descriptor that the class gives another value is none there
class Value:
    def __set_name__(self, c, n): self.n = n
    def __repr__(self): return "value " + self.n
class Below(C):
    a = Value()
    b = 7
k = Below(); print(Below.a, Below.b, k.a, k.b); k.a = k.b = 1; print(k.a, k.b, k.log); del k.a, k.b; print(k.a, k.b, attempt(delete, k, "a"))

# a class that answers for what it lacks is not asked for what the descriptors keep
class Asks:
    a = Get(7)
    def __getattr__(self, n): print("asked", n); return n
k = Asks(); print(k.a, k.b); k.a = 1; print(k.a)

# ... nor one that hears of stores for where they are kept
class Hears:
    a = Get(9)
    def __setattr__(self, n, v): print("store", n, v); object.__setattr__(self, n, v)
k = Hears(); k.a = 1; print(k.a); k.b = 2

# classes that are not surely the one the name says
class Made:
    def __new__(cls, *a): return Get(8)
    def __get__(self, o, c=None): return "never"
    def __set__(self, o, v): print("never")
class M:
    x = Made()
m = M(); print(m.x); m.x = 1; print(m.x)
# hasattr() of one whose __get__ raises, and the error itself
class Bad:
    def __get__(self, o, c=None):
        if o is None: return self
        raise AttributeError("none here") if o.quiet else ValueError("loud")
class B:
    x = Bad()
    def __init__(self, quiet): self.quiet = quiet
print(hasattr(B(True), "x"), getattr(B(True), "x", "default"), attempt(lambda: B(True).x))
try: hasattr(B(False), "x")
except ValueError as e: print(e)
# the frames of a traceback: none of the property's that the compiler makes
class Raises:
    def __get__(self, o, c=None): raise ValueError("g")
    def __set__(self, o, v): raise ValueError("s")
class Own:
    def __get__(self, o, c=None): raise ValueError("n")
class R:
    x = Raises()
    y = Own()
def store(o): o.x = 1
def frames(f, o):
    try: f(o)
    except ValueError as e: print([(x.name, x.lineno) for x in traceback.extract_tb(e.__traceback__)])
def read(o): return o.x
def read_own(o): return o.y
for f in (read, store, read_own): frames(f, R())
B(False).x
