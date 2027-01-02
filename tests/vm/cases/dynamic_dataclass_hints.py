# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The fields of dataclasses, whose hints are only a guess at what they hold."""
from dataclasses import dataclass, field
from typing import Optional
@dataclass
class A:
    x: float
    n: int = None
    b: bool = 0
    l: list[float] = field(default_factory=lambda: [1, 2])
    o: Optional[int] = None
    s: str = "s"
    k: float = field(default=3)
@dataclass
class B(A):
    z: "list[int]" = field(default_factory=list)
a = A(1); print(a); a.x = 3; a.o = True; print(a, a.x / 2); a.s = 5; print(a)
b = B(2.5, z=[1, "q"]); b.l.append("t"); print(b, b == B(2.5), B(1, 2, 3))
def g(v): return A(v)
print(g(True), g("x"), g([1]))
xs = [1]; c = A(1.0, l=xs); xs.append(2); print(c.l is xs, c)
