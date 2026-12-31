# SPDX-License-Identifier: MIT
"""xs.remove(x) by threads at once, where the elements compare by their __eq__: one equal element goes for each."""

from dataclasses import dataclass
from threading import Thread


@dataclass(frozen=True)
class P:
    on: bool
    n: int


class Same:
    def __init__(self, n: int) -> None:
        self.n = n

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Same) and self.n == other.n


PS = [P(i % 3 == 0, i % 2) for i in range(1200)]
SS = [Same(1 if i % 50 else 0) for i in range(1000)]
US: list[P | str] = [P(True, 1) if i % 50 else "other" for i in range(1000)]
NS = [i % 7 for i in range(1400)]


def work() -> None:
    for _ in range(50):
        PS.remove(P(True, 1))
    for _ in range(245):
        SS.remove(Same(1))
        US.remove(P(True, 1))
    for _ in range(50):
        NS.remove(3)


ts = [Thread(target=work) for _ in range(4)]
for t in ts:
    t.start()
for t in ts:
    t.join()
print(len(PS), P(True, 1) in PS, len(SS), [s.n for s in SS].count(0), len(US), US.count("other"), len(NS), NS.count(3))
