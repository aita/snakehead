# SPDX-License-Identifier: MIT
# snakehead: mode=python
class C:
    x: int = 1
    y: str
    def f(self): return self.x
print(C.x, C().x, C().f())
c = C(); c.x = 5; c.y = "a"; print(c.x, C.x, c.y)
C.x = 9; print(C().x, c.x)
from typing import Optional, ClassVar
class Node:
    next: "Optional[Node]" = None
    items: list = None
    n: ClassVar[int] = 3
    def __init__(self, v): self.v = v
    def add(self, x):
        if self.items is None: self.items = []
        self.items.append(x)
        return self
a = Node(1); a.next = Node(2); print(a.next.v, a.next.next, a.add(3).items, a.next.items, Node.n)
