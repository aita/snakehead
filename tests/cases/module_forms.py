"""The modules of names that stand for something when compiling, imported as modules: `import typing as t`, `dataclasses`,
enum, types, collections.abc (Syntax.Module_forms)."""
from __future__ import annotations

import collections.abc
import dataclasses as dc
import enum
import types
import typing as t
from collections import abc, deque

T = t.TypeVar("T")
Pair: t.TypeAlias = tuple[int, int]
UserId = t.NewType("UserId", int)


class Color(enum.Enum):
    RED = 1
    BLUE = enum.auto()


@dc.dataclass(frozen=True)
class P:
    xs: list[int] = dc.field(default_factory=list)
    y: t.Annotated[int, "y"] = 3
    k: t.ClassVar[int] = 4


class Q(t.NamedTuple):
    a: int
    b: "t.Optional[int]"


class R(t.Protocol):
    def run(self) -> int: ...


class C:
    def __enter__(self) -> C:
        return self

    def __exit__(self, a: type[BaseException] | None, b: BaseException | None, c: types.TracebackType | None) -> None:
        print("exit")

    def run(self) -> int:
        return 7


def first(xs: t.Sequence[T]) -> T:
    return xs[0]


def apply(f: collections.abc.Callable[[int], int], xs: abc.Iterable[int]) -> list[int]:
    return [f(t) for t in xs]


def shadow(t: list[int], field: int) -> int:
    enum = t[0] + field
    return enum


class Clock:
    """A field, a parameter and a constant with the name of a module."""

    t: int

    def __init__(self, t: int) -> None:
        self.t = t


class Noted:
    note: t.Annotated[int, "see t for this", "t.x ("]

    def __init__(self) -> None:
        self.note = 5


class Named:
    enum = 5
    double = enum * 2


def go(r: R, u: UserId, m: t.Literal["t.a", "b"]) -> str:
    return f"{r.run()} {u} {m} {u + 1}"


def main() -> None:
    d = collections.deque([1, 2])
    e: deque[int] = d
    p = P([1, 2])
    print(d, e, p, dc.replace(p, xs=[5]), Color.RED, Color.BLUE.value)
    print(Q(1, None), first([3, 4]), apply(lambda x: x + 1, [1, 2]), shadow([4], 5), go(C(), UserId(3), "t.a"))
    k = Clock(4)
    print(k.t, Noted().note, Named.enum, Named.double)
    with C() as c:
        print(c.run())


if __name__ == "__main__":
    main()
