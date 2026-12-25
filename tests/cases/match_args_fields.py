"""The positional sub-patterns of a dataclass are the fields that its __init__ takes by position (__match_args__)."""

from dataclasses import KW_ONLY, dataclass, field
from typing import NamedTuple


@dataclass
class A:
    n: int = field(init=False, default=9)
    x: int = 1
    y: int = 2


@dataclass
class K:
    a: int
    _: KW_ONLY
    b: int = 3
    c: int = 4


@dataclass
class F:
    k: int = field(kw_only=True, default=5)
    v: int = 6


@dataclass(kw_only=True)
class W(K):
    d: int = 7


@dataclass
class A2:
    x: int
    y: int = 2


class M(A2):
    pass


@dataclass
class B(M):
    z: int = 3
    x: int = 7


@dataclass(match_args=False)
class N(A2):
    e: int = 9


class T(NamedTuple):
    a: int
    b: int


def main() -> None:
    match A():
        case A(p, q):
            print(p, q)
    match K(1):
        case K(p):
            print(p)
    match F():
        case F(p):
            print(p)
    match W(a=1):
        case W(p):
            print(p)
    match B(1, 2, 3):
        case B(p, q, r):
            print(p, q, r)
    match N(4, 5, 6):
        case N(p, q):
            print(p, q)
    match T(1, 2):
        case T(p, q):
            print(p, q)


main()
