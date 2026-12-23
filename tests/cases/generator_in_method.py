# SPDX-License-Identifier: MIT
"""A generator nested in a method: it may read self, as a closure does."""
from collections.abc import Iterator


class Box:
    def __init__(self, n: int) -> None:
        self.n = n

    def items(self) -> list[int]:
        def g() -> Iterator[int]:
            yield 1
        return [x for x in g()]

    def below(self) -> list[int]:
        def g(start: int) -> Iterator[int]:
            for i in range(start, self.n, 2):
                yield i
            self.n += 1
        return [x for x in g(0)] + [x for x in g(1)]


def main() -> None:
    b = Box(5)
    print(b.items(), b.below(), b.n)


if __name__ == "__main__":
    main()
