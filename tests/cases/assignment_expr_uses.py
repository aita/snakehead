# SPDX-License-Identifier: MIT
"""Assignment expressions in each statement and with each kind of value."""

from __future__ import annotations

from collections.abc import Callable, Iterator
from dataclasses import dataclass
from enum import Enum
from typing import Any, Literal


class Mode(Enum):
    A = 1
    B = 2


@dataclass(frozen=True)
class V:
    x: int
    y: int


class Base:
    def name(self) -> str:
        return "base"


class Sub(Base):
    def name(self) -> str:
        return "sub"

    def only(self) -> int:
        return 7


class Box[T]:
    def __init__(self, v: T) -> None:
        self.v = v
        self.mode = Mode.A

    def swap(self, w: T) -> T:
        old = self.v
        print(len([old, (old := w), old]))
        return old

    def total(self) -> int:
        n = 1
        return n + (n := 5) + n


def ident[T](a: T, b: T) -> list[T]:
    c = a
    return [c, (c := b), c]


def make(k: int) -> Base | None:
    return None if k == 0 else Sub() if k == 1 else Base()


def lit(k: int) -> Literal["a", "b"]:
    return "a" if k else "b"


def chunks(xs: list[int]) -> Iterator[int]:
    i = 0
    while len(part := xs[i : i + 2]) > 0:
        i += 2
        yield sum(part)


def matcher(v: int) -> str:
    match v:
        case 1 if (w := v + 10) > 5:
            return f"one {w}"
        case _ if (w := v) > 3:
            return f"big {w}"
        case _:
            return f"small {w}"


def early(xs: list[int]) -> int:
    if (n := len(xs)) == 0:
        return n
    i = 0
    try:
        q = xs[(i := n + 1)]
    except IndexError as e:
        print(e, i)
        q = -1
    else:
        q = 0
    finally:
        print("fin", (n := n + 1))
    assert (r := q) == -1, f"bad {r}"
    return n + r


def loop_else(xs: list[int], want: int) -> str:
    it, got = 0, 0
    while (it := it + 1) < len(xs):
        if (got := xs[it]) == want:
            break
    else:
        return f"no {it}"
    return f"yes {it} {got}"


def fwd() -> None:
    n: int = 0

    def show() -> None:
        print("n", n)

    show()


def main() -> None:
    b: Box[int] = Box((k := 3))
    print(k, b.swap(4), b.total(), ident(1, 2), ident("a", "b"))
    if (m := b.mode) == Mode.A:
        print("A", m == Mode.A)
    v = V((a := 1), a + 1)
    print((v := V(v.y, v.x)).x, v, V(5, (v := V(9, 9)).x), v)
    if isinstance((o := make(1)), Sub):
        print(o.only())
    if (o := make(2)) is not None and not isinstance(o, Sub):
        print(o.name())
    h: Base | None = None
    print((h := Sub()).only(), h is not None)
    z: Any = None
    z = (y := 4)
    print(z is not None, y)
    print(list(chunks([1, 2, 3, 4, 5])), matcher(1), matcher(9), matcher(2))
    print(early([]), early([1, 2]))
    print(loop_else([1, 2, 3], 3), loop_else([1, 2, 3], 9))
    if (t := lit(1)) == "a":
        print(t)
    u: int | str = "x"
    print((u := 5) + 1, u)
    if isinstance(u, int):
        print(u + 1)
    tup = (p := 1, q := 2)
    print(tup, p, q, (pair := (1, "a"))[1], pair)
    c, d = (e := 3), e + 1
    print(c, d, e)
    f: Callable[[int], int] = lambda s: s + (s := s + 1) + (r := s) * r
    print(f(2))
    fwd()
    fl: float = 0.5
    print(fl + (fl := 1.5), (fl := 2.5) * 2)
    by = b"ab"
    print(by + (by := b"c") + by)
    st = {1, 2}
    print(sorted(st | (st := {5}) | st))
    dd = {"a": 1}
    dd["b"] = (dd := {"z": 0})["z"]
    print(dd)
    print(f"{(w := 10)} {w:>{(w := 4)}} {(w := 3)!r}")
    print(not (g := False), g, (g := True) and g)
    print("x" * (nn := 3) + str(nn), end=(en := "!\n"))
    print(en == "!\n")


if __name__ == "__main__":
    main()
