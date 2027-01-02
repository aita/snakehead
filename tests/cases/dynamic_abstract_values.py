# snakehead: mode=python
# A call of an abstract class that is a value: a parameter, an item, a variable, cls.
from abc import ABC, abstractmethod
class A(ABC):
    def __init__(self, v=0): self.v = v
    @abstractmethod
    def f(self): ...
    @abstractmethod
    def g(self): ...
class M(A):
    def f(self): return "M.f"
class B(M):
    def g(self): return "g"
def h(c, *a):
    try: return type(c(*a)).__name__
    except TypeError as e: return str(e)
print(h(B), h(A), h(M), h(B, 1), h(A, 2))
for c in (A, M, B): print(h(c))
kinds = {"a": A, "b": B}
print([h(k) for k in kinds.values()])
def mk(c=A): return c()
try: mk()
except TypeError as e: print(e)
print(mk(B).f())
k = A
try: k(**{"v": 3})
except TypeError as e: print(e)
class S(A):
    @classmethod
    def make(cls): return cls()
class T(S):
    def f(self): return 1
    def g(self): return 2
print(T.make().f())
try: S.make()
except TypeError as e: print(e)
try: A(1)
except TypeError as e: print(e)
