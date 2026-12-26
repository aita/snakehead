# SPDX-License-Identifier: MIT
# A private method of the standard library that CPython's class has too is overridden as there
import random


class Last(random.Random):
    def _randbelow(self, n: int) -> int:
        return n - 1


def main() -> None:
    last = Last(1)
    print(last.randrange(6), last.choice([1, 2, 3]), last.sample([1, 2, 3, 4], 2), last.randint(1, 6))


main()
