# SPDX-License-Identifier: MIT
# A bytes and a bytearray in an Any of typed code: isinstance(), narrow(), rows of tuple[Any, ...] with None
from typing import Any

from snakehead import narrow


def row(n: int) -> tuple[Any, ...]:
    return (n, "s", b"\x00\xff", None, 1.5)


def execute(sql: str, params: list[Any]) -> list[tuple[Any, ...]]:
    out: list[tuple[Any, ...]] = []
    for p in params:
        if isinstance(p, bytes):
            out.append((len(p), p))
        elif isinstance(p, bytearray):
            p[0] = 65
            out.append((bytes(p),))
        elif isinstance(p, (int, str)):
            out.append((p,))
        else:
            out.append(row(2))
    return out


def main() -> None:
    r = row(1)
    b = narrow(bytes, r[2])
    print(b, len(b), b + b"z")
    ba = bytearray(b"xyz")
    rows = execute("q", [b"abc", ba, 7, None])
    print(ba, len(rows))
    print(narrow(bytes, rows[0][1]), narrow(bytes, rows[1][0]), narrow(bytes, rows[3][2]).hex())
    v: Any = b"q"
    print(isinstance(v, bytes), isinstance(v, (str, bytearray)), isinstance(v, bytes) and v == b"q")
    d: dict[str, Any] = {"k": b"v", "a": ba}
    w = d["a"]
    if isinstance(w, bytearray):
        w += b"!"
    print(ba, isinstance(d["k"], bytes))
    try:
        narrow(bytes, r[1])
    except TypeError as e:
        print(e)
    u: bytes | None = narrow(bytes, d["k"]) if "k" in d else None
    x: Any = u
    print(x is None, [y is None for y in r], len(row(3)))
    print(narrow(bytes, b"plain"), 0 if u is None else len(u))
    m: bytes | int = b"m"
    if len(rows) > 9:
        m = 3
    rows.append((1, None))
    print(rows[-1][1] is None)
    print(m == b"m")


main()


class Shape:
    pass


class Sq(Shape):
    def __repr__(self) -> str:
        return "Sq"


def more(n: int) -> None:
    a: tuple[int | None, ...] = (1, None, n)
    b: tuple[int | str, ...] = ("x", n)
    c: tuple[Shape, ...] = (Sq(), Shape())
    d: list[tuple[Any, ...]] = [(None,), (), (None, b"z")] if n < 0 else [(None,), (n, None)]
    print(a, b, len(c), [len(x) for x in d], a[2] == 5)
    for x in a:
        print(x is None)


more(5)


def f(u: bytes | int | None, b: bytes) -> None:
    print(narrow(bytes, b))


f(b"1", b"2")
