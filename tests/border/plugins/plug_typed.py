from typing import Any

kept: list[list[int]] = []


def keep(xs: list[int]) -> None:
    kept.append(xs)


def grow(xs: list[int]) -> None:
    xs.append(len(xs))


def total(xs: list[int]) -> int:
    return sum(xs)


def last() -> list[int]:
    return kept[-1]


def more(n: int) -> None:
    kept[-1].append(n)


def any_add(xs: list[Any]) -> None:
    xs.append("any")


kept2: list[tuple[list[int], int]] = []


def keep2(x: tuple[list[int], int]) -> None:
    kept2.append(x)


def more2() -> None:
    kept2[-1][0].append(5)
