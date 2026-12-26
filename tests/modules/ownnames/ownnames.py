# SPDX-License-Identifier: MIT
# A program's own private names (Syntax.Own_member) beside a module's of the same name, a TypedDict's key and a class's constants
import random
from typing import TypedDict

import names


class D(random.Random):
    def __init__(self) -> None:
        super().__init__(1)
        self._index = 3


class T(TypedDict):
    _index: int


class E:
    _index = 1
    twice = _index * 2
    third = _index + 5

    def f(self, a: int = 6) -> int:
        return a


t: T = {"_index": 4}
print(t["_index"], t, D()._index, names._index, names.f())
print(E._index, E.twice, E().f())
