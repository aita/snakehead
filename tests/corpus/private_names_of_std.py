# SPDX-License-Identifier: MIT
# Fields by the names of private methods that the standard library has here and CPython's does not: both keep their own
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


def main() -> None:
    e = Encoder()
    print(e._chunks, e.encode([1, {"a": None}]), "".join(e.iterencode((True, "b"))))
    r = Dice()
    print(r._index_below, r.randrange(1000), r.choice([1, 2, 3, 4]))


main()
