# SPDX-License-Identifier: MIT
# snakehead: mode=python
# __mro__, __bases__, __subclasses__(), a class's __dict__ and dir() (stdlib/_dyn_classes.py)
import sys
from dataclasses import dataclass, field
from enum import Enum
class Err(ValueError):
    code = 3
print(Err.__mro__, Err.__bases__, [c.__name__ for c in ValueError.__mro__], OSError.__base__, bool.__mro__, int.__bases__)
class D(dict):
    def extra(self): return 1
print(D.__mro__, D.__base__, "extra" in dir(D()), "items" in dir(D))
@dataclass
class P:
    x: int
    y: int = 2
    tags: list = field(default_factory=list)
print([n for n in dir(P(1)) if n[0] != "_"], [n for n in P.__dict__ if n[0] != "_"], "__eq__" in P.__dict__)
class Base:
    registry = {}
    def handle_a(self): return "a"
    def handle_b(self): return "b"
class Child(Base):
    def handle_c(self): return "c"
c = Child()
print([getattr(c, n)() for n in dir(c) if n.startswith("handle_")])
for klass in type(c).__mro__:
    for name, value in klass.__dict__.items():
        if name.startswith("handle"): print(klass.__name__, name, value(c))
c.z = 1; Child.w = 5; setattr(Child, "v", 6)
print([n for n in dir(c) if n[0] != "_"], [n for n in vars(Child) if n[0] != "_"], vars(c), Child.__dict__["w"])
def walk(cls, depth=0):
    print("  " * depth + cls.__name__)
    for s in cls.__subclasses__(): walk(s, depth + 1)
walk(Base)
class Color(Enum):
    RED = 1
print(Color.__mro__[0], Color.__bases__, issubclass(Color, Enum))
print(any("handle" in b.__name__ for b in Child.__mro__), Child.mro() == list(Child.__mro__), type(c).__mro__[1] is Base)
def locals_():
    class In(Base): pass
    return In
print([k.__name__ for k in locals_().__mro__])
class Meta1: 
    "docs"
    __slots__ = ("a", "b")
print(Meta1.__dict__["__doc__"], "a" in Meta1.__dict__, dir(3)[:4], dir("")[-3:], "__len__" in dir([]))
class WithDir:
    def __dir__(self): return ["b", "a"]
print(dir(WithDir()))
class A2: pass
class B2(A2): pass
class C2(A2): pass
class D2(B2, C2): pass
print(D2.__mro__, D2.mro(), B2.__bases__, D2.__bases__, D2.__base__, A2.__bases__)
print([c.__name__ for c in D2.__mro__], [k.__name__ for k in A2.__subclasses__()])
print(type(D2()).__mro__[1].__name__)
class A3:
    x = 1
    def f(self): pass
    @staticmethod
    def s(): pass
    @property
    def p(self): return 1
print("x" in A3.__dict__, "f" in A3.__dict__, "q" in A3.__dict__, A3.__dict__["x"])
print([k for k in A3.__dict__ if not k.startswith("__")])
print([k for k, v in vars(A3).items() if callable(v) and not k.startswith("_")])
print(A3.__dict__.get("zz"), A3.__dict__["f"](A3()))
class A4:
    x = 1
    def __init__(self): self.y = 2
    def m(self): pass
a = A4()
print([n for n in dir(a) if not n.startswith("__")])
print([n for n in dir(A4) if not n.startswith("__")])
print("append" in dir([]), "upper" in dir(str))
for n in sorted(dir(a)):
    if n.startswith("m"): print(n, callable(getattr(a, n)))
