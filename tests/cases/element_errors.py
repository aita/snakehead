# SPDX-License-Identifier: MIT
"""The elements of the containers, read, stored and stored back, where there is none: each error with its text."""


def get(xs: list[int], i: int) -> int:
    return xs[i]


def put(xs: list[int], i: int, v: int) -> None:
    xs[i] = v


def aug(xs: list[int], i: int, v: int) -> None:
    xs[i] += v


def daug(d: dict[str, int], k: str) -> None:
    d[k] += 1


def daug2(d: dict[str, list[int]], k: str) -> None:
    d[k] += [1]


def text(s: str, i: int) -> bool:
    return s[i] == "(" or s[i] in "ab" or s[i] == s[0]


def key(d: dict[tuple[int, float], str], k: int, f: float) -> str:
    return d[k, f]


def tup(t: tuple[int, ...], i: int) -> int:
    return t[i]


def by(b: bytearray, i: int, v: int) -> int:
    b[i] = v
    b[i] += 1
    return b[i]


def one(
    n: int,
    xs: list[int],
    big: int,
    d: dict[str, int],
    e: dict[str, list[int]],
    b: bytearray,
) -> None:
    none: dict[tuple[int, float], str] = {}
    match n:
        case 1:
            get(xs, 5)
        case 2:
            get(xs, big)
        case 3:
            put(xs, -9, 1)
        case 4:
            aug(xs, 3, 1)
        case 5:
            daug(d, "z")
        case 6:
            daug2(e, "y")
        case 7:
            text("a", 4)
        case 8:
            key(none, 1, 2.0)
        case 9:
            key(none, 1, float("inf"))
        case 10:
            tup((1, 2), 2)
        case 11:
            by(b, 0, 256)
        case 12:
            by(b, 3, 2)
        case 13:
            by(b, 0, 255)
        case _:
            print(b"a"[xs[1]])


def main() -> None:
    xs = [1, 2, 3]
    big = 10**30
    print(get(xs, -1))
    aug(xs, 1, 5)
    put(xs, 0, 9)
    print(xs)
    d = {"a": 1}
    daug(d, "a")
    print(d, text("xa", 1))
    e = {"k": [0]}
    daug2(e, "k")
    print(e)
    b = bytearray(b"abc")
    print(by(b, 0, 7))
    for n in range(1, 15):
        try:
            one(n, xs, big, d, e, b)
        except Exception as x:
            print(n, type(x).__name__, x, repr(x))


main()
