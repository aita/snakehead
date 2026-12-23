"""A field read through a union's field, itself a union (a name of the reader for each level), and
a member that is a property in one class of the union and a field in another."""

from dataclasses import dataclass


@dataclass
class A:
    line: int


@dataclass
class B:
    line: int


@dataclass
class X:
    r: A | B


@dataclass
class Y:
    r: A | B


@dataclass
class P:
    node: X | Y


class Half:
    def __init__(self, n: int) -> None:
        self.n = n

    @property
    def twice(self) -> int:
        return self.n * 2


class Sub(Half):
    pass


@dataclass
class Twice:
    twice: int


@dataclass
class Text:
    twice: str


def line(p: P) -> int:
    return p.node.r.line


def among(p: P) -> bool:
    return p.node.r.line in (1, 2) or 5 < p.node.r.line < 9


def make(n: int) -> X | Y:
    print("make", n)
    return X(A(n)) if n > 0 else Y(B(n))


def twice(r: Half | Twice) -> int:
    return r.twice


def shown(r: Sub | Text) -> str:
    return f"{r.twice}"


def main() -> None:
    print(line(P(X(A(3)))), line(P(Y(B(4)))))
    print(make(1).r.line, make(-1).r.line + make(2).r.line)
    print(among(P(X(A(2)))), among(P(X(A(4)))), among(P(Y(B(7)))))
    print(twice(Half(4)), twice(Twice(5)), twice(Sub(6)))
    print(shown(Sub(1)), shown(Text("c")))


if __name__ == "__main__":
    main()
