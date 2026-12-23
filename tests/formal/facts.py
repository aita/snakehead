# What the verified checker knows beside single tests: an `or` whose two sides show the same, a
# conditional expression of two types (their union), and the locals a try body does not assign,
# narrowed in its handler.
from dataclasses import dataclass


@dataclass
class Card:
    rank: int
    suit: str


def red(v: Card | int) -> str:
    match v:
        case Card(rank, "hearts") | Card(rank, "diamonds"):
            return f"red {rank}"
        case _:
            return "other"


def half(n: int) -> int | None:
    return n // 2 if n % 2 == 0 else None


def rank_of(c: Card | None, d: int) -> int:
    if c is None:
        return -1
    try:
        return c.rank // d
    except ZeroDivisionError:
        return c.rank


def main() -> None:
    print(red(Card(3, "hearts")), red(Card(4, "spades")), red(5))
    print(half(4), half(5))
    print(rank_of(Card(9, "clubs"), 2), rank_of(Card(9, "clubs"), 0), rank_of(None, 1))


main()
