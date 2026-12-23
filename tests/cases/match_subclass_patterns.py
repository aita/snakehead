"""isinstance() and class patterns with a subclass of a union's member class (narrowing the subject
to it), an or-pattern of class patterns binding the same name, and a literal pattern on a subject
already narrowed to one type."""
from dataclasses import dataclass


class A:
    def name(self) -> str:
        return "A"


class B(A):
    def __init__(self, k: int) -> None:
        self.k = k

    def name(self) -> str:
        return "B" + str(self.k)


@dataclass
class P:
    x: int


@dataclass
class Q(P):
    y: int


def n(v: A | int) -> str:
    if isinstance(v, B):
        return "B " + str(v.k) + " " + v.name()
    if isinstance(v, A):
        return v.name()
    return "int " + str(v)


def m(v: A | int) -> str:
    match v:
        case B(k=3):
            return "B3"
        case B():
            return "B " + str(v.k)
        case A():
            return "A"
        case _:
            return "o"


def q(v: P | str) -> str:
    match v:
        case Q(x, y):
            return f"Q{x},{y}"
        case P(x):
            return f"P{x}"
        case _:
            return v


print(n(B(1)), n(1), n(A()), m(B(2)), m(B(3)), m(A()), m(4))
print(q(Q(1, 2)), q(P(5)), q("s"))


@dataclass
class K:
    p: int
    q: str
def m4(v: K | int) -> str:
    match v:
        case K(p, "s") | K(p, "t"):
            return f"K{p}"
        case _:
            return "o"
print(m4(K(1, "s")), m4(K(2, "t")), m4(K(3, "u")), m4(3))


def m5(x: int | str) -> int:
    match x:
        case int():
            return 1
        case "a":
            return 0
        case s:
            return len(s)


def k(x: int | str | None) -> str:
    match x:
        case None:
            return "none"
        case str():
            return "str"
        case 0:
            return "zero"
        case 1 | 2:
            return "small"
        case n:
            return str(n * 10)


print(m5(1), m5("a"), m5("hello"))
print(k(None), k("q"), k(0), k(2), k(7))
