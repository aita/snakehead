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
