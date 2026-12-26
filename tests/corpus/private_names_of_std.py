# SPDX-License-Identifier: MIT
# Fields by the names of private methods that the standard library has here and CPython's does not: both keep their own.
# A private method that CPython's has too is overridden as there.
import json
import random


class Encoder(json.JSONEncoder):
    def __init__(self) -> None:
        super().__init__()
        self._chunks = 5


class Dice(random.Random):
    def __init__(self) -> None:
        super().__init__(3)
        self._index_below = "a"


class Last(random.Random):
    def _randbelow(self, n: int) -> int:
        return n - 1


def main() -> None:
    e = Encoder()
    print(e._chunks, e.encode([1, {"a": None}]), "".join(e.iterencode((True, "b"))))
    r = Dice()
    print(r._index_below, r.randrange(1000), r.choice([1, 2, 3, 4]))
    last = Last(1)
    print(last.randrange(6), last.choice([1, 2, 3]), last.sample([1, 2, 3, 4], 2), last.randint(1, 6))


main()
