# SPDX-License-Identifier: MIT
# `a if c else b` of two values of one Protocol, each of a class of its own, and of two objects where a Protocol is expected
from typing import Protocol


class S(Protocol):
    def next(self) -> int: ...


class Source[T](Protocol):
    def next(self) -> T: ...


class G:
    def next(self) -> int:
        return 1


class H:
    def __init__(self, n: int) -> None:
        self.n = n

    def next(self) -> int:
        self.n += 1
        return self.n


class Held:
    def __init__(self, s: S) -> None:
        self.s = s

    def other(self, o: S, c: bool) -> S:
        return self.s if c else o


def pick(c: bool) -> S:
    s: S = G() if c else H(5)
    return s


def one(a: Source[int], b: Source[int], c: bool) -> int:
    x = a if c else b
    return x.next() + x.next()


def two(a: S, b: S, c: bool) -> S:
    return a if c else b


def main() -> None:
    h = H(1)
    print(pick(True).next(), pick(False).next())
    print(one(G(), h, True), one(G(), h, False), h.n)
    print(two(G(), h, True).next(), two(G(), h, False).next(), h.n)
    held = Held(G())
    print(held.other(h, True).next(), held.other(h, False).next(), h.n)
    xs: list[S] = [G() if h.n > 4 else h, h if h.n > 4 else G()]
    print([x.next() for x in xs])


main()
