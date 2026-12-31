"""Patterns inside a class pattern on a generic class that is one member of a union: what the member's
parameters stand for is seen by the patterns within, in a generic function too."""
from dataclasses import dataclass


@dataclass(frozen=True)
class Nil:
    pass


@dataclass(frozen=True)
class Cons[T]:
    head: T
    tail: "Cons[T] | Nil"


@dataclass(frozen=True)
class Text[T]:
    a: T


@dataclass(frozen=True)
class Part[T]:
    a: T


def one(l: Cons[Text[str] | Part[int]] | Nil) -> str:
    match l:
        case Cons(Text(s), Nil()):
            return "one text " + s
        case Cons(Part(n), Cons(Text(s), _)):
            return f"part {n + 1} then {s}"
        case Cons(_, rest):
            return "more, " + one(rest)
        case _:
            return "none"


def in_generic[B](l: Cons[Text[str] | Part[B]] | Nil, other: B) -> tuple[str, B]:
    match l:
        case Nil():
            return ("none", other)
        case Cons(Text(s), Nil()) if s != "":
            return (s, other)
        case Cons(Part(b), _):
            return ("part", b)
        case _:
            return ("else", other)


empty = Nil()
a = Cons[Text[str] | Part[int]](Text("a"), empty)
b = Cons[Text[str] | Part[int]](Part(4), a)
c = Cons[Text[str] | Part[int]](Text(""), b)
for x in (a, b, c):
    print(one(x), in_generic(x, 9))
print(one(empty))
print(in_generic(Cons[Text[str] | Part[str]](Part("p"), empty), "q"))
