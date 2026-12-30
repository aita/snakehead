"""Locals declared before they are assigned: `x: T` alone."""


def pick(n: int) -> str:
    out: str
    if n > 2:
        out = "big"
    elif n < 0:
        raise ValueError(n)
    else:
        out = "small"
    return out


def first(xs: list[int]) -> int | None:
    found: int | None
    found = None
    for x in xs:
        y: int
        if x % 2 == 0:
            y = x // 2
        else:
            y = x * 3
        if y > 10:
            found = y
            break
    return found


def words() -> list[str]:
    got: list[str]
    got = []
    seen: dict[str, int] = {}
    for w in ["a", "b", "a"]:
        n: int
        n = seen.get(w, 0)
        seen[w] = n + 1
        got.append(f"{w}{n}")
    return got


def closure() -> int:
    total: int
    total = 1

    def add(k: int) -> None:
        nonlocal total
        total += k

    add(4)
    return total


print(pick(1), pick(5), first([1, 2, 5]), first([1]), words(), closure())
