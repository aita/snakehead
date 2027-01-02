# snakehead: mode=python
# functools.total_ordering below an abstract class, under a class with one more order, and of a dataclass.
import functools, dataclasses
from abc import ABC
class Base(ABC):
    def __init__(self, v): self.v = v
    def __eq__(self, o): return self.v == o.v
class M(Base):
    def __le__(self, o): return self.v <= o.v
@functools.total_ordering
class A(M):
    __slots__ = ()
class B(A):
    def __lt__(self, o): print("B.lt"); return self.v < o.v
print(A(1) < A(2), A(2) >= A(2), A(1) > A(2), B(1) < B(2), B(3) >= B(2), B(1) > B(2))
@functools.total_ordering
@dataclasses.dataclass
class P:
    x: int
    def __ge__(self, o): return self.x >= o.x
print(P(1) < P(2), P(2) <= P(2))
