"""The repr @dataclass generates for a field `int | None`, `float | None`, `str | None` or
`bool | None`: the repr of the value it holds, or None. A tuple default of a parameter
or a field: a tuple is immutable, so the one value every call shares stays the same."""

from dataclasses import dataclass


@dataclass
class A:
    score: float | None = None
    n: int | None = None
    s: str | None = None
    b: bool | None = None


@dataclass
class Span:
    ends: tuple[int, int] = (0, 1)
    name: str = "span"


def pair(t: tuple[int, int] = (1, 2)) -> int:
    return t[0] * 10 + t[1]


def label(t: tuple[str, int, float] = ("x", -3, 0.5), sep: str = ":") -> str:
    return t[0] + sep + str(t[1]) + sep + str(t[2])


def nested(t: tuple[tuple[int, int], bool] = ((1, 2), True)) -> str:
    return str(t)


def run() -> None:
    print(A())
    print(A(2.5, 3, "it's", True))
    print(A(n=-7, s="a\nb"))
    print(repr(A(b=False)), str(A(score=1e20)))
    print(Span(), Span((2, 3)), Span(name="x"))
    print(pair(), pair((3, 4)))
    print(label(), label(("y", 1, 2.0), "-"))
    print(nested(), nested(((0, 0), False)))


if __name__ == "__main__":
    run()
