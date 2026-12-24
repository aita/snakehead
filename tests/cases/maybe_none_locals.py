# A `T | Any` in a local given to a local of the T, and unpacked.
import re
from typing import Any


def lst(k: int) -> list[int] | Any:
    return [1, k]


def dct() -> dict[str, int] | Any:
    return {"a": 1}


def tup() -> tuple[int, str] | Any:
    return (1, "x")


def num() -> int | Any:
    return 5


def flo() -> float | Any:
    return 2.5


def main() -> None:
    m = re.match("(a)", "ab")
    assert m is not None
    g = m.group(1)
    s: str = g
    print(s)
    r = ""
    r = g
    print(r)
    q = lst(2)
    a, b = q
    print(a, b)
    for c, d in [q]:
        print(c, d)
    xs: list[int] = q
    print(xs)
    e = dct()
    f: dict[str, int] = e
    print(f)
    h = tup()
    i: tuple[int, str] = h
    j, k = h
    print(i, j, k)
    n = num()
    o: int = n
    p = 0
    p = n
    print(o, p + 1)
    u = flo()
    v: float = u
    w = 0.0
    w = u
    print(v, w)
    s = m.group(1)
    print(s)


main()
