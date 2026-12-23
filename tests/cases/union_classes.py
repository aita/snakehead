# SPDX-License-Identifier: MIT
"""== and != on a union of classes (recursive ones too), and such a union as a dict key and a
set element: frozen dataclasses hashed by their fields, tuples of them, None beside them."""
from dataclasses import dataclass
from enum import Enum


class Op(Enum):
    ADD = 1
    MUL = 2


@dataclass(frozen=True)
class Num:
    value: int


@dataclass(frozen=True)
class Name:
    name: str
    line: int


@dataclass(frozen=True)
class Bin:
    op: Op
    left: "Expr"
    right: "Expr"


@dataclass(frozen=True)
class Call:
    fn: "Expr"
    args: tuple["Expr", ...]
    star: "Expr | None"


Expr = Num | Name | Bin | Call


@dataclass
class Cell:
    v: int


@dataclass
class Row:
    cells: list["Cell | Row"]


class Token:
    def __init__(self, n: int) -> None:
        self.n = n


def eq(a: Expr, b: Expr | None) -> bool:
    return a == b


def ne(a: Expr | None, b: Expr | None) -> bool:
    return a != b


def main() -> None:
    x = Name("x", 1)
    e: Expr = Bin(Op.ADD, x, Num(2))
    c: Expr = Call(x, (Num(1), e), None)
    c2: Expr = Call(Name("x", 1), (Num(1), Bin(Op.ADD, Name("x", 1), Num(2))), None)
    c3: Expr = Call(Name("x", 1), (Num(1),), Num(3))
    print(eq(e, e), eq(e, c), eq(c, c2), eq(c, c3), eq(c, None), ne(None, None), ne(c, c2), ne(None, c))
    # one member, a narrower union and None against the whole
    nn: Num | Name = Num(2)
    print(e == nn, nn == Num(2), Num(3) == nn, c == Call(x, (), None))
    # keys
    seen: dict[Expr, str] = {c: "call", e: "bin", Num(2): "two"}
    print(seen[c2], seen.get(c3), seen.get(c3, "none"), nn in seen, c3 in seen, len(seen))
    seen[c3] = "star"
    del seen[c]
    print([k for k in seen])
    pairs: dict[tuple[str, Expr], int] = {("a", c): 1}
    pairs[("a", c2)] = 2
    pairs[("b", c2)] = 3
    print(pairs, ("a", c3) in pairs)
    opt: dict[Expr | None, int] = {None: 0, x: 1}
    print(opt[None], opt[Name("x", 1)], opt.get(Name("x", 2)))
    many: dict[tuple[Expr, ...], int] = {(x, e): 1, (): 0}
    print(many[(Name("x", 1), e)], many[()], (x,) in many)
    s: set[Expr] = {c, c2, e, x}
    s.add(Num(2))
    s.discard(c2)
    print(len(s), c in s, e in s, s == {e, x, nn})
    fs = frozenset([c, c2])
    print(len(fs))
    try:
        print(seen[Num(9)])
    except KeyError as err:
        print("missing", len(err.args))
    # unfrozen dataclasses compare too
    r: Cell | Row = Row([Cell(1), Row([Cell(2)])])
    q: Cell | Row = Row([Cell(1), Row([Cell(2)])])
    print(r == q, r != q, r == Row([]), [r].index(q))
    rows: list[Cell | Row] = [Cell(1), q]
    print(r in rows, rows.index(r), Cell(1) in rows, Cell(2) in rows)
    # an object compared by identity, a str, a list beside it
    t = Token(1)
    m: Token | str | list[int] = t
    n: Token | str | list[int] = Token(1)
    print(m == n, m == t, n != t)
    n = [1, 2]
    m = [1, 2]
    print(m == n)
    o: float | None = 1.5
    print(o == 1.5, o == None, None != o)  # noqa: E711


if __name__ == "__main__":
    main()
