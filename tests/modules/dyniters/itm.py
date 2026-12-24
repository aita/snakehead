# SPDX-License-Identifier: MIT
# Methods that give iterators of what no Any holds (a dict[str, str]): dynamic code cannot call them, typed code does
from typing import Iterator


class R:
    def __init__(self, n: int) -> None:
        self.n = n

    def rows(self) -> Iterator[dict[str, str]]:
        for i in range(self.n):
            yield {"k": str(i)}

    def lists(self) -> Iterator[list[list[int]]]:
        yield [[1], [2, 3]]

    def pairs(self) -> Iterator[tuple[int, dict[str, int]]]:
        yield 1, {"a": 1}

    def maybe(self) -> Iterator[dict[str, str] | None]:
        yield {"z": "y"}
        yield None

    def __iter__(self) -> Iterator[dict[str, str]]:
        return self.rows()


def rows(n: int) -> Iterator[dict[str, str]]:
    yield from R(n).rows()
