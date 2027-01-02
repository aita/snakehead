# SPDX-License-Identifier: MIT
# snakehead: mode=python
# pedantic_test: --config=lints.untyped="warn"
# pedantic_test: --config=lints.unchecked-any="off"
# The program of untyped.py with a hint where it reports a name: no name is left to report, and what is done with the
# Anys that are written now is `unchecked-any`'s
import json
from typing import Any


class Shape:
    def __init__(self, side):
        self.side = side
        self.tag: Any = None

    def area(self, k):
        return self.side * self.side * k


class Bag:
    def __init__(self):
        self.items = []

    def put(self, x: Any):
        self.items.append(x)


def pick(n: int) -> int | str:
    if n > 2:
        return "many"
    return n


def total(xs):
    t = 0
    for x in xs:
        t += x
    return t


def apply(f: Any, x: Any) -> Any:
    return f(x)


def twice(z):
    return z * 2


def written(x: Any):
    y = x.real
    return y


def uncalled(q):
    r = q
    return r


def main():
    # pick's result is of two types, and what it is given to follows from it
    v = pick(3)
    w = v
    print(v, w, pick(1))
    # what an operation gives
    data: Any = json.loads("[1, 2]")
    print(data[0])
    # items of several types, and a method called on one of them
    s = Shape(2)
    shapes: dict[str, Any] = {"a": s, "b": 1}
    q = shapes["a"]
    print(q.area(3))
    # a field that is given several types
    s.tag = "x"
    s.tag = 3
    print(s.tag)
    # what a field holds follows from the parameter
    b = Bag()
    b.put(1)
    b.put("s")
    print(b.items)
    # a function called through a value
    print(apply(twice, 2), apply(twice, "a"))
    # a name of a try's body and its except clause
    try:
        n = 1
        print(n)
        raise ValueError("bad")
    except ValueError as e:
        print(e)
    # what has a type, and what follows from an Any that is written
    print(total([1, 2]), written(3))
    # one that is meant
    mixed: list[Any] = [1, "a", 2.5]
    for one in mixed:
        print(one)


if __name__ == "__main__":
    main()
