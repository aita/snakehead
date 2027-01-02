# snakehead: mode=python
# functools.total_ordering of a class that has orders from the one above it.
from functools import total_ordering
class B:
    def __init__(self, v): self.v = v
    def __eq__(self, o): return self.v == o.v
    def __gt__(self, o): print("B.gt"); return self.v > o.v
@total_ordering
class A(B):
    def __lt__(self, o): print("A.lt"); return self.v < o.v
print(A(12) > A(5), A(1) < A(2), A(1) <= A(1), A(1) >= A(2))
@total_ordering
class Z(B): pass
print(Z(1) < Z(2), Z(1) <= Z(1), Z(3) >= Z(3))
