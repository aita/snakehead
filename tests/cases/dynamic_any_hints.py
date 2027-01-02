# SPDX-License-Identifier: MIT
# snakehead: mode=python
# `Any` as a hint of names whose values the program tells: compiled as a name without a hint is, with the results of CPython
# (docs/design/flow-types.md, 14).
from typing import Any


class Vec:
    x: Any
    y: Any

    def __init__(self, x: Any, y: Any = 0) -> None:
        self.x = x
        self.y = y
        self.tag: Any = None

    def dot(self, o: Any) -> Any:
        return self.x * o.x + self.y * o.y

    def scaled(self, k: Any) -> Any:
        if k == 0:
            return None
        return Vec(self.x * k, self.y * k)


def anything(x: Any) -> Any:
    return x


def total(xs: Any) -> Any:
    t: Any = 0
    for x in xs:
        t += x
    return t


LIMIT: Any = 3


def main() -> None:
    v = Vec(1, 2.5)
    print(v.dot(v), v.dot(Vec(2)), Vec(True).x, v.scaled(0), v.scaled(2).y, v.tag)
    v.x = "text"
    v.tag = [1, "a"]
    print(v.x, v.tag, anything(1), anything("s"), anything(None), anything([1, 2.5]))
    print(total([1, 2]), total([1, 0.5]), total((2**70, 1)), LIMIT + 0.5)
    k: Any = 1
    k = k + 1
    print(k, type(k).__name__)


main()
