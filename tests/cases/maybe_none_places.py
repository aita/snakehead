"""`T | Any` in dataclasses, tuples, TypedDicts, generic functions, module variables and overrides."""

from dataclasses import dataclass
from typing import Any, NamedTuple, TypedDict


@dataclass(frozen=True)
class K:
    a: int
    t: str | Any


class N(NamedTuple):
    a: int
    t: str | Any


class D(TypedDict):
    t: str | Any
    n: int


def give[T](x: T | Any, d: T) -> T:
    return x if x is not None else d


NAME: str | Any = None


def setname(s: str) -> None:
    global NAME
    NAME = s


class Base:
    def get(self) -> str | Any:
        return None


class Sub(Base):
    def get(self) -> str | Any:
        return "sub"


def main() -> None:
    d = {K(1, None): "none", K(1, "a"): "a"}
    print(d[K(1, "a")], d[K(1, None)], K(1, None))
    n = N(1, None)
    print(n, n.t, n == N(1, None), N(1, "z").t.upper())
    t: D = {"t": None, "n": 1}
    print(t, t["t"] is None, t == {"t": None, "n": 1})
    print(give("a", "b"), give(None, "b"), give(3, 4), give(None, 2.5))
    print(NAME)
    setname("x")
    print(NAME.upper(), len(NAME))
    b: Base = Sub()
    print(b.get().upper())
    try:
        print(Base().get().upper())
    except AttributeError as e:
        print(e)
    if NAME is not None:
        print(NAME + "!")
    x: str | Any = "q"
    x = None
    if x is None:
        x = "w"
    print(x.upper())


if __name__ == "__main__":
    main()
