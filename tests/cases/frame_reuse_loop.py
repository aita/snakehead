"""An object made at each iteration of a loop into the same local: its frame storage may be reused
only when nothing reads the object before once the next is being made. The constructor's arguments
read it (an accumulator), pass it to an __init__ that only looks at it, or making the next one
raises and the local keeps the old one."""
from dataclasses import dataclass


class Acc:
    def __init__(self, n: int, name: str) -> None:
        self.name = name
        self.n = n


@dataclass
class D:
    n: int
    name: str


def larger(a: Acc | None, k: int) -> int:
    return k if a is None else a.n + k


class Peek:
    def __init__(self, other: "Peek | None", k: int) -> None:
        self.k = k
        self.seen = 0
        self.seen = self.look(other)

    def look(self, other: "Peek | None") -> int:
        return -1 if other is None else other.k


class Base:
    def __init__(self, k: int) -> None:
        self.k = k


class Sub(Base):
    def __init__(self, prev: "Sub | None", k: int) -> None:
        super().__init__(k)
        self.last = prev.k if prev is not None else 0


def plain() -> None:
    a = Acc(1, "a")
    for i in range(4):
        a = Acc(a.n * 2 + i, a.name + str(i))
        print(a.n, a.name)
    b = Acc(1, "b")
    for i in range(4):
        b = Acc(larger(b, i), b.name)
        print(b.n, b.name)
    d = D(1, "d")
    for i in range(4):
        d = D(d.n + i, d.name)
        print(d.n, d.name)


def fresh() -> None:
    p = Peek(None, -1)
    i = 0
    while i < 4:
        p = Peek(p, i)
        print(p.k, p.seen)
        i += 1
    s = Sub(None, 9)
    for j in range(1, 4):
        s = Sub(s, j)
        print(s.k, s.last)


def swap() -> None:
    p = Peek(None, -1)
    q = Peek(None, -2)
    for i in range(3):
        p = Peek(q, i)
        q = Peek(p, i + 10)
        print(p.seen, q.seen)


class Even:
    def __init__(self, n: int) -> None:
        self.n = n
        if n % 2 == 1:
            raise ValueError("odd")


def raised() -> None:
    e = Even(0)
    for i in [2, 3, 4, 5]:
        try:
            e = Even(i)
        except ValueError:
            print("kept", e.n)
    print(e.n)


def fresh_each() -> None:
    total = 0
    for i in range(3):
        a = Acc(i, "t")   # nothing reads the one before: in the frame
        total += a.n
    print(total)


def cond() -> None:
    p = Peek(None, -1)
    for i in range(4):
        p = Peek(p if i % 2 == 0 else None, i)
        print(p.seen)


plain()
fresh()
swap()
raised()
fresh_each()
cond()
