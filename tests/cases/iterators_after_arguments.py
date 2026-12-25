# SPDX-License-Identifier: MIT
# zip(), map() and enumerate() evaluate every argument before they take the first iterator
from collections.abc import Callable, Iterator


class It:
    def __init__(self, n: int) -> None:
        print("init", n)
        self.n = n

    def __iter__(self) -> "It":
        print("iter", self.n)
        return self

    def __next__(self) -> int:
        print("next", self.n)
        if self.n <= 0:
            raise StopIteration
        self.n -= 1
        return self.n


def f(n: int) -> list[int]:
    print("f", n)
    return [n, n]


def odd(n: int) -> bool:
    print("odd", n)
    return n % 2 == 1


def add(a: int, b: int) -> int:
    print("add")
    return a + b


def adder(n: int) -> Callable[[int, int], int]:
    print("adder")
    return lambda a, b: a + b + n


def main() -> None:
    print(list(map(adder(2), It(1), f(2))))
    print(list(zip(It(1), zip(It(2), f(5)), f(6))))
    print(sum(a * b for a, b in zip(It(2), f(3))))
    for a, b in zip(It(2), f(3)):
        print(a, b)
    print(list(zip(It(2), f(3), It(1))))
    print([a + b for a, b in zip(It(1), It(2))])
    for i, a in enumerate(It(2), len(f(1))):
        print(i, a)
    print(list(map(add, It(1), f(2))))
    print(sum(It(1), len(f(2))))
    print(max(It(2), default=len(f(2))))
    print(sorted(It(2), reverse=len(f(2)) > 1))
    print(list(filter(odd, It(2))))
    d = dict(zip(It(1), f(3)))
    print(d)
    xs = [1]
    xs[0:len(f(1))] = list(It(1))
    print(next(iter(It(1)), len(f(4))))


main()
