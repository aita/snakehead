# snakehead: mode=python
"""vars(x) of objects of several kinds, and of what has none."""
class P: pass
def f(x):
    try: return vars(x)
    except TypeError as e: return "TypeError", str(e)
p = P(); p.b = 1; p.a = 2
print(f(p), f(3), f("a"), f(P()))
from dataclasses import dataclass
@dataclass
class D:
    x: object
    y: int = 2
print(f(D([1])), D(1).__dict__)
class A:
    k = 1
    def __init__(self): self.p2 = 1; self.p1 = 2; self.setup()
    def setup(self): self.late = 0
class B(A):
    def setup(self): self.late = 2; self.other = 1
    @property
    def pr(self): return 1
print(f(A()), f(B()))
class SL:
    __slots__ = ("a",)
    def __init__(self): self.a = 1
class Child(SL):
    def __init__(self): super().__init__(); self.c = 2

try: SL().__dict__
except (AttributeError, TypeError): print("AE")
