# snakehead: mode=python
# Abstract classes of two modules, and dataclasses, called as values.
import dynabstractvalues_lib, abc
from dataclasses import dataclass
class C(dynabstractvalues_lib.Base):
    def __init__(self, n): super().__init__(n + 1)
    def other(self): return 1
class D(C):
    @property
    def name(self): return "D%d" % self.n
@dataclass
class E(abc.ABC):
    x: int = 0
    @abc.abstractmethod
    def f(self): ...
@dataclass
class F(E):
    def f(self): return self.x
class Plain:
    @abc.abstractmethod
    def f(self): ...
def make(c, *a, **k):
    try: return c(*a, **k)
    except TypeError as e: return e
print(make(dynabstractvalues_lib.Base, 1), make(C, 1), make(C), make(D, 1).name)
print(make(E, 3), make(E), make(F, x=4), make(F).f())
reg = {c.__name__: c for c in (C, D, E, F)}
for n in sorted(reg): print(n, type(make(reg[n], 2)).__name__)
print([type(make(c, 5)).__name__ for c in reg.values()], list(map(lambda c: str(make(c, 1))[:5], [C, E, F])))
