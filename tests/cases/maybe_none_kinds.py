"""`T | Any` of each kind of type: an enum, a value class, a tuple, a float, a function; in closures,
containers, match statements and default values."""

from collections.abc import Callable
from dataclasses import dataclass
from enum import Enum
from typing import Any


class Color(Enum):
    RED = 1
    BLUE = 2


@dataclass
class P:
    x: int
    tag: str | Any


@dataclass(frozen=True)
class V:
    a: int
    b: float


def color(k: int) -> Color | Any:
    return Color.RED if k else None


def val(k: int) -> V | Any:
    return V(k, 1.5) if k else None


def pair(k: int) -> tuple[int, str] | Any:
    return (k, "p") if k else None


def fl(k: int) -> float | Any:
    return 1.5 if k else None


def boolean(k: int) -> bool | Any:
    return True if k else None


def fn(k: int) -> Callable[[int], int] | Any:
    return (lambda x: x + k) if k else None


def text(k: int) -> str | Any:
    return "t" if k else None


def kind(k: int) -> str:
    match text(k):
        case None:
            return "none"
        case str() as s:
            return "str " + s
    return "other"


def many(*xs: str | Any) -> int:
    return sum(1 for x in xs if x is None)


def kwargs(a: str | Any = None, b: int | Any = 3) -> str:
    return f"{a} {b}"


def run(k: int) -> None:
    try:
        print(color(k), color(k) == Color.RED, color(k) is None)
        print(color(k).name, color(k).value)
    except AttributeError as e:
        print(e)
    try:
        print(val(k), val(k).a, val(k).b)
    except AttributeError as e:
        print(e)
    try:
        a, b = pair(k)
        print(a, b, pair(k)[1])
    except TypeError as e:
        print(e)
    try:
        print(fl(k) * 2, fl(k) + 1, int(fl(k)))
    except TypeError as e:
        print(e)
    try:
        f = fn(k)
        print(f(3))
    except TypeError as e:
        print(e)
    if boolean(k):
        print("true")
    t = text(k)

    def inner() -> str:
        return t if t is not None else "inner none"

    print(inner(), kind(k), many(t, "a", t), kwargs(), kwargs(t, None), kwargs(b=k))
    print(P(1, t), P(1, t) == P(1, "t"), sorted(["b", t or "a"]))
    g: Callable[[int], str | Any] = lambda q: text(q)
    print(g(k), [y for y in map(text, [0, 1, k])])
    while t:
        t = None
    print(t)
    xs: list[str | Any] = []
    xs.append(t)
    xs.append("z")
    xs[0] = "y"
    print(xs, xs[1].upper(), "z" in xs, None in xs, xs.index("z"))
    tup = (t, 1)
    print(tup, tup[0] is None)
    s = {text(k), "u"}
    print(len(s))
    q = [text(i) for i in (0, 1)]
    for item in q:
        if item is None:
            continue
        print(item.upper())


def main() -> None:
    run(1)
    run(0)


if __name__ == "__main__":
    main()
