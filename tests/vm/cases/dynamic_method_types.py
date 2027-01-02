# SPDX-License-Identifier: MIT
# snakehead: mode=python
# The type of a method as a value, wherever its object's class is known
from typing import Any


class Plain:
    def __init__(self, x: Any):
        self.x = x

    def get(self) -> Any:
        return self.x


class Sub(Plain):
    def get(self) -> Any:
        return ("sub", self.x)


class Typed:
    x: int

    def __init__(self, x: int) -> None:
        self.x = x

    def get(self) -> int:
        return self.x


def function():
    return "function"


def show(m):
    print(type(m).__name__, type(m) is type(function), type(m) is type(Plain(0).get), m())


def of_any(o):
    return o.get


def read(o):
    return o.missing


def call(o):
    return o.missing()


def asked(o):
    return hasattr(o, "missing"), getattr(o, "missing", 5)


def main():
    p = Plain(1)
    for m in [p.get, of_any(p), Sub(2).get, Typed(3).get, of_any(Typed(4)), function, lambda: "lambda", "a".upper]:
        show(m)
    print(type(Plain(3).get).__name__, [Plain(3).get][0]())
    print(p.get == p.get, p.get == Plain(1).get, [p.get].index(p.get))
    kept = [p.get]
    p.x = 5
    print(kept[0]())
    for o in [p.get, function]:
        for f in [read, call, asked]:
            try:
                print(f(o))
            except AttributeError as e:
                print(e)


main()
