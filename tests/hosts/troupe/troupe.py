"""The first module of the troupe test: functions a host calls by name. Nothing here calls them."""
from collections.abc import Iterator

from acts import MADE, Box, Juggler, Prop
from circus import encore

print("troupe is imported")
SHOWS = [f"show {k}" for k in range(2)]


def names(prefix: str = "") -> list[str]:
    return [prefix + n for n in MADE]


def total(*weights: float, scale: float = 1.0) -> float:
    return sum(weights, 0.0) * scale


def pair(a: int, /, b: int) -> tuple[int, int]:
    return a // b, a % b


def heaviest(props: list[Prop]) -> Prop | None:
    return max(props, key=lambda p: p.weight) if props else None


def countdown(n: int) -> Iterator[int]:
    while n > 0:
        yield n
        n -= 1


def shows() -> None:
    print(SHOWS)


def first[T](xs: list[T]) -> T:
    return xs[0]


def boxed(n: int) -> Box[int]:
    return Box(n)


def tally(words: set[str]) -> int:
    return len(words)


def juggle(j: Juggler) -> str:
    return j.name


def echo(n: int) -> int:
    if n > 0:
        encore(n - 1)
    return n


def _private() -> None:
    pass
