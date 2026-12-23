# error: 9:13: expected dict[str, int], got Counter[str]
from collections import Counter


def total(d: dict[str, int]) -> int:
    return sum(d.values())


print(total(Counter("ab")))
