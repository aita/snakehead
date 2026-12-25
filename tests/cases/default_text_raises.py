"""The text of an object whose __repr__ raises, or whose dataclass __repr__ does (a long int, a deep nesting),
through the default __str__ and __format__: the error comes before what follows."""

from dataclasses import dataclass


class A:
    def __init__(self, n: int) -> None:
        self.n = n

    def __repr__(self) -> str:
        if self.n > 2:
            raise ValueError(f"n {self.n}")
        return f"A{self.n}"


class B(A):
    def __str__(self) -> str:
        t = repr(self)
        print("after", self.n)
        return "B:" + t


@dataclass
class P:
    x: int
    y: "P | None" = None


@dataclass
class Q(P):
    def __str__(self) -> str:
        t = repr(self)
        print("after q")
        return "Q:" + t


def show(b: A) -> None:
    try:
        t = f"{b}"
        print("made", t)
        t = str(b)
        print("made", t)
    except ValueError as e:
        print("error", e)


def showp(b: P) -> None:
    try:
        t = f"{b}"
        print("made", t)
    except ValueError as e:
        print("error", type(e).__name__)
    try:
        t = str(b)
        print("made", t)
    except ValueError as e:
        print("error", type(e).__name__)
    try:
        t = repr(b)
        print("made", t)
    except ValueError as e:
        print("error", type(e).__name__)


show(A(1))
show(A(3))
show(B(1))
show(B(3))
showp(P(1))
showp(P(10**5000))
showp(P(1, P(10**5000)))
showp(Q(1))
showp(Q(10**5000))
deep = P(0)
for i in range(100000):
    deep = P(i, deep)
try:
    s = f"{deep}"
    print("made")
except RecursionError:
    print("deep")
