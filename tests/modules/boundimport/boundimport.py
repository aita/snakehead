# SPDX-License-Identifier: MIT
# Generic classes of another module named in annotations here, where the names of their bounds are not
# imported, or name something else.
import boundheap
from boundheap import Crate, Heap


class Sized:
    pass


class Box:
    def __init__(self, n: int) -> None:
        self.n = n

    def size(self) -> int:
        return self.n


class Square(boundheap.Shape):
    def area(self) -> int:
        return 9


def drain(h: Heap[str]) -> str:
    return h.get() + h.get()


def main() -> None:
    h: Heap[int] = Heap()
    h.put(3)
    h.put(1)
    print(h.get(), h.get())
    s: Heap[str] = Heap()
    s.put("b")
    s.put("a")
    print(drain(s))
    c: Crate[Box] = Crate()
    c.put(Box(2))
    c.put(Box(5))
    print(c.total(), isinstance(c, Sized))
    f: boundheap.Floor[Square] = boundheap.Floor(Square())
    print(f.area())


main()
