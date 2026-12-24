# SPDX-License-Identifier: MIT
"""A for whose body gives another value to the place it walks: the loop goes on over the first."""


class Node:
    def __init__(self, v: int) -> None:
        self.v = v


class World:
    def __init__(self, n: int) -> None:
        self.events = [Node(i) for i in range(n)]

    def run(self) -> int:
        t = 0
        for e in self.events:
            self.events = [Node(e.v + 1)]
            pad = [e.v] * 4
            t += e.v + len(pad)
        return t

    def big(self) -> int:
        t = 1
        for e in self.events:
            self.events = []
            t = t * 10**9 + e.v
        return t


class Pile[T]:
    def __init__(self, xs: list[T]) -> None:
        self.xs = xs

    def walk(self) -> list[T]:
        out: list[T] = []
        for x in self.xs:
            self.xs = [x]
            out.append(x)
        return out


def local() -> int:
    xs = [Node(i) for i in range(1, 9)]
    t = 0
    for x in xs:
        xs = [Node(5)]
        t = t * 10**3 + x.v
    return t + len(xs)


def numbered() -> int:
    xs = [Node(i) for i in range(1, 9)]
    t = 0
    for i, x in enumerate(xs):
        xs = [Node(5)]
        t = t * 10**3 + x.v * (i + 1)
    return t + len(xs)


def keys() -> str:
    d = {str(i): Node(i) for i in range(8)}
    t = ""
    for k in d:
        d = {k + "a": Node(1)}
        t += k
    return t + str(len(d))


shared = [Node(i) for i in range(1, 9)]


def of_module() -> int:
    global shared
    t = 0
    for x in shared:
        shared = [Node(7)]
        t = t * 10**3 + x.v
    return t


def main() -> None:
    print(World(3000).run(), World(8).big())
    print(Pile([str(i) * 3 for i in range(9)]).walk())
    print(local(), numbered(), keys(), of_module())


if __name__ == "__main__":
    main()
