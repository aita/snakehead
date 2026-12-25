"""== of tuples, NamedTuples and dataclasses whose items are equal to nothing by their __eq__: a tuple asks whether each two
are the same object first, a NamedTuple is a tuple, and a dataclass asks for itself alone."""
from __future__ import annotations

from dataclasses import dataclass
from typing import NamedTuple, TypedDict


class Never:
    def __init__(self, x: int) -> None:
        self.x = x

    def __eq__(self, other: object) -> bool:
        print("asked", self.x, end="; ")
        return False


class N(NamedTuple):
    v: Never
    n: int


class Deep(NamedTuple):
    t: tuple[Never, int]
    xs: list[Never]
    n: N


class F(NamedTuple):
    f: float


class M(NamedTuple):
    v: Never | None
    s: str


@dataclass
class D:
    v: Never
    n: int


@dataclass(frozen=True)
class G:
    v: Never


@dataclass
class T:
    t: tuple[Never, int]
    m: N


@dataclass
class Maybe:
    v: Never | None
    n: int


class Declines:
    """Equal to one of its class never, and to another as that says."""

    def __init__(self, x: int) -> None:
        self.x = x

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, Declines):
            return NotImplemented
        print("declines", self.x, end="; ")
        return False


@dataclass
class DD:
    v: Declines
    o: Declines | None


class ND(NamedTuple):
    v: Declines
    o: Declines | None


class TD(TypedDict):
    v: Never
    n: int


def more() -> None:
    a = Declines(1)
    print(DD(a, None) == DD(a, None), ND(a, a) == ND(a, a), (a, 1) == (a, 1))
    n = Never(3)
    maybe: Declines | None = a if len("ab") == 2 else None
    print(a == maybe, a != maybe, maybe == a)
    s: TD = {"v": n, "n": 1}
    t: TD = {"v": n, "n": 1}
    print(s == t, [s] == [t])
    print({"k": n} == {"k": n}, {"k": (n, 1)} == {"k": (n, 1)})


def main() -> None:
    more()
    x = Never(9)
    print(Maybe(x, 1) == Maybe(x, 1), Maybe(None, 1) == Maybe(None, 1))
    a = Never(1)
    b = Never(2)
    print((a, 1) == (a, 1), (a, 1) != (a, 1), (a, 1) == (b, 1), (a, 1) == (a, 2))
    print(N(a, 1) == N(a, 1), N(a, 1) != N(a, 1), N(a, 1) == N(b, 1), N(a, 1) == N(a, 2))
    n = N(a, 1)
    print(n == n, n in [n], [n] == [N(a, 1)], [N(a, 1)].count(n), (n, 2) == (N(a, 1), 2))
    d = Deep((a, 1), [a], n)
    print(d == Deep((a, 1), [a], N(a, 1)), d == Deep((b, 1), [a], n), d == Deep((a, 1), [b], n))
    print(M(a, "s") == M(a, "s"), M(None, "s") == M(None, "s"))
    print(D(a, 1) == D(a, 1), D(a, 1) != D(a, 1), G(a) == G(a))
    e = D(a, 1)
    g = G(a)
    print(e == e, e != e, g == g, [e] == [e], [D(a, 1)] == [D(a, 1)])
    print(T((a, 1), n) == T((a, 1), N(a, 1)), T((a, 1), n) == T((b, 1), n))
    nan = float("nan")
    print((nan,) == (float("nan"),), F(nan) == F(float("nan")), F(1.0) == F(1.0))


main()
