# SPDX-License-Identifier: MIT
"""r.line of a union whose members all have the field: of a local, a call, an element, narrowed and
not; a property and fields of different types (the union of them)."""
from dataclasses import dataclass


@dataclass
class A:
    line: int
    a: str


@dataclass
class B:
    line: int
    b: int


@dataclass(frozen=True)
class C:
    line: int


def f(r: A | B | C) -> int:
    return r.line + 1


@dataclass
class D:
    line: str
    next: "A | D | None"


class Plain:
    def __init__(self, line: int) -> None:
        self.line = line
        self.kids: list[A | Plain] = []
    @property
    def twice(self) -> int:
        return self.line * 2


def many(r: A | B | None, d: A | D, p: A | Plain | None) -> None:
    if r is not None:
        print(r.line)
    print(d.line)
    if p is None or p.line == 3:
        return
    both: list[A | Plain] = [p, p]
    print(p.line, [q.line for q in both])
    if not isinstance(p, A):
        for k in p.kids:
            print(k.line, end=" ")
        print(p.kids[0].line, p.kids[1].line + p.kids[0].line)


def pick(n: int) -> A | B:
    print("pick", n)
    return A(n, "") if n % 2 == 0 else B(n, n)


def deep(d: D) -> str:
    return f"{d.next.line}" if d.next is not None else "end"


print(f(A(1, "")), f(B(2, 1)), f(C(5)), pick(3).line, pick(4).line * 10)
pl = Plain(9)
pl.kids += [A(4, "x"), Plain(8)]
many(A(7, ""), D("dd", None), pl)
many(None, A(1, ""), Plain(3))
print(deep(D("a", A(6, ""))), deep(D("a", D("in", None))), deep(D("a", None)))
