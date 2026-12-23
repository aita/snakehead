"""An f-string's pieces that may hold an int past 4300 digits (an Optional, a union, a dataclass):
the ValueError of one comes before what a later piece raises."""

from dataclasses import dataclass

n = 10**5000


def boom() -> int:
    raise KeyError("boom")


def g(o: int | None, u: int | str, m: int | float) -> None:
    for k in range(6):
        try:
            if k == 0:
                print(f"{o} {boom()}")
            elif k == 1:
                print(f"{u} {boom()}")
            elif k == 2:
                print(f"{m} {boom()}")
            elif k == 3:
                print(f"{o!r}{u!s}{boom()}")
            elif k == 4:
                print(f"{[o]} {boom()}")
            else:
                print(f"a{o}b{u}", str(o) + str(boom()), sep="")
        except (KeyError, ValueError) as e:
            print(k, type(e).__name__)


g(n, n, n)
g(None, "s", 1.5)
g(3, 4, 5)


def loc(a: int | None, b: int | str, xs: list[int]) -> str:
    return f"{a} {b} {xs.pop()} {a} {len(xs)} {b}"


print(loc(1, "x", [1, 2]), loc(None, 2, [3]))


@dataclass
class D:
    x: int
    y: "D | None" = None


def h(d: D, e: D | None, w: D | str) -> None:
    for k in range(3):
        try:
            if k == 0:
                print(f"{d} {boom()}")
            elif k == 1:
                print(f"{e} {boom()}")
            else:
                print(f"{w} {boom()}")
        except (KeyError, ValueError) as x:
            print(k, type(x).__name__)


h(D(n), D(1, D(n)), D(n))
h(D(1), None, "s")
